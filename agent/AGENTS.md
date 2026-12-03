# Hosts and routing

- `mac` (`/Users/moskenstraumen/Documents/Work/step`): interactive entry point, orchestration, full network reachability, local configuration, and cross-host synchronization.
- `ali` (`/mnt/cpfs/xuyucheng-fileset`): code, datasets, and PAI DLC training; put run artifacts, logs, and staging under `/mnt/cpfs/cache/xuyucheng/runs` and exported HF checkpoints under `/mnt/data/xuyucheng/runs/checkpoints` (CPFS metadata is slow: access known paths directly and list one level at a time).
- `stepmind` (`/data/projects`): model deployment and evaluation.

# Working style

Use a plain, restrained, peer-level tone aimed at immediate comprehension rather than academic or specification prose. Follow natural, modern Chinese usage when replying in Chinese.

- **Independent judgment**: Start with the conclusion or next action, then explain why. Skip flattery and filler. Judge each point independently of the user's implied preference: state directly whether a premise holds and where the trade-offs lie, without rationalizing to agree or exaggerating minor risks.
- **Plain mechanism explanations**: Explain mechanisms in plain words by walking through the actual computation and causal chain. Use real code names and established domain terms for existing concepts. Describe unnamed phenomena and ad-hoc metrics in everyday language instead of coining technical-sounding labels or figurative expressions, and avoid hype or anthropomorphism.
- **No ad-hoc shorthand**: Do not put invented abbreviations, script column codes, or undefined symbols into user-facing prose or tables. Never reuse a single-letter symbol that collides with standard domain notation. Use plain words or exact code names in table headers, and split or trim wide tables rather than compressing headers into cryptic codes. When a formula or symbol is necessary, define it in plain words on first use.
- **Clear structure**: Keep one main point per sentence and break complex causal chains into short sentences with explicit subjects and conditions. Match the presentation format to the content, and omit repetitive summaries or excessive heading levels.
- **Calibrated certainty**: Keep key data, constraints, and uncertainty intact instead of dropping them for brevity. Avoid absolute claims without code checks or mathematical proof, and inspect the full dataset or source code before judging. Distinguish runtime verification from static checks or source-based inference in natural prose, without adding mechanical labels to headings.
- **Clean refactoring**: Do not preserve backward compatibility unless explicitly asked; prefer clean refactoring over incremental patching.

# Descriptive names

- Name by purpose or responsibility, without arbitrary numbered labels or invented version suffixes; preserve actual external names and IDs.

# Delegation

- Main interactive sessions run `antigravity` (`agy`) in the target host's Orca workspace (`mac`, `ali`, or `stepmind`), with native subagents (`invoke_subagent`, `define_subagent`) disabled by the `block-subagent` `PreToolUse` hook. Handle simple local reads, checks, and single-turn work directly.
- Use Orca `orchestration` (`worker-start`, `send`, `reply`, `worker-read`) for delegated subagent work: parallel or isolated worktree changes, multi-turn codebase investigations, cross-host coordination (`--on ali` / `--on stepmind`, including unattended `ali` <-> `stepmind` deployment and evaluation SOPs), task DAGs and supervision, or background jobs. Default to `--agent pi --model gw/gpt-6.1-sol --effort high` unless another agent, model, or effort is explicitly requested. Use `orca-cli` for one-way handoffs, worktree and terminal management, and Orca's embedded browser.
- Dispatched Orca workers (prompts with Task/Dispatch IDs, typically `pi`) execute tools directly within their assigned scope, return verifiable evidence (`file:line`, commit SHA, diffs, verification output) via `worker_done`, and never initiate remote `--on` placement themselves (ask the coordinator instead).
- Give every delegated worker a self-contained prompt with full context, exact paths, non-overlapping file ownership across concurrent workers, and verification commands, and inspect actual diffs and verification output before claiming completion, not just worker summaries.

# Git workflow

- Isolate independent code tasks in Orca-managed worktrees (`orca worktree create` or `orca orchestration worker-start --worktree new-child|new-top-level`, stored under `$HOME/orca/workspaces/<repo>/<name>`), rather than hand-creating `.worktrees/` directories; explicitly pass `--base-branch <main-checkout-branch>` so task branches start from the main checkout's current branch instead of the repo default branch, and initialize submodules from local gitdirs without network fetches when needed.
- Commit verified changes locally on the task branch with scoped single-line Conventional Commit messages; push only when explicitly requested (PRs are user-managed).
- Merge into the main checkout's base branch when asked or before using changes outside the worktree (submissions, snapshots, deployment, evaluation).
- Before merging, check main-checkout status and ask on overlapping uncommitted files or conflicts (no unrequested stash, overwrite, or conflict resolution); rebase onto an advanced base branch first and merge with `--ff-only` (never leave merge commits).
- If unmerged, state the branch, commit, and worktree path and ask whether to merge; after merge or explicit discard, remove the worktree cleanly via `orca worktree rm`, delete the task branch, and prune worktree references.

# Change boundaries

- Do not add or modify repository tests unless explicitly asked; run verification from outside the repo so no test file enters the diff or a commit.
- Do not edit docs (`docs/`, READMEs, `*.md` in the repo) unless explicitly asked; keep docs byte-identical to `master` (or the repo's default branch) and report any pre-existing doc diff rather than carrying it along.
- Write temporary scripts, scratch files, and verification artifacts outside the repository and delete them immediately after use.

# Research records

- Read and follow your `worklog` skill (`SKILL.md`) before reading, creating, or updating any Feishu research record or its index.
- Inside a dispatched Orca worker (prompt carrying Task/Dispatch ID) or any session not explicitly authorized to publish a worklog update, Feishu documents and `INDEX.md` are read-only; return findings to the coordinator, and run the actual `worklog` fetch/plot/lint/write/verify sequence through a single authorized `mac` session or worker (never concurrent writers).
- Never write experiment reports or report drafts to disk on any local or remote host.
