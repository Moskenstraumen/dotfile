#!/usr/bin/env python3
"""Terminal window title for Antigravity CLI (agy).

Prints the conversation title (falling back to conversation_summaries.db when agy
omits conversation_title for new conversations, then to directory basename) plus
[active] when background tasks or running subagents are active.
"""

from __future__ import annotations

import json
import os
import re
import sqlite3
import sys

CONV_ID_RE = re.compile(r"^[0-9a-fA-F-]+$")


def normalize(text: str) -> str:
    return re.sub(r"\s+", " ", text).strip()


def lookup_summary_title(conv_id: str, transcript_path: str) -> str:
    if not conv_id or not CONV_ID_RE.fullmatch(conv_id):
        return ""
    home = os.path.expanduser("~")
    candidates: list[str] = []
    if "/brain/" in transcript_path:
        candidates.append(transcript_path.split("/brain/", 1)[0] + "/conversation_summaries.db")
    candidates.extend(
        [
            os.path.join(home, ".gemini", "antigravity-cli", "conversation_summaries.db"),
            os.path.join(home, ".gemini", "antigravity", "conversation_summaries.db"),
        ]
    )
    seen: set[str] = set()
    for db_path in candidates:
        if db_path in seen or not os.path.isfile(db_path):
            continue
        seen.add(db_path)
        con = None
        try:
            con = sqlite3.connect(db_path, timeout=0.1)
            con.execute("PRAGMA query_only = ON;")
            row = con.execute(
                "SELECT title FROM conversation_summaries WHERE conversation_id = ? LIMIT 1",
                (conv_id,),
            ).fetchone()
            if row and row[0]:
                cleaned = normalize(str(row[0]))
                if cleaned:
                    return cleaned
        except Exception:
            continue
        finally:
            if con is not None:
                try:
                    con.close()
                except Exception:
                    pass
    return ""


def main() -> int:
    raw = sys.stdin.read()
    try:
        payload = json.loads(raw) if raw.strip() else {}
    except Exception:
        payload = {}
    if not isinstance(payload, dict):
        payload = {}

    title = normalize(str(payload.get("conversation_title") or ""))
    conv_id = str(payload.get("conversation_id") or payload.get("session_id") or "")
    transcript_path = str(payload.get("transcript_path") or "")

    workspace = payload.get("workspace")
    cwd = ""
    if isinstance(workspace, dict) and workspace.get("current_dir"):
        cwd = str(workspace["current_dir"])
    elif payload.get("cwd"):
        cwd = str(payload["cwd"])

    active = 0
    try:
        active += int(payload.get("task_count") or 0)
    except (TypeError, ValueError):
        pass
    subagents = payload.get("subagents")
    if isinstance(subagents, list):
        active += sum(
            1 for item in subagents if isinstance(item, dict) and item.get("status") == "running"
        )

    if not title:
        title = lookup_summary_title(conv_id, transcript_path)

    home = os.path.expanduser("~")
    if title:
        label = title
    elif not cwd:
        label = "agy"
    elif cwd.rstrip("/") == home.rstrip("/"):
        label = "~"
    elif cwd == "/":
        label = "/"
    else:
        label = os.path.basename(cwd.rstrip("/")) or cwd

    if active > 0:
        print(f"{label} [{active}]")
    else:
        print(label)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
