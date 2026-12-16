#!/usr/bin/env python3
from __future__ import annotations

import argparse
from contextlib import contextmanager
import ctypes
from datetime import datetime
import fcntl
from functools import lru_cache
import json
import logging
import math
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import time


DEFAULT_CONFIG = {
    "interval_sec": 1200,
    "snooze_sec": 300,
    "idle_threshold_sec": 180,
}
STATE_FILE = Path.home() / "Library/Caches/rex-eye-care/state.json"
AGENT_LABEL = "com.moskenstraumen.rex-eye-care"
LOG = logging.getLogger("rex-eye-care")


def next_aligned_fire(now: float, interval_sec: int = DEFAULT_CONFIG["interval_sec"]) -> float:
    """Return the next boundary on the local hour, strictly after now."""
    if interval_sec <= 0:
        raise ValueError("Reminder interval must be positive")
    while True:
        local = datetime.fromtimestamp(now).astimezone()
        elapsed = local.minute * 60 + local.second + local.microsecond / 1_000_000
        hour_start = local.replace(minute=0, second=0, microsecond=0).timestamp()
        boundary = hour_start + (math.floor(elapsed / interval_sec) + 1) * interval_sec
        clock = datetime.fromtimestamp(boundary).astimezone()
        if (clock.minute * 60 + clock.second) % interval_sec == 0 and clock.microsecond == 0:
            return boundary
        # An offset transition can move a boundary off the local wall-clock grid.
        now = boundary


def read_state(path: Path, now: float) -> dict:
    try:
        with path.open(encoding="utf-8") as handle:
            state = json.load(handle)
    except FileNotFoundError:
        state = {}
    if not isinstance(state, dict):
        raise ValueError("Eye-care state must be a JSON object")
    state.setdefault("paused", False)
    state.setdefault("snooze_until", None)
    state.setdefault("next_fire_ts", next_aligned_fire(now))
    return state


def write_state(path: Path, state: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w", encoding="utf-8", dir=path.parent,
            prefix=".state-", suffix=".json", delete=False,
        ) as handle:
            temporary = Path(handle.name)
            json.dump(state, handle, ensure_ascii=False, indent=2)
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, path)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


@contextmanager
def state_lock(path: Path):
    # Serialize CLI updates with daemon ticks, including atomic replacements.
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.with_name(path.name + ".lock").open("a") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(handle, fcntl.LOCK_UN)


@lru_cache(maxsize=1)
def macos_frameworks():
    cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    cf = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
    cg.CGSessionCopyCurrentDictionary.argtypes = []
    cg.CGSessionCopyCurrentDictionary.restype = ctypes.c_void_p
    cg.CGMainDisplayID.argtypes = []
    cg.CGMainDisplayID.restype = ctypes.c_uint32
    cg.CGDisplayIsAsleep.argtypes = [ctypes.c_uint32]
    cg.CGDisplayIsAsleep.restype = ctypes.c_bool
    cg.CGEventSourceSecondsSinceLastEventType.argtypes = [ctypes.c_int32, ctypes.c_uint32]
    cg.CGEventSourceSecondsSinceLastEventType.restype = ctypes.c_double
    cf.CFPropertyListCreateData.argtypes = [
        ctypes.c_void_p, ctypes.c_void_p, ctypes.c_long,
        ctypes.c_ulong, ctypes.POINTER(ctypes.c_void_p),
    ]
    cf.CFPropertyListCreateData.restype = ctypes.c_void_p
    cf.CFDataGetLength.argtypes = [ctypes.c_void_p]
    cf.CFDataGetLength.restype = ctypes.c_long
    cf.CFDataGetBytePtr.argtypes = [ctypes.c_void_p]
    cf.CFDataGetBytePtr.restype = ctypes.POINTER(ctypes.c_ubyte)
    cf.CFRelease.argtypes = [ctypes.c_void_p]
    cf.CFRelease.restype = None
    return cg, cf


def session_dictionary(cg, cf) -> dict:
    session = cg.CGSessionCopyCurrentDictionary()
    if not session:
        return {}
    data = None
    error = ctypes.c_void_p()
    try:
        # kCFPropertyListXMLFormat_v1_0 is 100, not the binary format (200).
        data = cf.CFPropertyListCreateData(None, session, 100, 0, ctypes.byref(error))
        if not data:
            raise RuntimeError("Cannot serialize the CoreGraphics session dictionary")
        raw = ctypes.string_at(cf.CFDataGetBytePtr(data), cf.CFDataGetLength(data))
        return plistlib.loads(raw)
    finally:
        if data:
            cf.CFRelease(data)
        if error.value:
            cf.CFRelease(error.value)
        cf.CFRelease(session)


def detect_away_reason(idle_threshold_sec: int) -> str | None:
    if sys.platform != "darwin":
        return None
    cg, cf = macos_frameworks()
    session = session_dictionary(cg, cf)
    if session.get("CGSSessionScreenIsLocked"):
        return "screen_locked"
    if session.get("kCGSSessionOnConsoleKey") is False:
        return "not_on_console"
    if cg.CGDisplayIsAsleep(cg.CGMainDisplayID()):
        return "display_asleep"
    idle = cg.CGEventSourceSecondsSinceLastEventType(0, 0xFFFFFFFF)
    if idle >= idle_threshold_sec:
        return f"idle_{int(idle)}s"
    screensaver = subprocess.run(
        ["/usr/bin/pgrep", "-x", "ScreenSaverEngine"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2,
    )
    if screensaver.returncode == 0:
        return "screensaver"
    return None


def tick_decision(
    state: dict, now: float, last_loop_ts: float, away_reason: str | None,
    interval_sec: int = DEFAULT_CONFIG["interval_sec"],
) -> tuple[dict, str | None]:
    """Pure deadline advancement and skip decision; never perform a reminder here."""
    updated = dict(state)
    deadline = updated["next_fire_ts"]
    if now < deadline:
        return updated, None
    sleep_gap = now - last_loop_ts > 15 and deadline <= now - 5
    updated["snooze_until"] = None
    updated["next_fire_ts"] = next_aligned_fire(now, interval_sec)
    updated["updated_ts"] = now
    if updated.get("paused"):
        return updated, "paused"
    if sleep_gap:
        return updated, "system_sleep"
    return updated, away_reason if away_reason is not None else "trigger"


def osascript(script: str) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["/usr/bin/osascript", "-e", script],
        capture_output=True, text=True, timeout=8,
    )


def trigger_reminder(force_rex: bool = False) -> str:
    try:
        running = subprocess.run(
            ["/usr/bin/pgrep", "-x", "Rex"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2,
        )
        # Asking AppleScript about an application can launch it: guard every tell.
        if running.returncode == 0:
            probe = osascript(
                'tell application "Rex"\n'
                'return {frontmost, (current session is not missing value)}\n'
                'end tell'
            )
            flags = [value.strip().lower() for value in probe.stdout.strip().split(",")]
            if probe.returncode == 0 and len(flags) == 2:
                frontmost, has_session = (value == "true" for value in flags)
                if (force_rex or frontmost) and has_session:
                    popup = osascript('tell application "Rex" to perform "eye_care_popup"')
                    if popup.returncode == 0:
                        return "rex_popup"
    except (OSError, subprocess.TimeoutExpired) as exc:
        LOG.warning("Rex popup unavailable: %s", exc)
    try:
        notification = osascript(
            'display notification "已连续用眼 20 分钟，请远眺 20 英尺外 20 秒放松眼睛。" '
            'with title "护眼提醒 · 20-20-20"'
        )
        if notification.returncode != 0:
            LOG.error("Notification failed: %s", notification.stderr.strip())
    except (OSError, subprocess.TimeoutExpired) as exc:
        LOG.error("Notification failed: %s", exc)
    return "macos_notification"


def run_daemon(path: Path) -> None:
    now = time.time()
    with state_lock(path):
        state = read_state(path, now)
        if state["snooze_until"] is None or state["next_fire_ts"] <= now:
            state["next_fire_ts"] = next_aligned_fire(now)
            state["snooze_until"] = None
        state["updated_ts"] = now
        write_state(path, state)
        mtime = path.stat().st_mtime_ns
    last_loop_ts = now
    while True:
        now = time.time()
        with state_lock(path):
            current_mtime = path.stat().st_mtime_ns if path.exists() else None
            if current_mtime != mtime:
                state = read_state(path, now)
                mtime = current_mtime
            updated, decision = tick_decision(state, now, last_loop_ts, None)
            if decision is not None:
                # Advance and persist before the potentially slow system calls.
                write_state(path, updated)
                mtime = path.stat().st_mtime_ns
            state = updated
        last_loop_ts = now
        if decision == "trigger":
            try:
                away = detect_away_reason(DEFAULT_CONFIG["idle_threshold_sec"])
            except (OSError, RuntimeError, subprocess.TimeoutExpired) as exc:
                LOG.warning("Away detection failed: %s", exc)
                away = "away_detection_failed"
            if away is not None:
                LOG.info("Reminder skipped: %s", away)
            else:
                LOG.info("Reminder delivered: %s", trigger_reminder())
        elif decision is not None:
            LOG.info("Reminder skipped: %s", decision)
        time.sleep(2)


def change_state(path: Path, command: str, minutes: int | None = None) -> dict:
    now = time.time()
    with state_lock(path):
        state = read_state(path, now)
        if command == "pause":
            state["paused"] = True
        elif command in ("resume", "reset"):
            if command == "resume":
                state["paused"] = False
            state["snooze_until"] = None
            state["next_fire_ts"] = next_aligned_fire(now)
        elif command == "snooze":
            seconds = DEFAULT_CONFIG["snooze_sec"] if minutes is None else minutes * 60
            if seconds <= 0:
                raise ValueError("Snooze minutes must be positive")
            state["paused"] = False
            state["snooze_until"] = now + seconds
            state["next_fire_ts"] = state["snooze_until"]
        state["updated_ts"] = now
        write_state(path, state)
    return state


def status(path: Path) -> dict:
    now = time.time()
    state = read_state(path, now)
    state["remaining_sec"] = max(0, math.ceil(state["next_fire_ts"] - now))
    state["next_fire_clock"] = datetime.fromtimestamp(state["next_fire_ts"]).astimezone().strftime("%H:%M")
    state["state"] = "paused" if state["paused"] else "snoozed" if state["snooze_until"] is not None else "running"
    return state


def install_agent(output: Path, load: bool) -> None:
    home = Path.home()
    agent = {
        "Label": AGENT_LABEL,
        "ProgramArguments": [
            "/usr/bin/python3", str(home / ".config/rex/scripts/eye-care-daemon.py"), "run",
        ],
        "RunAtLoad": True,
        "KeepAlive": True,
        "ThrottleInterval": 10,
        "ProcessType": "Background",
        "StandardOutPath": str(home / "Library/Logs/rex-eye-care.log"),
        "StandardErrorPath": str(home / "Library/Logs/rex-eye-care.error.log"),
        "EnvironmentVariables": {"PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"},
    }
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("wb") as handle:
        plistlib.dump(agent, handle)
    print(f"Wrote {output}")
    if load:
        (home / "Library/Logs").mkdir(parents=True, exist_ok=True)
        subprocess.run(
            ["/bin/launchctl", "bootout", f"gui/{os.getuid()}/{AGENT_LABEL}"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False,
        )
        subprocess.run(
            ["/bin/launchctl", "bootstrap", f"gui/{os.getuid()}", str(output)], check=True,
        )


def main() -> int:
    parser = argparse.ArgumentParser(description="Rex eye-care reminder timer")
    parser.add_argument("--state-file", type=Path, default=STATE_FILE)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("run", "status", "pause", "resume", "snooze", "reset", "trigger", "install-agent"):
        sub = commands.add_parser(name)
        sub.add_argument("--state-file", type=Path, default=argparse.SUPPRESS)
        if name == "status":
            sub.add_argument("--json", action="store_true")
        elif name == "snooze":
            sub.add_argument("minutes", nargs="?", type=int)
        elif name == "trigger":
            sub.add_argument("--force-rex", action="store_true")
        elif name == "install-agent":
            sub.add_argument("--output", type=Path, default=Path.home() / "Library/LaunchAgents" / f"{AGENT_LABEL}.plist")
            sub.add_argument("--load", action="store_true")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s", stream=sys.stdout)
    path = args.state_file.expanduser()
    if args.command == "run":
        run_daemon(path)
    elif args.command == "status":
        current = status(path)
        if args.json:
            print(json.dumps(current, ensure_ascii=False))
        else:
            print(f"{current['state']}: next {current['next_fire_clock']}, "
                  f"{math.ceil(current['remaining_sec'] / 60)} minutes remaining")
    elif args.command in ("pause", "resume", "snooze", "reset"):
        change_state(path, args.command, getattr(args, "minutes", None))
        print(json.dumps(status(path), ensure_ascii=False))
    elif args.command == "trigger":
        print(trigger_reminder(args.force_rex))
    elif args.command == "install-agent":
        install_agent(args.output.expanduser(), args.load)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(0)
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        print(f"Eye care: {exc}", file=sys.stderr)
        sys.exit(1)
