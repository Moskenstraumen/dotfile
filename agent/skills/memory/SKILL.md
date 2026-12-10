---
name: memory
description: Maintain dated operational facts and on-demand notes in ~/.gemini/memory.
---

# Memory

Use this skill for quick updates to verified operational facts. Use `/learn` for durable global rules and skills, and `dream` for periodic consolidation. Do not initialize a git repository inside `~/.gemini/memory/`.

## Four-layer boundaries

- `AGENTS.md` (via `/learn`): durable global rules, behavioral preferences, and workflow invariants that rarely expire.
- `~/.gemini/memory/MEMORY.md` (always loaded at `SessionStart`; target at most 60 lines and 12 KB): active, currently valid operational facts such as storage roots, cluster topology, active image tags, frozen datasets, and live constraints.
- On-demand notes (`~/.gemini/memory/<topic>.md`, `journal/YYYY-MM.md`, `archive.md`, `worklog-index.md`): detailed reference notes, monthly closed milestones, superseded facts, and Feishu doc links.
- Feishu `Research` worklog (via `worklog` skill): all experiment recipes, metrics, training curves, and run IDs. Never duplicate experimental metrics into `MEMORY.md` or write report drafts to disk.

## Multi-host sync (`stepmind` single source of truth)

Shared markdown files (`*.md` and `journal/*.md`, excluding local dotfiles) are synced across `stepmind`, `ali`, and `mac` with `~/.gemini/config/skills/memory/scripts/memory-sync` over Rex tailnet (`rexian`):

- On `stepmind`: edit `~/.gemini/memory/...`, then run `~/.gemini/config/skills/memory/scripts/memory-sync push` to sync to `ali` and `mac` (offline hosts are skipped cleanly).
- On `mac` or `ali`: run `~/.gemini/config/skills/memory/scripts/memory-sync pull` before editing so you start from the latest `stepmind` state; after editing, run `~/.gemini/config/skills/memory/scripts/memory-sync push` to verify no concurrent drift on `stepmind`, promote the update to `stepmind`, and sync to the other peer.

## Update a fact

1. On `mac` or `ali`, run `memory-sync pull` first. Read `~/.gemini/memory/MEMORY.md` and any relevant topic note before editing. Do not duplicate static rules already in `~/.gemini/config/AGENTS.md`.
2. Add one dated fact per line as `- YYYY-MM-DD ...`, newest first. Use the date the fact was verified and absolute dates for deadlines or milestones. Keep evidence and uncertainty clear; never infer a fact from an unverified suggestion.
3. Keep `MEMORY.md` concise (at most 60 lines and 12 KB). Put longer details in `~/.gemini/memory/<topic>.md` and link to them from the fact line. Put major completed milestones in `~/.gemini/memory/journal/YYYY-MM.md` rather than keeping one-off work in active memory.
4. Move superseded or obsolete entries to `~/.gemini/memory/archive.md` as `- YYYY-MM-DD ~~...~~ · replaced YYYY-MM-DD`. State the replacement or reason when useful; do not silently overwrite contradictory evidence.
5. Sync `~/.gemini/memory/worklog-index.md` when authorized Feishu document changes alter links or titles. If the index is missing, read the Research root `JUDDwn3a1iwiXSkp9LMcL9Ysned` with `lark-cli wiki +node-list --as bot`. Follow the `worklog` skill before accessing research records; only the main `agy` session on `stepmind` writes Feishu documents.
6. Run `memory-sync push` after updating shared memory files and report the changed facts briefly. Never store secrets, credentials, tokens, or experiment reports and report drafts. A child worker (`REXIAN_CHILD=1`) returns candidate facts to the main session rather than mutating shared memory.
