# Hosts and routing

- `stepmind` (`/data/projects`): always-on primary Rex and `agy` host, model deployment, evaluation, and Feishu research worklog maintenance; personal writable JuiceFS at `/mnt/ws-jfs/xuyucheng-hw`.
- `mac` (`/Users/moskenstraumen/Documents/Work/step`): local interactive client (`Rex.app`), full network reachability, and GitLab reverse tunnel to `ali`.
- `ali` (`/mnt/cpfs/xuyucheng-fileset`): code, datasets, and PAI DLC training; put run artifacts, logs, and staging under `/mnt/cpfs/cache/xuyucheng/runs` (CPFS metadata is slow: access known paths directly and list one level at a time).

# Working style

- Start with the conclusion or next action, then explain why; skip flattery and filler. Judge each premise and trade-off independently of the user's preference, without rationalizing to agree or exaggerating minor risks.
- Use plain, restrained, formal, peer-level technical prose for immediate comprehension, not academic or specification prose; use natural modern Chinese. Explain actual computation and causal chains with real code names and established domain terms; describe unnamed phenomena and ad-hoc metrics in everyday words, without hype, anthropomorphism, invented labels, slang, colloquial abbreviations, figurative jargon, slash-separated lists, or excessive parentheses or bold. Keep English terms such as pattern, thinking, rollout, mask, trajectory, and pairwise; never use "双盲". Name by purpose or responsibility, without arbitrary numbered labels or invented version suffixes; preserve external names and IDs.
- Do not use invented abbreviations, script column codes, undefined symbols, or single-letter symbols colliding with standard notation in prose or tables. Use plain words or exact code names in headers; split or trim wide tables rather than use cryptic headers. Define necessary formulas and symbols in plain words on first use.
- Keep one main point per short sentence, with explicit subjects and conditions in causal chains; match format to content and omit repetitive summaries and excessive heading levels.
- Preserve key data, constraints, and uncertainty. Avoid absolute claims without code checks or mathematical proof; inspect the full source or dataset before judging. Distinguish runtime verification from static checks or source inference naturally, without mechanical heading labels.
- Read the actual contract and implementation before changing behavior and fail fast on violations. Prefer clean refactoring over incremental patching; do not preserve backward compatibility unless asked, or add multi-layer fallbacks, speculative compatibility paths, or dead branches.
- Before large jobs on a new cluster or topology, offline-render the full environment, CLI flags, quotas, and mounts and diff against a working reference. Never auto-retry failed or stalled jobs: diagnose the root cause first and let the user decide the fix.
- Feishu research worklog reads, writes, and verification strictly use `--as bot` with no fallback; non-worklog external reads may fall back from `--as bot` to `--as user`. All writes strictly use `--as bot`.
- Non-worklog Feishu technical references use plain prose: no commit SHAs in prose, casual bolding, or `1.`、`2.`、`3.` numbered headings; put a blank line before each H1.

# Delegation

- Main interactive sessions run `antigravity` (`agy`) inside Rex on `stepmind`, `ali`, or `mac`; native `invoke_subagent` and `define_subagent` are disabled by the `block-subagent` `PreToolUse` hook. Top-level `agy` (`REXIAN_CHILD` unset) coordinates planning, decisions, diff and verification review, replies, Feishu `worklog` on `stepmind`, `~/.agent/memory/`, post-review fast-forward merges and cleanup; handle local read-only checks, sync cross-host `rexian --read` and `--exec`, and trivial few-line single-file edits needing no worktree or verification loop directly.
- Delegate code implementation, multi-file edits or refactoring, isolated worktree Git operations, build, test, and debug loops, multi-turn investigations, parallel tasks, and cross-host multi-step work via async interactive `rexian`, including on the local host. Main `agy` must not edit repository code directly for these tasks; follow `rexian/SKILL.md` for launch details.
- Standalone `pi` sessions and `REXIAN_CHILD=1` workers execute tools directly within scope, including edits, worktree Git operations, and verification loops. Workers never invoke `rexian` recursively and return verifiable `file:line` evidence, commit SHA, diffs, and verification output.
- Give every worker a self-contained prompt with full context, exact paths, read-only versus edit scope, non-overlapping concurrent file ownership, and verification commands; inspect actual diffs and verification output directly before claiming completion, not just worker summaries.

# Git workflow

- Isolate independent tasks in `<repo-parent>/.worktrees/<repo>/<name>` on `agent/<name>` from the main checkout's current symbolic branch; ask on detached HEAD. Initialize needed submodules from local gitdirs without network fetches.
- Commit verified changes locally with scoped single-line Conventional Commit messages; push only when explicitly asked, with PRs user-managed. Merge into the main base branch when asked or before using changes outside the worktree for submissions, snapshots, deployment, or evaluation.
- Before merging, check main status and ask on overlapping uncommitted files or conflicts; never stash, overwrite, or resolve conflicts without permission. Rebase onto an advanced base first and merge with `--ff-only`; never leave merge commits.
- If unmerged, report branch, commit, and worktree and ask whether to merge. After merge or explicit discard, use `git worktree remove`, delete the task branch, and run `git worktree prune`.

# Change boundaries

- Do not add or modify repository tests unless explicitly asked; verify outside the repo so no test file enters a diff or commit.
- Do not edit docs (`docs/`, READMEs, repository `*.md`) unless explicitly asked; keep them byte-identical to `master` or the default branch and report pre-existing doc diffs rather than carry them along.
- Write temporary scripts, scratch files, and verification artifacts outside the repo and delete them immediately after use.

# Research records and memory

- Follow `worklog/SKILL.md` before reading, creating, or editing Feishu research records; find links in `~/.agent/memory/worklog-index.md`, falling back to `lark-cli wiki +node-list --as bot` on Research root `JUDDwn3a1iwiXSkp9LMcL9Ysned`. Feishu docs are read-only for workers and unauthorized sessions; return findings to the main session. Only main authorized `agy` on `stepmind` runs the worklog fetch, plot, lint, write, and verify sequence as single writer, never concurrently. Never write experiment reports or drafts to disk on any host.
- Both `agy` and `pi` keep persistent operational facts in `~/.agent/memory/` (`AGENT_MEMORY_DIR` overrides): cross-repo facts in `global/`, repo facts in `projects/<repo-key>/`, validated Markdown entries and derived `INDEX.md`, not manually maintained startup files. `stepmind` is the single source of truth; follow `memory` and `dream` skills. Use `memory_list` and `memory_read` on demand, and `memory_write` and `memory_archive` with exact revisions for authorized updates; `memory-ctl` provides equivalent operations and cross-host sync.
- Main sessions inject global and project indexes at most once per branch; `REXIAN_CHILD=1` workers inject only the project index, never global, have read-only memory MCP tools, and return candidate facts to the main session. Load Research links in `worklog-index.md`, superseded entries in `archive.md`, and closed milestones in `journal/YYYY-MM.md` on demand; update Research links only under `worklog` and run `memory-ctl sync push` whenever the index changes.
- Use `/learn` for durable rules and skills, `memory` for quick facts, and `dream` for periodic consolidation across `agy` and `pi`; batch dream mutations use `sync=false` followed by `dream-gather finish` to sync and advance cutoffs.
