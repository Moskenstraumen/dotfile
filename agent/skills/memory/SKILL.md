---
name: memory
description: Maintain dated operational facts and on-demand notes in ~/.gemini/memory.
---

# Memory

Use this skill for quick updates to verified operational facts. Use `/learn` for durable global rules and skills, and `dream` for periodic consolidation.

## Update a fact

1. Read `~/.gemini/memory/MEMORY.md` and any relevant topic note first. Do not duplicate static rules in `~/.gemini/config/AGENTS.md`.
2. Add one dated fact per line as `- YYYY-MM-DD ...`, newest first. Use the date the fact was verified and absolute dates for deadlines or milestones. Keep evidence and uncertainty clear; never infer a fact from an unverified suggestion.
3. Keep `MEMORY.md` concise, targeting at most 60 lines and 12 KB. Put longer details in `~/.gemini/memory/<topic>.md` and link to them from the fact line. Put major completed milestones in `~/.gemini/memory/journal/YYYY-MM.md` rather than retaining one-off work in active memory.
4. Move superseded or obsolete entries to `~/.gemini/memory/archive.md` as `- YYYY-MM-DD ~~...~~ · replaced YYYY-MM-DD`. State the replacement or reason when useful; do not silently overwrite contradictory evidence.
5. Sync `~/.gemini/memory/worklog-index.md` when authorized Feishu document changes alter links or titles. If the index is missing, read the Research root `JUDDwn3a1iwiXSkp9LMcL9Ysned` with `lark-cli wiki +node-list --as bot`. Follow the `worklog` skill before accessing research records; only the main `agy` session on `stepmind` writes Feishu documents.
6. Report the changed facts briefly. Never store secrets, credentials, tokens, or experiment reports and report drafts. A child worker (`REXIAN_CHILD=1`) returns candidate facts to the main session rather than mutating shared memory.
