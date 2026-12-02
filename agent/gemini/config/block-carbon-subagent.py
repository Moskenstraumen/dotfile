#!/usr/bin/env python3
"""PreToolUse hook to block native subagents on Carbon models."""

from __future__ import annotations

import json
import sys

BLOCKED_TOOLS = {"invoke_subagent", "define_subagent"}
DENY_REASON = (
    "Native subagents are disabled on Carbon models because they cannot run gemini-4-neon. "
    "Complete single-turn read-only steps directly, or dispatch multi-turn or state-changing "
    "work via async interactive rexian (~/.gemini/config/skills/rexian/scripts/rexian --host mac|ali|stepmind)."
)


def main() -> int:
    raw = sys.stdin.read()
    try:
        payload = json.loads(raw) if raw.strip() else {}
    except json.JSONDecodeError:
        print(json.dumps({"decision": "allow"}))
        return 0

    if not isinstance(payload, dict):
        print(json.dumps({"decision": "allow"}))
        return 0

    model_name = str(payload.get("modelName") or "").lower()
    tool_call = payload.get("toolCall")
    tool_name = str(tool_call.get("name") or "").lower() if isinstance(tool_call, dict) else ""

    if "carbon" in model_name and tool_name in BLOCKED_TOOLS:
        print(json.dumps({"decision": "deny", "reason": DENY_REASON}))
    else:
        print(json.dumps({"decision": "allow"}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
