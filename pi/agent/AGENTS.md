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

- From the `mac` main session only, handle lightweight local tasks directly; route remote reasoning/edits (`ali`, `stepmind`) or heavy local work to interactive `rex-pane` sessions (`~/.pi/agent/skills/rex-pane/SKILL.md`), and use `rex-pane --read` / `--exec` for fast zero-LLM file slices and read-only checks instead of `ssh <host>` chains or screen-polling.
- Launch interactive `rex-pane` tasks asynchronously in the background so independent panes run in parallel; never nest `rex-pane` on a remote host or inside a delegated pane (`REX_PANE_CHILD=1`).
- Keep code reading, editing, and testing inside the target-host `--session-id` rather than asking a pane to print full source files verbatim; give self-contained prompts (read-only vs edit scope, context, verification), and give concurrent editors non-overlapping files plus all Change boundaries rules verbatim.
- Verify actual diffs and verification output (via `rex-pane --exec` / `--read` when needed) before claiming completion, not just delegated summaries.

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

- Follow `~/.pi/agent/WORKLOG.md` to record investigations and experiments in Feishu (`https://wvixbzgc0u7.feishu.cn/wiki/JUDDwn3a1iwiXSkp9LMcL9Ysned`: `Algo`, `Data`, `Eval`, `Infra`) using each category's `实验记录模版` with `--as bot`, and maintain the document link in `~/.pi/agent/WORKLOG.md`.
- Inside a delegated `rex-pane` session (`REX_PANE_CHILD=1`), Feishu documents and `~/.pi/agent/WORKLOG.md` are read-only; return findings to the main agent to write.
- Never write experiment reports or report drafts to disk on any local or remote host.
