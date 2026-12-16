#!/usr/bin/env python3
"""Thin shared-memory SessionStart hook; never block startup."""

from __future__ import annotations

import importlib.util
import json
import sys
from pathlib import Path


def main() -> dict:
    try:
        sibling = Path(__file__).resolve().parents[2] / "memory/cli.py"
        path = sibling if sibling.is_file() else Path.home() / ".agent/lib/memory/cli.py"
        spec = importlib.util.spec_from_file_location("agent_memory_cli", path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module.inject(format="agy-hook")
    except Exception:
        return {}


if __name__ == "__main__":
    print(json.dumps(main(), ensure_ascii=False, allow_nan=False))
