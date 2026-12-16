#!/usr/bin/env python3
"""memory-ctl: shared entry operations, startup injection, and cross-host sync."""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
    from memory import core, sync
else:
    from . import core, sync


def inject(cwd: str | None = None, format: str = "plain") -> str | dict:
    """Startup is fail-open, including malformed hook input and unavailable git."""
    try:
        child = os.environ.get("REXIAN_CHILD") == "1"
        if format == "agy-hook":
            payload = json.load(sys.stdin)
            if not isinstance(payload, dict):
                return {}
            paths = payload.get("workspacePaths")
            directory = cwd or payload.get("cwd") or (paths[0] if isinstance(paths, list) and paths else None) or os.getcwd()
            sid = payload.get("conversationId")
            if child and isinstance(sid, str) and sid.strip():
                core.record_child_session(sid.strip())
        else:
            directory = cwd or os.getcwd()
        content = core.build_startup_injection(directory, child)
        if format == "agy-hook":
            return {"injectSteps": [{"systemMessage": {"systemMessage": content}}]} if content else {}
        return content
    except Exception:
        return {} if format == "agy-hook" else ""


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("status")
    resolve = commands.add_parser("resolve-project")
    resolve.add_argument("cwd", nargs="?", default=os.getcwd())
    index = commands.add_parser("reindex")
    index.add_argument("--scope", choices=("global", "project"))
    index.add_argument("--project")
    for name in ("list", "read", "write", "archive"):
        command = commands.add_parser(name)
        command.add_argument("--scope", choices=("global", "project"), required=True)
        command.add_argument("--project")
        if name != "list":
            command.add_argument("--name", required=True)
        if name in ("write", "archive"):
            command.add_argument("--expected-revision", required=True)
            command.add_argument("--no-sync", action="store_true")
        if name == "list":
            command.add_argument("--query", default="")
            command.add_argument("--offset", type=int, default=0)
            command.add_argument("--limit", type=int, default=20)
        elif name == "write":
            command.add_argument("--type", dest="entry_type", choices=core.ENTRY_TYPES, required=True)
            command.add_argument("--description", required=True)
            body = command.add_mutually_exclusive_group()
            body.add_argument("--body")
            body.add_argument("--body-stdin", action="store_true")
        elif name == "archive":
            command.add_argument("--reason", required=True)
            command.add_argument("--replacement", default="")
    injection = commands.add_parser("inject")
    injection.add_argument("--cwd")
    injection.add_argument("--format", choices=("plain", "agy-hook"), default="plain")
    record = commands.add_parser("record-child")
    record.add_argument("session_id")
    transfer = commands.add_parser("sync").add_subparsers(dest="direction", required=True)
    for direction in ("pull", "push"):
        command = transfer.add_parser(direction)
        command.add_argument("--timeout", default="90s")
        command.add_argument("--quiet", action="store_true")
        if direction == "push":
            command.add_argument("--hosts", default="")
            command.add_argument("--strict", action="store_true")
            command.add_argument("--force", action="store_true")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = vars(build_parser().parse_args(argv))
    command = args.pop("command")
    try:
        if command == "inject":
            result = inject(**args)
            print(json.dumps(result, ensure_ascii=False) if isinstance(result, dict) else result, end="\n" if result else "")
            return 0
        if command == "status":
            result = core.status()
        elif command == "resolve-project":
            result = core.resolve_project(**args)
        elif command == "record-child":
            core.record_child_session(**args)
            result = {"recorded": True}
        elif command == "reindex":
            sync.deny_child()
            result = core.reindex(**args)
        elif command == "sync":
            direction = args.pop("direction")
            args["timeout"] = sync.parse_timeout(args["timeout"])
            result = sync.pull(**args) if direction == "pull" else sync.push(**args)
            if args["quiet"]:
                return 0
        elif command == "list":
            result = core.list_entries(**args)
        elif command == "read":
            result = core.read_entry(**args)
        else:
            should_sync = not args.pop("no_sync")
            if command == "write":
                stdin = args.pop("body_stdin")
                args["body"] = sys.stdin.read(16385) if stdin else args["body"] or ""
            prepared = sync.prepare_mutation_sync(should_sync)
            result = core.write_entry(**args) if command == "write" else core.archive_entry(**args)
            result["sync"] = sync.commit_mutation_sync(prepared)
        # Compact serialization preserves memory_list's 8 KiB bound.
        print(json.dumps(result, ensure_ascii=False))
        return 0
    except core.MemoryError as exc:
        print(f"memory-ctl: {exc}", file=sys.stderr)
        return 1
    except Exception:
        print("memory-ctl: operation failed", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
