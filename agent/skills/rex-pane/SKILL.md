---
name: rex-pane
description: >-
  Read targeted file slices (--read) or run deterministic shell commands
  (--exec) on remote hosts (ali, stepmind) or locally in a detached Rex block.
---

# rex-pane

Use [scripts/rex-pane](./scripts/rex-pane) and [scripts/rex-pane.lua](./scripts/rex-pane.lua) from `mac` to read file slices (`--read`) or run deterministic shell commands (`--exec`) on `ali`, `stepmind`, or `mac` inside a detached Rex terminal block (`session.new_block`) with base64 framing and automatic block cleanup—sub-second startup, 0 LLM tokens, no tab flicker, and byte-accurate output.

> Always invoke `<skill-dir>/scripts/rex-pane` from the directory containing this `SKILL.md` (`~/.gemini/config/skills/rex-pane/scripts/rex-pane` in Antigravity `agy`; `~/.pi/agent/skills/rex-pane/scripts/rex-pane` in Pi). Do not invoke another client's skill path.

## Usage

Run short reads and checks synchronously (`WaitMsBeforeAsync: 5000`–`10000` in `agy`), or background longer commands (`WaitMsBeforeAsync: 500` with explicit `--timeout`):

```bash
# Read specific line slices (repeatable; defaults to 200-line cap when no range is given)
<skill-dir>/scripts/rex-pane \
  --host ali \
  --cwd /mnt/cpfs/xuyucheng-fileset/projects/routine \
  --read routine/mcp_server.py:1-80 \
  --read routine/paths.py:1-30

# Run deterministic shell commands, worktree edits, or verification on target host
<skill-dir>/scripts/rex-pane \
  --host ali \
  --cwd /mnt/cpfs/xuyucheng-fileset/projects/routine \
  --exec 'git status -sb && git log -n 2 --oneline && git diff main -- docs/ README.md tests/'
```

## Options

- `--host <ali|stepmind|mac>`: target Rex host (defaults to `ali`).
- `--cwd <abs-path>`: working directory on the target host (defaults to host workspace root).
- `--read <path[:start-end]>`: read file slice(s) in a detached Rex block (repeatable; `--max-lines 200`, `--raw` for raw bytes).
- `--exec <shell-cmd>`: run a deterministic shell command in a detached Rex block (`--timeout 60`, `--max-bytes 262144`).
- `--name <label>`: optional Rex block label (defaults to `rex-read` or `rex-exec`).
- `--rex-session <id-or-label>`: attach to a specific Rex session on `--host`.
- `--timeout <seconds>`: command timeout in seconds (defaults to `60`).
- `--max-lines <n>`: default line cap per `--read` file when no range is given (defaults to `200`).
- `--max-bytes <n>`: maximum captured output bytes for `--read` / `--exec` (defaults to `262144`).
- `--raw`: print raw file/stdout bytes without headers or line numbers.
- `--json`: print the decoded JSON result envelope.

## Rules

- Never launch interactive `pi` or nested agent sessions inside `rex-pane`; nested `rex-pane` calls inside `REX_PANE_CHILD=1` are rejected.
- Prefer targeted line slices (`--read path:start-end`) over full-file dumps, and access known CPFS paths on `ali` one directory level at a time.
- Pass an explicit `--timeout` when running builds, submodule initialization, or verification scripts that may exceed 60 seconds.
