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

- In the top-level `mac` `agy` session (default Carbon, high latency), act as a decision-only orchestrator: plan, decide, review evidence, and answer the user directly. Delegate every action that requires tool calls (file reads, searches, edits, local shell or Git commands, `rexian --read`/`--exec` checks, and verification) to native subagents (`invoke_subagent`); call only delegation and user-coordination tools directly in the main session (`invoke_subagent`, `send_message`, `manage_subagents`, `ask_question`, or async interactive `rexian` dispatch for remote multi-step or lid-close-resilient jobs).
- Inside a subagent, inside a `rexian` worker (`REXIAN_CHILD=1`), or in clients without native subagents (such as `pi`), execute tool calls directly instead of recursively delegating routine actions.
- When calling `invoke_subagent` from a top-level `agy` session, always set `Model` explicitly to a fast non-`inherit` tier (never leave `Model` unset or use `inherit` for tool-calling actions, because `inherit` spawns another slow Carbon):
  - `flash_lite`: trivial single-step file reads, quick status checks, and simple `rexian --read`/`--exec` fetches.
  - `flash`: read-only codebase/log/doc sweeps, bulk metric extraction, image/screenshot inspection, multi-step `rexian --read`/`--exec` checks, diff verification, and small localized edits.
  - `pro`: well-scoped implementation, multi-file edits or refactoring, isolated worktree Git operations, build/test verification loops, complex code investigation, and authorized `worklog` lint/write/verify execution.
  - Use `research` only for local read-only file/codebase exploration (it runs sandboxed without shell or network access); use `self` whenever the subagent needs edits, shell commands, MCP tools, or `rexian`.
- Dispatch remote (`ali`, `stepmind`) multi-step analysis, worktree edits, build/test verification loops, and long or lid-close-resilient jobs asynchronously in the background via interactive `rexian` (using your own client's `rexian` skill directory, not another client's). Remote sessions default to `gemini-4-neon` with `--effort high` for `agy` and `gw/gpt-6.1-sol` with `--effort high` for `pi` (override with explicit `--model` / `--effort`; `--host mac` inherits local host defaults). Never nest `rexian` on a remote host or inside a `rexian` worker (`REXIAN_CHILD=1`).
- Access remote hosts synchronously via `rexian --read` (`path:start-end`) and `rexian --exec` for fast zero-LLM file slices, status checks, and diff verification instead of `ssh <host>` chains, screen-polling, or dumping full source files into context; from a top-level `mac` `agy` session, run these `rexian --read`/`--exec` actions through a `flash_lite`/`flash` `self` subagent.
- For `mac`-local parallel or isolated subtasks in clients without native subagents (such as `pi`), use `--host mac` `rexian`.
- Give every delegated worker (subagent or `rexian` session) a self-contained prompt that states it is a delegated worker executing tools directly, plus full context, exact paths, read-only vs edit scope, and verification commands. For any worker authorized to edit or run Git operations, assign non-overlapping files across concurrent workers, include all Git workflow and Change boundaries rules verbatim, and have actual diffs and verification output inspected before claiming completion, not just worker summaries.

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
- Inside a `rexian` worker (`REXIAN_CHILD=1`) or any subagent not explicitly authorized to publish a worklog update, Feishu documents and the worklog index are read-only; return findings to the main agent to decide, and run the actual `worklog` fetch/plot/lint/write/verify sequence through a single explicitly authorized `mac` `pro` (`self`) subagent (never concurrent writers).
- Never write experiment reports or report drafts to disk on any local or remote host.
