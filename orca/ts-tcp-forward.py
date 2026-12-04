#!/usr/bin/env python3
"""Multi-target asyncio TCP forwarder over a SOCKS5 proxy."""

import argparse
import asyncio
import logging
import signal
import socket
import struct
from typing import List, Tuple

LOG = logging.getLogger("ts-tcp-forward")


def _encode_socks5_addr(host: str) -> bytes:
    for family, atyp in ((socket.AF_INET, 0x01), (socket.AF_INET6, 0x04)):
        try:
            return bytes([atyp]) + socket.inet_pton(family, host)
        except OSError:
            pass
    host_bytes = host.encode("idna")
    if len(host_bytes) > 255:
        raise ValueError(f"Target hostname too long for SOCKS5: {host!r}")
    return bytes([0x03, len(host_bytes)]) + host_bytes


def _set_nodelay(writer: asyncio.StreamWriter) -> None:
    sock = writer.get_extra_info("socket")
    if sock is not None:
        try:
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        except OSError:
            pass


async def _close_writer(writer: asyncio.StreamWriter) -> None:
    try:
        if not writer.is_closing():
            writer.close()
        await writer.wait_closed()
    except Exception:
        pass


async def _socks5_connect(
    socks_host: str,
    socks_port: int,
    target_host: str,
    target_port: int,
    timeout: float,
) -> Tuple[asyncio.StreamReader, asyncio.StreamWriter]:
    reader, writer = await asyncio.wait_for(
        asyncio.open_connection(socks_host, socks_port), timeout=timeout
    )
    try:
        _set_nodelay(writer)
        writer.write(b"\x05\x01\x00")
        await asyncio.wait_for(writer.drain(), timeout=timeout)

        resp = await asyncio.wait_for(reader.readexactly(2), timeout=timeout)
        if resp != b"\x05\x00":
            raise ConnectionError(f"SOCKS5 auth failed: {resp!r}")

        req = b"\x05\x01\x00" + _encode_socks5_addr(target_host) + struct.pack("!H", target_port)
        writer.write(req)
        await asyncio.wait_for(writer.drain(), timeout=timeout)

        head = await asyncio.wait_for(reader.readexactly(4), timeout=timeout)
        if head[0] != 0x05 or head[1] != 0x00:
            raise ConnectionError(f"SOCKS5 CONNECT rejected with code 0x{head[1]:02x}")

        atyp = head[3]
        if atyp == 0x01:
            await asyncio.wait_for(reader.readexactly(4 + 2), timeout=timeout)
        elif atyp == 0x04:
            await asyncio.wait_for(reader.readexactly(16 + 2), timeout=timeout)
        elif atyp == 0x03:
            domain_len = (await asyncio.wait_for(reader.readexactly(1), timeout=timeout))[0]
            await asyncio.wait_for(reader.readexactly(domain_len + 2), timeout=timeout)
        else:
            raise ConnectionError(f"SOCKS5 unknown address type 0x{atyp:02x}")

        return reader, writer
    except Exception:
        await _close_writer(writer)
        raise


async def _pipe(reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
    try:
        while True:
            chunk = await reader.read(65536)
            if not chunk:
                break
            writer.write(chunk)
            await writer.drain()
    except (ConnectionError, asyncio.CancelledError, OSError):
        pass
    finally:
        try:
            if writer.can_write_eof():
                writer.write_eof()
        except Exception:
            pass


async def _handle_client(
    client_reader: asyncio.StreamReader,
    client_writer: asyncio.StreamWriter,
    socks_host: str,
    socks_port: int,
    target_host: str,
    target_port: int,
    timeout: float,
) -> None:
    peer = client_writer.get_extra_info("peername")
    _set_nodelay(client_writer)
    proxy_writer = None
    try:
        proxy_reader, proxy_writer = await _socks5_connect(
            socks_host, socks_port, target_host, target_port, timeout
        )
        t1 = asyncio.create_task(_pipe(client_reader, proxy_writer))
        t2 = asyncio.create_task(_pipe(proxy_reader, client_writer))
        await asyncio.gather(t1, t2, return_exceptions=True)
    except asyncio.CancelledError:
        raise
    except Exception as exc:
        LOG.warning("connection error %s -> %s:%d: %s", peer, target_host, target_port, exc)
    finally:
        await _close_writer(client_writer)
        if proxy_writer is not None:
            await _close_writer(proxy_writer)


def _parse_forward(spec: str) -> Tuple[int, str, int]:
    parts = spec.rsplit(":", 2)
    if len(parts) != 3:
        raise argparse.ArgumentTypeError(
            f"invalid --forward {spec!r}; expected LISTEN_PORT:TARGET_HOST:TARGET_PORT"
        )
    listen_port_s, target_host, target_port_s = parts
    try:
        listen_port = int(listen_port_s)
        target_port = int(target_port_s)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"invalid port in {spec!r}") from exc
    if not (1 <= listen_port <= 65535 and 1 <= target_port <= 65535) or not target_host:
        raise argparse.ArgumentTypeError(f"out-of-range --forward {spec!r}")
    return listen_port, target_host, target_port


async def _run(args: argparse.Namespace) -> None:
    forwards: List[Tuple[int, str, int]] = args.forward
    servers = []
    for listen_port, target_host, target_port in forwards:
        server = await asyncio.start_server(
            lambda r, w, th=target_host, tp=target_port: _handle_client(
                r, w, args.socks_host, args.socks_port, th, tp, args.connect_timeout
            ),
            host=args.listen_host,
            port=listen_port,
            reuse_address=True,
        )
        servers.append(server)
        LOG.info(
            "listening on %s:%d -> %s:%d via socks5://%s:%d",
            args.listen_host,
            listen_port,
            target_host,
            target_port,
            args.socks_host,
            args.socks_port,
        )

    stop_event = asyncio.Event()
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGINT, signal.SIGTERM):
        try:
            loop.add_signal_handler(sig, stop_event.set)
        except NotImplementedError:
            pass

    try:
        await stop_event.wait()
    finally:
        for server in servers:
            server.close()
        current = asyncio.current_task()
        pending = [t for t in asyncio.all_tasks() if t is not current and not t.done()]
        for task in pending:
            task.cancel()
        if pending:
            await asyncio.gather(*pending, return_exceptions=True)
        await asyncio.gather(*(s.wait_closed() for s in servers), return_exceptions=True)
    LOG.info("shutting down")


def main() -> None:
    parser = argparse.ArgumentParser(description="Multi-target TCP-over-SOCKS5 forwarder")
    parser.add_argument("--listen-host", default="127.0.0.1")
    parser.add_argument("--socks-host", default="127.0.0.1")
    parser.add_argument("--socks-port", type=int, default=1055)
    parser.add_argument("--connect-timeout", type=float, default=15.0)
    parser.add_argument(
        "--forward",
        action="append",
        type=_parse_forward,
        required=True,
        help="Forward spec LISTEN_PORT:TARGET_HOST:TARGET_PORT (repeatable)",
    )
    args = parser.parse_args()

    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(message)s",
        datefmt="%Y-%m-%dT%H:%M:%S%z",
    )
    try:
        asyncio.run(_run(args))
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
