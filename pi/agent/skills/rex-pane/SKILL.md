---
name: rex-pane
description: >-
  Delegate remote work (ali, stepmind) or isolated heavy local work to an
  interactive Pi terminal tab in Rex (OSC 7501), or run fast zero-LLM file
  slices (--read) and read-only checks (--exec) in a detached Rex block.
---

# rex-pane

Use [scripts/rex-pane](./scripts/rex-pane) and [scripts/rex-pane.lua](./scripts/rex-pane.lua) from `mac` in two complementary modes:

1. **Interactive Pi delegation** (default): opens an unfocused Rex tab running interactive `pi` (`PI_PROGRAM_STATUS=1`), waits on native `OSC 7501` status events (`working -> done | blocked | error`), and extracts the settled Markdown reply from the session JSONL.
2. **Deterministic zero-LLM inspection** (`--read` / `--exec`): runs inside a detached Rex terminal block (`session.new_block`) with base64 framing and automatic block cleanup—sub-second, 0 LLM tokens, no tab flicker, and byte-accurate.

## Choose the right mode

| Need | Mode | Why |
|---|---|---|
| Codebase survey, root-cause analysis, code edits, test/verification runs | Interactive `rex-pane` (`<<'EOF'`) | Keeps reading, reasoning, editing, and testing inside one remote `--session-id` |
| Targeted file slice (`path:start-end`) or post-delegation `git status` / `git diff` verification | `rex-pane --read` / `rex-pane --exec` | Zero LLM latency/tokens, exact bytes, replaces `rex run + sleep + capture` and full-file verbatim dumps |

## Interactive Pi delegation

Always launch asynchronously so the main session stays responsive and independent panes run in parallel:

- **From Antigravity (`agy`)**: call `run_command` with `WaitMsBeforeAsync: 500`.
- **From Pi**: call `bg_run` (not blocking `bash`).

Pass the prompt over stdin with a single-quoted heredoc (`<<'EOF'`):

```bash
~/.pi/agent/skills/rex-pane/scripts/rex-pane \
  --host ali \
  --cwd /mnt/cpfs/xuyucheng-fileset/projects/steptron \
  --name rl-refactor <<'EOF'
Inspect `playground/...` and implement ... in an isolated `agent/<name>` worktree.
Return the root-cause findings (`file:line`), commit SHA, `git show --stat`, and verification output.
EOF
```

## Deterministic zero-LLM inspection (`--read` / `--exec`)

Run synchronously (`WaitMsBeforeAsync: 5000`–`10000`) for fast bounded checks or exact slices:

```bash
# Read specific line slices (repeatable; defaults to 200-line cap when no range is given)
~/.pi/agent/skills/rex-pane/scripts/rex-pane \
  --host ali \
  --cwd /mnt/cpfs/xuyucheng-fileset/projects/routine \
  --read routine/mcp_server.py:1-80 \
  --read routine/paths.py:1-30

# Verify exact git state / diff without launching Pi
~/.pi/agent/skills/rex-pane/scripts/rex-pane \
  --host ali \
  --cwd /mnt/cpfs/xuyucheng-fileset/projects/routine \
  --exec 'git status -sb && git log -n 2 --oneline && git diff main -- docs/ README.md tests/'
```

## Options

- `--host <ali|stepmind|mac>`: target Rex host (defaults to `ali`).
- `--cwd <abs-path>`: working directory on the target host (defaults to host workspace root).
- `--name <label>`: tab/block label in Rex.
- `--session-id <uuid>`: resume an earlier Pi pane's conversation with full context.
- `--model <provider/id>` / `--thinking <low|medium|high|xhigh>`: optional Pi model or reasoning override.
- `--read <path[:start-end]>`: read file slice(s) in a detached Rex block (repeatable; `--max-lines 200`, `--raw` for raw bytes).
- `--exec <shell-cmd>`: run a fast deterministic read-only check in a detached Rex block (`--timeout 60`, `--max-bytes 262144`).
- `--keep-open`: leave the Rex tab open after `done` (tabs already stay open automatically on `blocked`, `error`, `exited`, or `timeout`).
- `--close-window <window_id>`: close a previously kept-open window on `--host`.

## Delegation rules

- Never ask an interactive `rex-pane` to print entire source files verbatim back to `mac`; let the remote Pi read and edit within its `--session-id`, and use `--read path:start-end` or `--exec 'git show <sha>'` when `mac` needs exact lines.
- Give a self-contained prompt with exact paths, scope (read-only vs authorized worktree edits), and verification commands.
- When delegating code edits, include all `Change boundaries` rules from `AGENTS.md` verbatim.
- Concurrent panes in the same repository must have non-overlapping file assignments.
- If a pane returns `state=blocked`, report the prompt message and `window_id` to the user rather than retrying blindly.
