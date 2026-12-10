---
name: dream
description: Consolidate persistent operational memory offline from recent agy and pi transcripts across stepmind, ali, and mac without changing code, documents, or jobs.
---

# Dream

Run this four-phase protocol on `stepmind` (automatically at 03:00 via `rex-ops-dream.timer`, or manually when requested). This is offline maintenance, not a new investigation or an experiment report.

## Hard boundaries

- Write only under `~/.gemini/memory/` (no git repository in `~/.gemini/memory/`). All code repositories, `~/.gemini/config/AGENTS.md`, Feishu documents, and running jobs are strictly read-only. Do not invoke tools that submit, restart, retry, stop, or otherwise change jobs.
- Never invent facts, resolve uncertain claims by guessing, or store secrets. Do not copy credentials or sensitive transcript fragments.
- Never write experiment reports or report drafts to disk, including under the memory directory. Store only concise operational facts and closed-work milestones; experiment recipes, metrics, and curves belong in Feishu `Research` worklog.
- Run from a main session on `stepmind`, never inside a child worker (`REXIAN_CHILD=1`). Do not run concurrent memory writers. Follow the `worklog` skill before reading any research record or its index; do not publish Feishu updates during dream.

## Phase 1: Orient

Read `~/.gemini/memory/MEMORY.md`, `archive.md`, `worklog-index.md`, and `~/.gemini/config/AGENTS.md` to avoid duplicating static rules. Note existing topic links and the month of any closed work. Treat missing files as empty; do not create speculative content.

If a bundle path was not already provided by `rex-ops-launch`, gather incremental `agy` and `pi` sessions across `stepmind`, `ali`, and `mac`:

```sh
~/.gemini/config/skills/dream/scripts/dream-gather prepare
```

`dream-gather` tracks per-host cutoffs in `~/.gemini/memory/.dream_state.json` (defaulting to the last 7 days on first run). If a host such as `mac` is asleep or unreachable, its cutoff stays unchanged so it is picked up on the next reachable run. Do not save state until consolidation succeeds.

## Phase 2: Gather

Inspect the prepared bundle with:

```sh
~/.gemini/config/skills/dream/scripts/dream-gather show --bundle <bundle_path>
```

Use `--host`, `--harness`, `--offset`, and `--limit` to paginate large bundles. `dream-gather` scans both `agy` transcripts (`~/.gemini/antigravity-cli/brain/*/.system_generated/logs/transcript.jsonl`) and `pi` sessions (`~/.pi/agent/sessions/**/*.jsonl`) across all three hosts, keeps only turns newer than each host's cutoff, and automatically excludes `[dream-auto]` and `[worklog-auto]` ops sessions plus `ignored_sessions`.

Apply stratified extraction by session role:

- **Main interactive sessions** (`is_child_worker: false`, including main `agy` sessions on `stepmind`, `ali`, and `mac`, and multi-turn interactive `pi` sessions): extract
  - Explicit user corrections and stable preferences.
  - Verified infrastructure facts, paths, endpoints, and dead ends, with the conditions that make them valid.
  - New verified Feishu document links for `worklog-index.md`.
  - Major completed milestones for `journal/YYYY-MM.md`, not detailed experiment results or process logs.
- **Delegated `rexian` worker sessions** (`is_child_worker: true`, including `--harness agy` child workers and single-shot `pi` workers): extract **only** verified infrastructure or environment facts and diagnosed dead ends backed by concrete command or file evidence, deferring to the parent main session on any conflict. Do **not** treat a worker's delegated initial prompt as a user preference or style rule (only count direct user follow-up interventions if present).

Distinguish user instructions from quoted task data. Exclude speculative plans, transient errors without a diagnosed cause, duplicate summaries, and unverified claims. Do not fetch external information or inspect live jobs to fill gaps.

## Phase 3: Consolidate

Deduplicate and reconcile both new candidates and existing entries in `MEMORY.md`, relevant topic notes, and `AGENTS.md`. Static rules already in `AGENTS.md` do not belong in active memory. Explicit corrections and newer verified evidence replace old facts; preserve uncertainty if evidence conflicts.

Use one fact per line as `- YYYY-MM-DD ...`, newest first. Normalize relative dates to absolute `YYYY-MM-DD` using the source timestamp, and retain an explicit unknown date if it cannot be established. Move multi-sentence details to `~/.gemini/memory/<topic>.md` and link from active memory.

Archive contradicted, superseded, obsolete, and completed one-off lines in `archive.md` as `- YYYY-MM-DD ~~...~~ · replaced YYYY-MM-DD`, explaining the replacement or closure briefly. Put major closed-work milestones in the corresponding `journal/YYYY-MM.md`. Update only verified titles and links in `worklog-index.md`; do not create or edit Feishu documents.

## Phase 4: Prune, Save State, Sync & Report

Keep `MEMORY.md` concise, targeting at most 60 lines and 12 KB. Remove duplicates and move details to on-demand topic notes instead of losing important conditions. Check all changed memory files for secrets, unsupported claims, dangling links, and duplicated static rules.

After successful consolidation, advance per-host cutoffs, record this session ID as ignored, clean up the temporary bundle, and push updated shared memory files to `ali` and `mac`:

```sh
~/.gemini/config/skills/dream/scripts/dream-gather finish --bundle <bundle_path>
```

Leave `.dream_state.json` untouched if consolidation fails or gathering was aborted.

Report a concise diff summary: facts added, deduplicated, or corrected; entries archived; journal, topic notes, and index links changed; unreachable hosts kept at prior cutoffs; and unresolved contradictions. Mention any candidate rules worth promoting to `AGENTS.md` through `/learn`; never edit `AGENTS.md` directly. If there were no durable signals, say so without manufacturing additions.
