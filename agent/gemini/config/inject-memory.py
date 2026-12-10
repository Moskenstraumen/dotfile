#!/usr/bin/env python3
"""Inject operational memory once at SessionStart; never block session startup."""

import json
import os
import sys
from pathlib import Path


def main():
    try:
        if os.environ.get("REXIAN_CHILD") == "1":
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
        json.load(sys.stdin)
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
