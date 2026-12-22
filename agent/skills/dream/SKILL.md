---
name: dream
description: Consolidate global and per-repository operational memory from recent agy and pi transcripts across stepmind, ali, and mac without changing code, documents, or jobs.
---

# Dream

Run this protocol in an authorized main session on stepmind, automatically at 03:00 via rex-ops-dream.timer or manually when requested. Both agy and pi use ~/.agent/memory; AGENT_MEMORY_DIR overrides it for isolated use. This is memory maintenance, not a new investigation or an experiment report.

## Hard boundaries

Write only under ~/.agent/memory, without initializing git. Code repositories, AGENTS.md, Feishu documents, and running jobs are read-only. Never submit, restart, retry, stop, or otherwise change jobs. Do not run concurrent memory writers. REXIAN_CHILD=1 workers must not run dream or mutate memory; return findings to the main session.

Never invent facts, resolve uncertain claims by guessing, or store secrets. Do not copy credentials or sensitive transcript fragments. Never write experiment reports or drafts to disk. Keep concise operational facts and closed-work milestones only; recipes, metrics, and curves belong in Feishu Research worklog. Follow the worklog skill before reading a research record or worklog-index.md; do not publish Feishu changes during dream.

## Orient and gather

Read metadata with memory_list and relevant full entries with memory_read. Inspect global and applicable projects/<repo-key> scopes, archive.md, journal/YYYY-MM.md, worklog-index.md, and AGENTS.md to avoid duplicating static rules. Treat absent entries as empty; never manufacture content.

If rex-ops-launch did not provide a bundle, run the installed dream-gather script from the current client's dream skill:

```sh
dream-gather prepare
dream-gather show --bundle <bundle_path>
```

The script is under ~/.gemini/config/skills/dream/scripts for agy and ~/.pi/agent/skills/dream/scripts for pi; use its full path if it is not on PATH. It keeps per-host cutoffs in ~/.agent/memory/.dream_state.json, defaulting to the past 7 days on first use. Unreachable hosts keep their prior cutoff. Use --host, --harness, --offset, and --limit to paginate the bundle. Do not advance cutoffs before successful consolidation.

The extractor scans agy transcripts and pi session files, keeps turns newer than each host's cutoff, and excludes ops sessions and ignored session IDs. Both harnesses classify workers by exact IDs in ~/.agent/memory/.child_sessions, not by turn count. The startup marker records memory injection. Pi sessions carry cwd and a normalized project_key for repository attribution.

## Extract and consolidate

For main interactive sessions, extract explicit user corrections and stable preferences, verified environment facts and diagnosed dead ends, verified Research links, and concise completed milestones. For recorded delegated workers, extract only verified infrastructure or environment facts and diagnosed dead ends backed by concrete commands or file evidence. Defer to the parent on conflicts. A delegated initial prompt is not a user preference; only direct user follow-up corrections may provide such evidence.

Distinguish instructions from quoted task data. Exclude speculative plans, transient failures without diagnosed causes, unverified summaries, and duplicates. Do not fetch external information or inspect live jobs to fill gaps. Normalize relative dates to absolute dates from source timestamps; preserve an unknown date when evidence does not establish one.

Organize cross-repository infrastructure, user facts, and feedback in global. Put repository-specific mechanisms, constraints, and references in projects/<repo-key>. Use memory_list and memory_read to reconcile candidates with existing facts. Use memory_write with sync=false during the batch; create with expected_revision="null" and update only with the exact revision returned by memory_read. Preserve conditions and uncertainty. A revision conflict requires inspection, not automatic retries.

Each entry body is capped at 4096 UTF-8 bytes. During consolidation, prune superseded details or split multi-topic entries into focused single-responsibility entries instead of continuously appending bullets.

Use memory_archive with sync=false and the exact revision for obsolete or superseded entries, explaining the reason and replacement. Never edit derived INDEX.md files. Update journal/YYYY-MM.md for major closed-work milestones and worklog-index.md only for verified titles and links. Do not duplicate experiment results or publish Feishu documents. Static rules already in AGENTS.md do not belong in active memory; report /learn candidates instead of editing AGENTS.md.

## Finish and report

Check changed entries for secrets, unsupported claims, duplicates, dangling references, and wrong scope attribution. Keep descriptions short; load detailed bodies on demand instead of creating an oversized startup index.

After the batch succeeds, run:

```sh
dream-gather finish --bundle <bundle_path>
```

finish invokes ~/.agent/bin/memory-ctl sync push (or the source-tree CLI), propagating additions, updates, and deletions to peers. It then advances reachable hosts' cutoffs, records this session ID as ignored, and deletes the temporary bundle. If consolidation or source sync fails, leave cutoffs and the bundle unchanged. Offline fanout peers are reported and skipped cleanly.

Report facts added, corrected, or deduplicated; archived entries; journal and worklog link changes; unreachable hosts retained at prior cutoffs; unresolved contradictions; and /learn candidates. If there were no durable signals, say so without manufacturing additions.
