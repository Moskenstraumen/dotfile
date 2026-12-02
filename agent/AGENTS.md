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

- In the top-level `mac` `agy` session (regardless of the active model), focus on planning, decisions, evidence review, and user replies. Route execution by round count and side effects:
  - **Single-turn read-only actions (handle directly in the main session)**: actions that finish in one tool round without modifying state — reading 1–2 known local files (`read_file`), running a single read-only local check (`git status`, `git diff`, or `git log`), or running synchronous `rexian --read` (`path:start-end`) / `rexian --exec` for fast zero-LLM remote file slices, status checks, and diff verification (instead of `ssh <host>` chains, screen-polling, or dumping full source files into context).
  - **Multi-turn or state-changing work (delegate via async interactive `rexian`)**: anything requiring two or more tool rounds, unknown-file search or codebase investigation, any file, config, Git, or Feishu modification, build/test/debug loops, or long or lid-close-resilient jobs. Dispatch locally with `--host mac` and remotely with `--host ali` or `--host stepmind`, using your own client's `rexian` skill directory rather than another client's.
- Do not call `invoke_subagent` or `define_subagent` in the top-level `mac` `agy` session: delegate through `rexian` instead (the `PreToolUse` hook blocks native subagent tools in top-level `mac` `agy` sessions).
- Inside a `rexian` worker (`REXIAN_CHILD=1`), in a non-`mac` `agy` session, or in `pi`, execute tool calls directly instead of delegating routine actions. For `mac`-local or remote parallel or isolated subtasks from `pi`, use interactive `rexian`.
- Interactive `rexian` defaults uniformly across all hosts (`mac`, `ali`, `stepmind`) to `gemini-4-neon` with `--effort high` for `agy` and `gw/gpt-6.1-sol` with `--effort high` for `pi` (override with explicit `--model` or `--effort` when needed). Never nest `rexian` on a remote host or inside a `rexian` worker (`REXIAN_CHILD=1`).
- Give every delegated worker a self-contained prompt that states it is a delegated worker executing tools directly, plus full context, exact paths, read-only vs edit scope, and verification commands. For any worker authorized to edit or run Git operations, assign non-overlapping files across concurrent workers, include all Git workflow and Change boundaries rules verbatim, and inspect actual diffs and verification output directly (via `read_file`, local `git diff`, or `rexian --exec`) before claiming completion, not just worker summaries.

# Git workflow

- Isolate each task/session in one worktree at `<repo-parent>/.worktrees/<repo>/<name>` on branch `agent/<name>` from the main checkout's symbolic branch (ask if HEAD is detached), and initialize submodules from the main checkout's local gitdirs without network fetches.
- Commit verified changes locally on `agent/<name>` with scoped single-line Conventional Commit messages; push only when explicitly requested (PRs are user-managed).
- Merge into the main checkout's base branch when asked or before using changes outside the worktree (submissions, snapshots, deployment, evaluation).
- Before merging, check main-checkout status and ask on overlapping uncommitted files or conflicts (no unrequested stash, overwrite, or conflict resolution); rebase onto an advanced base branch first and merge with `--ff-only` (never leave merge commits).
- If unmerged, state the branch, commit, and worktree path and ask whether to merge; after merge or explicit discard, remove the worktree and task branch and prune worktree references.

# Change boundaries

- Do not add or modify repository tests unless explicitly asked; run verification from outside the repo so no test file enters the diff or a commit.
- Do not edit docs (`docs/`, READMEs, `*.md` in the repo) unless explicitly asked; keep docs byte-identical to `master` (or the repo's default branch) and report any pre-existing doc diff rather than carrying it along.
- Write temporary scripts, scratch files, and verification artifacts outside the repository and delete them immediately after use.

# Research records

- Read and follow your `worklog` skill (`SKILL.md`) before reading, creating, or updating any Feishu research record or its index.
- Inside a `rexian` worker (`REXIAN_CHILD=1`) or any worker not explicitly authorized to publish a worklog update, Feishu documents and the worklog index are read-only; return findings to the main agent to decide, and run the actual `worklog` fetch/plot/lint/write/verify sequence through a single explicitly authorized `--host mac` interactive `rexian` worker (never concurrent writers).
- Never write experiment reports or report drafts to disk on any local or remote host.
