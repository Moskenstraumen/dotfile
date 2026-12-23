"""Compressed, chunked snapshot sync with stepmind as the single source of truth."""

from __future__ import annotations

import base64
import concurrent.futures
import hashlib
import json
import os
import re
import shlex
import subprocess
import sys
import uuid
import zlib
from datetime import datetime, timezone
from pathlib import Path

from . import core

SOURCE_HOST = "stepmind"
PEER_HOSTS = ("ali", "mac")
CHUNK_SIZE = 36000
MAX_SNAPSHOT_BYTES = 128 * 1024 * 1024


def detect_host() -> str:
    override = os.environ.get("REXIAN_SELF_HOST", "").strip()
    if override:
        return override
    if sys.platform == "darwin":
        return "mac"
    if Path("/mnt/cpfs/xuyucheng-fileset").is_dir():
        return "ali"
    if Path("/data/projects").is_dir():
        return SOURCE_HOST
    return "local"


def find_rexian() -> Path:
    for candidate in (Path.home() / ".gemini/config/skills/rexian/scripts/rexian",
                      Path.home() / ".pi/agent/skills/rexian/scripts/rexian",
                      Path(__file__).resolve().parent.parent / "skills/rexian/scripts/rexian"):
        if candidate.is_file():
            return candidate
    raise core.MemoryError("rexian executable not found")


def validate_relative(relative: str) -> None:
    if not isinstance(relative, str):
        raise core.MemoryError("invalid managed memory path")
    parts = relative.split("/")
    valid = relative in ("worklog-index.md", "archive.md")
    if len(parts) == 2 and parts[0] == "global":
        valid = parts[1] == "INDEX.md" or (parts[1].endswith(".md") and bool(core.NAME_PATTERN.fullmatch(parts[1][:-3])) and parts[1] != "index.md")
    elif len(parts) == 3 and parts[0] == "projects" and core.PROJECT_PATTERN.fullmatch(parts[1]):
        valid = parts[2] == "INDEX.md" or (parts[2].endswith(".md") and bool(core.NAME_PATTERN.fullmatch(parts[2][:-3])) and parts[2] != "index.md")
    elif len(parts) == 2 and parts[0] == "journal":
        valid = bool(re.fullmatch(r"\d{4}-(?:0[1-9]|1[0-2])\.md", parts[1]))
    if not valid:
        raise core.MemoryError("invalid managed memory path")


def collect_managed_files(root: Path) -> dict[str, Path]:
    root = Path(os.path.realpath(root))
    files = {}

    def scan(relative: str) -> None:
        directory = core.safe_path(root, relative)
        if not directory.exists():
            return
        for path in sorted(directory.iterdir()):
            rel = f"{relative}/{path.name}"
            core.safe_path(root, rel)
            if path.name.startswith("."):
                continue
            if path.suffix == ".md":
                validate_relative(rel)
                if not path.is_file():
                    raise core.MemoryError("managed memory path is not a file")
                files[rel] = path

    for rel in ("worklog-index.md", "archive.md"):
        path = core.safe_path(root, rel)
        if path.exists():
            if not path.is_file():
                raise core.MemoryError("managed memory path is not a file")
            files[rel] = path
    scan("global")
    scan("journal")
    projects = core.safe_path(root, "projects")
    if projects.exists():
        for directory in sorted(projects.iterdir()):
            core.safe_path(root, f"projects/{directory.name}")
            if directory.name.startswith("."):
                continue
            if not core.PROJECT_PATTERN.fullmatch(directory.name) or not directory.is_dir():
                raise core.MemoryError("invalid project directory")
            scan(f"projects/{directory.name}")
    return files


def snapshot(root: Path | None = None) -> dict:
    root = root or core.memory_root()
    with core.locked(root):
        files = {rel: base64.b64encode(core.read_bytes(root, rel)).decode("ascii")
                 for rel in collect_managed_files(root)}
    return {"files": files, "manifest": sorted(files)}


def payload_digests(payload: dict) -> dict[str, str]:
    return {rel: hashlib.sha256(data).hexdigest() for rel, data in validate_payload(payload).items()}


def validate_payload(payload: dict) -> dict[str, bytes]:
    if not isinstance(payload, dict) or set(payload) != {"files", "manifest"}:
        raise core.MemoryError("invalid sync snapshot")
    files, manifest = payload["files"], payload["manifest"]
    if not isinstance(files, dict) or not isinstance(manifest, list) or any(not isinstance(p, str) for p in manifest):
        raise core.MemoryError("invalid sync manifest")
    if len(manifest) != len(set(manifest)) or set(manifest) != set(files):
        raise core.MemoryError("sync manifest must exactly match files")
    decoded = {}
    size = 0
    for relative, encoded in files.items():
        validate_relative(relative)
        try:
            data = base64.b64decode(encoded, validate=True)
            data.decode("utf-8")
        except (ValueError, TypeError, UnicodeError):
            raise core.MemoryError("invalid sync file encoding") from None
        size += len(data)
        if size > MAX_SNAPSHOT_BYTES:
            raise core.MemoryError("sync snapshot exceeds size limit")
        decoded[relative] = data
    return decoded


def pack_payload(payload: dict) -> str:
    validate_payload(payload)
    raw = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    return base64.b64encode(zlib.compress(raw, 9)).decode("ascii")


def unpack_payload(packed: str) -> dict:
    try:
        decoder = zlib.decompressobj()
        raw = decoder.decompress(base64.b64decode(packed, validate=True), MAX_SNAPSHOT_BYTES + 1)
        if len(raw) > MAX_SNAPSHOT_BYTES or not decoder.eof or decoder.unused_data:
            raise ValueError
        payload = json.loads(raw)
    except (ValueError, TypeError, zlib.error):
        raise core.MemoryError("invalid compressed sync snapshot") from None
    validate_payload(payload)
    return payload


def chunk_payload(payload: dict) -> list[str]:
    packed = pack_payload(payload)
    return [packed[offset:offset + CHUNK_SIZE] for offset in range(0, len(packed), CHUNK_SIZE)]


def apply_payload(root: Path, payload: dict, expected_digests: dict | None = None,
                  expected_fingerprint: str | None = None) -> dict:
    """Validate the whole snapshot before replacing files or propagating deletions."""
    root = Path(os.path.realpath(root))
    files = validate_payload(payload)
    with core.locked(root):
        existing = collect_managed_files(root)
        for relative in files:
            core.safe_path(root, relative)
        if expected_digests is not None or expected_fingerprint is not None:
            actual = {rel: hashlib.sha256(core.read_bytes(root, rel)).hexdigest() for rel in existing}
            if (expected_digests is not None and actual != expected_digests) or (expected_fingerprint is not None and digest_fingerprint(actual) != expected_fingerprint):
                raise core.MemoryError("stepmind changed during sync; pull and reconcile before pushing")
        written = []
        for relative, data in sorted(files.items()):
            if relative not in existing or core.read_bytes(root, relative) != data:
                core.atomic_write(root, relative, data)
                written.append(relative)
        deleted = sorted(set(existing) - set(files))
        for relative in deleted:
            core.safe_path(root, relative).unlink()
        projects = core.safe_path(root, "projects")
        for directory in projects.iterdir():
            core.safe_path(root, f"projects/{directory.name}")
            if directory.is_dir() and not any(directory.iterdir()):
                directory.rmdir()
    return {"written": written, "deleted": deleted, "files": len(files)}


def stage_chunk(token: str, chunk: str, first: bool) -> dict:
    if not re.fullmatch(r"[0-9a-f]{32}", token) or not re.fullmatch(r"[A-Za-z0-9+/=]{1,36000}", chunk):
        raise core.MemoryError("invalid sync staging data")
    root = core.memory_root()
    with core.locked(root):
        path = core.safe_path(root, f".sync-stage-{token}.b64")
        flags = os.O_WRONLY | os.O_NOFOLLOW | (os.O_CREAT | os.O_EXCL if first else os.O_APPEND)
        fd = os.open(path, flags, 0o600)
        with os.fdopen(fd, "a", encoding="ascii") as stream:
            stream.write(chunk)
    return {"staged": True}


def commit_stage(token: str, expected_fingerprint: str | None = None) -> dict:
    if not re.fullmatch(r"[0-9a-f]{32}", token):
        raise core.MemoryError("invalid sync staging token")
    root = core.memory_root()
    relative = f".sync-stage-{token}.b64"
    try:
        payload = unpack_payload(core.read_bytes(root, relative).decode("ascii"))
        return apply_payload(root, payload, expected_fingerprint=expected_fingerprint)
    finally:
        core.safe_path(root, relative).unlink(missing_ok=True)


REMOTE_PRELUDE = 'import sys; from pathlib import Path; sys.path.insert(0,str(Path.home()/".agent/lib")); from memory import sync; '


def remote_dispatch(request: dict) -> dict:
    action = request["action"]
    if action == "snapshot":
        return {"snapshot": pack_payload(snapshot())}
    if action == "digests":
        return {"digests": payload_digests(snapshot())}
    if action == "stage":
        return stage_chunk(request["token"], request["chunk"], request["first"])
    if action == "commit":
        return commit_stage(request["token"], request.get("expected_fingerprint"))
    if action == "discard":
        token = request["token"]
        if not re.fullmatch(r"[0-9a-f]{32}", token):
            raise core.MemoryError("invalid sync staging token")
        core.safe_path(core.memory_root(), f".sync-stage-{token}.b64").unlink(missing_ok=True)
        return {"discarded": True}
    raise core.MemoryError("invalid sync action")


def remote_command(request: dict) -> str:
    arg = base64.b64encode(json.dumps(request, separators=(",", ":")).encode()).decode("ascii")
    code = REMOTE_PRELUDE + 'import base64,json; print(json.dumps(sync.remote_dispatch(json.loads(base64.b64decode(sys.argv[1])))))'
    command = "python3 -c " + shlex.quote(code) + " " + arg
    # rexian encodes the command again; keep both layers comfortably below MAX_ARG_STRLEN.
    if len(base64.b64encode(command.encode())) >= 120000:
        raise core.MemoryError("remote sync command exceeds argument size limit")
    return command


def run_remote(host: str, request: dict, timeout: int = 90) -> dict:
    command = remote_command(request)
    try:
        result = subprocess.run([str(find_rexian()), "exec", "--wait", "--host", host, "--cwd", "/tmp",
                                 "--timeout", str(timeout), "--max-bytes", str(MAX_SNAPSHOT_BYTES),
                                 "--raw", command],
                                capture_output=True, text=True, timeout=timeout + 30, check=False)
    except (OSError, subprocess.TimeoutExpired):
        raise core.MemoryError(f"{host} unreachable") from None
    if result.returncode != 0:
        # Remote stderr can include command arguments; do not echo payloads or credentials.
        raise core.MemoryError(f"{host} remote sync failed (exit {result.returncode})")
    try:
        value = json.loads(result.stdout)
        if not isinstance(value, dict):
            raise ValueError
        return value
    except ValueError:
        raise core.MemoryError(f"{host} returned invalid sync response") from None


def push_to_host(host: str, payload: dict, timeout: int, expected_digests: dict | None = None) -> dict:
    token = uuid.uuid4().hex
    chunks = chunk_payload(payload)
    try:
        for index, chunk in enumerate(chunks):
            run_remote(host, {"action": "stage", "token": token, "chunk": chunk, "first": index == 0}, timeout)
        # Digest maps can themselves exceed argument limits; send a fixed-size fingerprint
        # and verify it against the source snapshot under the commit's advisory lock.
        expected_hash = digest_fingerprint(expected_digests) if expected_digests is not None else None
        return run_remote(host, {"action": "commit", "token": token, "expected_fingerprint": expected_hash}, timeout)
    except Exception:
        # Best-effort staging cleanup is not a retry of the failed transfer.
        try:
            run_remote(host, {"action": "discard", "token": token}, timeout)
        except Exception:
            pass
        raise


def digest_fingerprint(digests: dict) -> str:
    return hashlib.sha256(json.dumps(digests, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def write_pull_state(digests: dict) -> None:
    root = core.memory_root()
    state = {"source": SOURCE_HOST, "pulled_at": datetime.now(timezone.utc).isoformat(timespec="seconds"), "digests": digests}
    with core.locked(root):
        core.atomic_write(root, ".pull_state.json", (json.dumps(state, sort_keys=True) + "\n").encode())


def read_pull_state() -> dict | None:
    root = core.memory_root()
    path = core.safe_path(root, ".pull_state.json")
    if not path.exists():
        return None
    try:
        state = json.loads(core.read_bytes(root, ".pull_state.json"))
        if state.get("source") != SOURCE_HOST or not isinstance(state.get("digests"), dict):
            raise ValueError
        return state
    except (ValueError, AttributeError):
        raise core.MemoryError("invalid pull state; pull before pushing") from None


def deny_child() -> None:
    if os.environ.get("REXIAN_CHILD") == "1":
        raise core.MemoryError("shared memory mutation forbidden inside REXIAN_CHILD=1")


def pull(timeout: int = 90, quiet: bool = False) -> str:
    deny_child()
    host = detect_host()
    if host == SOURCE_HOST:
        return "stepmind is the source of truth; nothing to pull"
    remote = run_remote(SOURCE_HOST, {"action": "snapshot"}, timeout)
    payload = unpack_payload(remote["snapshot"])
    result = apply_payload(core.memory_root(), payload)
    write_pull_state(payload_digests(payload))
    return f"stepmind -> {host}: pulled {result['files']} files, deleted {len(result['deleted'])}"


def push(force: bool = False, hosts: str = "", strict: bool = False, quiet: bool = False, timeout: int = 90) -> str:
    deny_child()
    host = detect_host()
    peers = [h.strip() for h in hosts.split(",") if h.strip()] if hosts else list(PEER_HOSTS)
    if any(h not in (SOURCE_HOST, *PEER_HOSTS) for h in peers):
        raise core.MemoryError("sync hosts must be stepmind, ali, or mac")
    peers = sorted(set(peers) - {host, SOURCE_HOST})
    expected = None
    summary = []
    if host != SOURCE_HOST and not force:
        state = read_pull_state()
        if state is None:
            raise core.MemoryError("prior pull required before push from a peer")
        expected = run_remote(SOURCE_HOST, {"action": "digests"}, timeout)["digests"]
        if expected != state["digests"]:
            raise core.MemoryError("stepmind drifted since last pull; pull and reconcile before pushing")
    payload = snapshot()
    if host != SOURCE_HOST:
        result = push_to_host(SOURCE_HOST, payload, timeout, expected)
        write_pull_state(payload_digests(payload))
        summary.append(f"{host} -> stepmind: {result['files']} files")
    failures = []
    if peers:
        with concurrent.futures.ThreadPoolExecutor(max_workers=len(peers)) as pool:
            futures = {pool.submit(push_to_host, peer, payload, timeout): peer for peer in peers}
            for future in concurrent.futures.as_completed(futures):
                peer = futures[future]
                try:
                    result = future.result()
                    summary.append(f"{peer}: {result['files']} files")
                except Exception:
                    failures.append(peer)
                    summary.append(f"{peer}: offline or failed; skipped")
    if strict and failures:
        raise core.MemoryError("strict sync failed: " + ", ".join(sorted(failures)))
    return "; ".join(summary) or "no peers selected"


def prepare_mutation_sync(sync: bool = True) -> bool:
    deny_child()
    if not sync or os.environ.get("AGENT_MEMORY_NO_SYNC") == "1":
        return False
    if detect_host() != SOURCE_HOST:
        # Reachability and freshness must be established before core changes any files.
        remote = run_remote(SOURCE_HOST, {"action": "digests"})["digests"]
        state = read_pull_state()
        if state is None or state["digests"] != remote:
            pull(quiet=True)
    return True


def commit_mutation_sync(prepared: bool = True) -> str:
    if not prepared or os.environ.get("AGENT_MEMORY_NO_SYNC") == "1":
        return "sync disabled"
    try:
        return push(quiet=True)
    except Exception as exc:
        return f"local mutation saved; sync failed: {exc}; reconcile before another mutation"


def parse_timeout(value: str) -> int:
    match = re.fullmatch(r"(\d+(?:\.\d+)?)(ms|s|m)?", value.strip())
    if not match:
        raise core.MemoryError("invalid timeout")
    seconds = float(match[1]) * {None: 1, "ms": 0.001, "s": 1, "m": 60}[match[2]]
    if seconds <= 0:
        raise core.MemoryError("timeout must be positive")
    return max(1, int(seconds))
