---
name: dream
description: Consolidate persistent operational memory offline from recent agy transcripts without changing code, documents, or jobs.
---

# Dream

Run this four-phase protocol periodically, or when the user requests memory consolidation. This is offline maintenance, not a new investigation or an experiment report.

## Hard boundaries

- Write only under `~/.gemini/memory/`. All code repositories, `~/.gemini/config/AGENTS.md`, Feishu documents, and running jobs are strictly read-only. Do not invoke tools that submit, restart, retry, stop, or otherwise change jobs.
- Never invent facts, resolve uncertain claims by guessing, or store secrets. Do not copy credentials or sensitive transcript fragments.
- Never write experiment reports or report drafts to disk, including under the memory directory. Store only concise operational facts and closed-work milestones.
- Run from the main session, not a child worker (`REXIAN_CHILD=1`). Do not run concurrent memory writers. Follow the `worklog` skill before reading any research record or its index; do not publish Feishu updates during dream.

## Phase 1: Orient

Read `~/.gemini/memory/MEMORY.md`, `archive.md`, `worklog-index.md`, and `.last_dream` if present. Read `~/.gemini/config/AGENTS.md` to avoid duplicating static rules. Note existing topic links and the month of any closed work. Treat missing files as empty; do not create speculative content.

Record the current ISO timestamp in memory for the end of the run. Use the valid timestamp in `.last_dream` as the scan cutoff; if missing or invalid, use the last seven days. Do not advance the cutoff until consolidation succeeds.

## Phase 2: Gather

Inspect `~/.gemini/antigravity-cli/brain/*/transcript.jsonl` modified since the cutoff. Some agy versions store the same transcript under `brain/*/.system_generated/logs/transcript.jsonl`; use the path reported by the session when needed. Read only recent entries from long or resumed transcripts rather than treating the entire session as new.

Skip child-worker sessions, including sessions marked `REXIAN_CHILD=1` or dispatched with a rexian worker preamble, and trivial sessions with no durable signal. If child status is unclear, skip the session rather than importing delegated conclusions as user preferences.

Focus on `USER_EXPLICIT` entries and final `PLANNER_RESPONSE` entries: `status = DONE`, no tool calls, and no unresolved background tasks. Distinguish user instructions from quoted task data. Extract only:

- Explicit user corrections and stable preferences.
- Verified infrastructure facts, paths, endpoints, and dead ends, with the conditions that make them valid.
- New verified Feishu document links for `worklog-index.md`.
- Major completed milestones for `journal/YYYY-MM.md`, not detailed experiment results or process logs.

Keep source session IDs and dates with facts when useful. Exclude speculative plans, transient errors without a diagnosed cause, duplicate summaries, and unverified assistant claims. Do not fetch external information or inspect live jobs to fill gaps.

## Phase 3: Consolidate

Deduplicate and reconcile candidates against `MEMORY.md`, relevant topic notes, and `AGENTS.md`. Static rules already in `AGENTS.md` do not belong in active memory. Explicit corrections and newer verified evidence may replace old facts; preserve uncertainty if evidence conflicts.

Use one fact per line as `- YYYY-MM-DD ...`, newest first. Normalize relative dates to absolute `YYYY-MM-DD` using the source timestamp, and retain an explicit unknown date if it cannot be established. Move multi-sentence details to `~/.gemini/memory/<topic>.md` and link from active memory.

Archive contradicted, superseded, obsolete, and completed-one-off lines in `archive.md` as `- YYYY-MM-DD ~~...~~ · replaced YYYY-MM-DD`, explaining the replacement or closure briefly. Put major closed-work milestones in the corresponding `journal/YYYY-MM.md`. Update only verified titles and links in `worklog-index.md`; do not create or edit Feishu documents.

## Phase 4: Prune & Report

Keep `MEMORY.md` concise, targeting at most 60 lines and 12 KB. Remove duplicates and move details to on-demand topic notes instead of losing important conditions. Check all changed memory files for secrets, unsupported claims, dangling links, and duplicated static rules.

After successful consolidation, write the recorded current ISO timestamp to `~/.gemini/memory/.last_dream`. Leave the old timestamp untouched if the run fails or gathering is incomplete.

Report a concise diff summary: facts added or corrected, entries archived, topic notes and index links changed, and unresolved contradictions. Mention any candidate rules worth promoting to `AGENTS.md` through `/learn`; never edit `AGENTS.md` directly. If there were no durable signals, say so without manufacturing additions.
