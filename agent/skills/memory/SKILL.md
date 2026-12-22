---
name: memory
description: Read and maintain validated global and per-repository operational facts in ~/.agent/memory with revision-checked memory tools.
---

# Memory

Use this skill for quick updates to verified operational facts. Use /learn for durable rules and skills, and dream for periodic consolidation. Both agy and pi use the same engine. Never initialize a git repository inside the memory root. AGENT_MEMORY_DIR overrides the root for isolated use.

## Boundaries and layout

- Static behavioral rules and workflow invariants belong in AGENTS.md via /learn, not active memory.
- Global facts live in ~/.agent/memory/global/<name>.md. Repository facts live in projects/<repo-key>/<name>.md. Each directory has an automatically derived INDEX.md; never edit it manually.
- The repository key comes from the Git remote basename and is shared by all worktrees. If no remote exists, it comes from the main worktree directory. Use memory-ctl resolve-project to check it. Explicit project keys or absolute repository paths are accepted by the entry tools.
- worklog-index.md holds verified Research document titles and links. archive.md holds superseded entries. journal/YYYY-MM.md holds concise closed-work milestones. These are on-demand references, not startup context.
- Experiment recipes, metrics, training curves, and run IDs belong in Feishu Research worklog. Follow the worklog skill before reading research records. Never write experiment reports or drafts to disk, including the memory root.
- Local state (.child_sessions, .dream_state.json, .pull_state.json, .memory.lock) is never synced.

## Read and update

Use memory_list to search metadata and paginate (limit 1..50). Use memory_read for the full body and revision before changing an existing entry. Do not load all bodies at startup. Main sessions receive global and current project indexes; child sessions receive only the current project's index, if it exists.

Use memory_write with scope global or project, name, entry_type (user, feedback, project, or reference), a single-line description of 1..200 characters, and a non-blank body of at most 4096 UTF-8 bytes. For creation, expected_revision must be the literal string "null". For updates, use the exact 64-hex revision returned by memory_read. A revision mismatch is a conflict: read again and reconcile; never automatically retry or force an overwrite.

Keep each entry focused on one responsibility. When approaching the body limit, prune obsolete details or split multi-topic entries into focused single-responsibility files. Include verified dates, conditions, evidence, and uncertainty in the body. Avoid duplicates and static rules already in AGENTS.md. Never store credentials, private keys, tokens, or sensitive transcript fragments; the engine rejects common secret patterns without echoing the value.

Use memory_archive with the exact revision and a concise reason; optionally name a replacement. The engine records the archived description and dates in archive.md, deletes the active file, and rebuilds the index. It also removes empty project scope directories.

The CLI exposes the same operations:

```sh
memory-ctl status
memory-ctl list --scope project --project dotfile
memory-ctl read --scope global --name <name>
memory-ctl write --scope project --name <name> --type reference --description '<summary>' --expected-revision null --body-stdin
memory-ctl archive --scope project --name <name> --expected-revision <revision> --reason '<reason>'
```

## Sync and writer policy

stepmind is the single source of truth; ali and mac are peers. memory_write and memory_archive default to sync=true. On a peer, the engine verifies stepmind is reachable before changing disk. If the source drifted since the last pull, it refreshes local files first; the entry revision check then rejects a stale target update. After mutation, it promotes the snapshot to stepmind and fans out to the remaining peer. On stepmind it fans out directly. Offline peers are skipped cleanly; a failed source promotion is reported and must be reconciled before another mutation.

For explicit batch maintenance, set sync=false (CLI --no-sync), then run memory-ctl sync push once. Never leave a completed batch unsynced. Direct authorized updates to journal/YYYY-MM.md or worklog-index.md also require memory-ctl sync push. On peers, run memory-ctl sync pull before such direct edits. Sync propagates additions, updates, and deletions; memory-ctl sync push --force intentionally bypasses the source drift guard and must not be used to resolve an unexamined conflict. AGENT_MEMORY_NO_SYNC=1 is for isolated verification, not normal operation.

REXIAN_CHILD=1 workers are read-only. MCP exposes only memory_list and memory_read and explicitly denies writes and archives. Do not edit memory files, run sync, or consolidate. Return verified candidate facts to the main session. Child startup records the session ID locally and may derive the project index, but never injects global memory.
