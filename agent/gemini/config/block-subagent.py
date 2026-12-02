#!/usr/bin/env python3
"""PreToolUse hook to block native subagents in top-level mac agy sessions."""

from __future__ import annotations

import json
import os
import sys

BLOCKED_TOOLS = {"invoke_subagent", "define_subagent"}
DENY_REASON = (
    "Native subagents are disabled in top-level mac agy sessions. "
    "Complete single-turn read-only steps directly, or dispatch multi-turn or state-changing "
    "work via async interactive rexian (~/.gemini/config/skills/rexian/scripts/rexian --host mac|ali|stepmind)."
)


def main() -> int:
    if os.environ.get("REXIAN_CHILD") == "1":
        print(json.dumps({"decision": "allow"}))
        return 0

    raw = sys.stdin.read()
    try:
        payload = json.loads(raw) if raw.strip() else {}
    except json.JSONDecodeError:
        print(json.dumps({"decision": "allow"}))
        return 0

    if not isinstance(payload, dict):
        print(json.dumps({"decision": "allow"}))
        return 0

    tool_call = payload.get("toolCall")
    tool_name = str(tool_call.get("name") or "").lower() if isinstance(tool_call, dict) else ""

    if tool_name in BLOCKED_TOOLS:
        print(json.dumps({"decision": "deny", "reason": DENY_REASON}))
    else:
        print(json.dumps({"decision": "allow"}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
