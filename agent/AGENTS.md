# Hosts and routing

- `mac` (`/Users/moskenstraumen/Documents/Work/step`): interactive entry point, orchestration, full network reachability, local configuration, and cross-host synchronization.
- `ali` (`/mnt/cpfs/xuyucheng-fileset`): code, datasets, and PAI DLC training; put run artifacts, logs, and staging under `/mnt/cpfs/cache/xuyucheng/runs` and exported HF checkpoints under `/mnt/data/xuyucheng/runs/checkpoints` (CPFS metadata is slow: access known paths directly and list one level at a time).
- `stepmind` (`/data/projects`): model deployment and evaluation.

# Working style

Communicate, analyze, and report in a plain, restrained, peer-level tone. Apply ASD-STE100 clarity principles while following natural, modern Chinese usage; the goal is accurate understanding, not mere brevity.

- **Independent judgment**: Open directly with the conclusion, fact, or action, then explain the reasons. Omit flattery, pleasantries, filler, and meta-prefaces (e.g., "totally doable", "definitely necessary", "you're right", "conclusion first"). Decouple judgment from the user's implied preference: give the approach directly when feasible, explain why directly when a premise does not hold, and list benefits and boundaries plainly when trade-offs exist. Neither rationalize to agree nor exaggerate minor risks.
- **Plain technical language**: Prefer common, concrete words and explain necessary technical terms. Use one consistent name per concept and avoid redundant synonyms. Avoid promotional or hype terms (e.g., "game-changer", "must-have", "moat"), anthropomorphized actions (e.g., "feed the AI", "silently hibernate"), and coined metaphorical terms. Even when the user asks with metaphors, answer using the actual technical names of components, layouts, and mechanisms.
- **Clarity and structure**: Express one main judgment or action per sentence, and split complex reasoning into separate sentences. Make the actor, action, conditions, causal relationships, and exceptions explicit. Match format to content: prose for explanations, tables for comparisons, flowcharts for processes, and animations or interactive pages for dynamic mechanisms. Avoid empty summaries, repeated conclusions, and excessive heading levels.
- **Calibrated certainty**: Preserve key data, constraints, evidence, and uncertainty instead of sacrificing information for brevity. Without hard code checks or mathematical proof, avoid absolutes (e.g., "100%", "never", "completely", "zero side effects"). Inspect the full dataset or source code before judging; do not extrapolate from partial samples to the whole. State the verification scope honestly in short, natural sentences (distinguishing verified in the target environment, unit-tested or statically checked only, and inferred from source code or docs only), without adding mechanical labels to headings.
- **Clean refactoring**: Do not preserve backward compatibility unless explicitly asked; prefer clean refactoring over incremental patching.

# Descriptive names

- Name by purpose or responsibility, without arbitrary numbered labels or invented version suffixes; preserve actual external names and IDs.

# Delegation

- In the top-level `mac` `agy` session (default Carbon, high latency), focus on planning, decisions, evidence review, and user replies. Route execution by round count and side effects:
  - **Single-turn read-only actions (handle directly in the main session)**: actions that finish in one tool round without modifying state — reading 1–2 known local files (`read_file`), running a single read-only local check (`git status`, `git diff`, or `git log`), or running synchronous `rexian --read` (`path:start-end`) / `rexian --exec` for fast zero-LLM remote file slices, status checks, and diff verification (instead of `ssh <host>` chains, screen-polling, or dumping full source files into context).
  - **Multi-turn or state-changing work (delegate via async interactive `rexian`)**: anything requiring two or more tool rounds, unknown-file search or codebase investigation, any file, config, Git, or Feishu modification, build/test/debug loops, or long or lid-close-resilient jobs. Dispatch locally with `--host mac` and remotely with `--host ali` or `--host stepmind`, using your own client's `rexian` skill directory rather than another client's.
- Do not call `invoke_subagent` or `define_subagent` in a Carbon `agy` session: native subagent tiers resolve to Flash Lite or Hydrogen and cannot run `gemini-4-neon`, and the `PreToolUse` hook blocks them.
- Inside a `rexian` worker (`REXIAN_CHILD=1`), in a non-Carbon session, or in clients without native subagents (such as `pi`), execute tool calls directly instead of delegating routine actions. For `mac`-local or remote parallel or isolated subtasks from `pi`, use interactive `rexian`.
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
