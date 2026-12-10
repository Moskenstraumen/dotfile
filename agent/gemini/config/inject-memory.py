#!/usr/bin/env python3
"""Inject operational memory once at SessionStart; never block session startup."""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path


def record_child_session(payload: dict) -> None:
    conv_id = str(payload.get("conversationId") or "").strip()
    if not conv_id:
        return
    path = Path.home() / ".gemini/memory/.child_sessions"
    path.parent.mkdir(parents=True, exist_ok=True)
    existing = []
    if path.is_file():
        existing = [line.strip() for line in path.read_text(encoding="utf-8", errors="ignore").splitlines() if line.strip()]
    if conv_id in existing:
        return
    existing.append(conv_id)
    tmp = path.with_name(f".child_sessions.tmp.{os.getpid()}")
    tmp.write_text("\n".join(existing[-500:]) + "\n", encoding="utf-8")
    os.replace(tmp, path)


def main():
    try:
        payload = json.load(sys.stdin)
        if os.environ.get("REXIAN_CHILD") == "1":
            if isinstance(payload, dict):
                record_child_session(payload)
            return {}
        path = Path.home() / ".gemini/memory/MEMORY.md"
        if not path.is_file():
            return {}
        with path.open("rb") as stream:
            data = stream.read(20_001)
        if len(data) > 20_000:
            data = data[:20_000].rsplit(b"\n", 1)[0] if b"\n" in data[:20_000] else b""
        memory = data.decode("utf-8").strip()
        if not memory:
            return {}
        content = (
            "Operational memory from ~/.gemini/memory/MEMORY.md. "
            "Use ~/.gemini/memory/worklog-index.md, ~/.gemini/memory/archive.md, "
            "and ~/.gemini/memory/journal/ on demand; do not load them automatically.\n\n"
            + memory
        )
        return {"injectSteps": [{"systemMessage": {"systemMessage": content}}]}
    except Exception:
        return {}


if __name__ == "__main__":
    print(json.dumps(main(), ensure_ascii=True, allow_nan=False))
