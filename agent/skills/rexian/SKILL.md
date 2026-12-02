---
name: rexian
description: >-
  Dispatch interactive agent sessions (agy, pi) across Rex hosts with lid-close
  reconnect recovery, or run fast zero-LLM file slices (--read) and shell
  commands (--exec) in a detached Rex block.
---

# rexian

Use [scripts/rexian](./scripts/rexian) and [scripts/rexian.lua](./scripts/rexian.lua) from `mac` in two modes:

1. **Interactive agent delegation** (default): runs interactive `agy` or `pi` inside a detached Rex block (`session.new_block`) on `--host` (`ali`, `stepmind`, or `mac`) so no sidebar tab is added during normal runs, survives `mac` sleep/SSH drops via automatic reconnect polling, verifies session + child-task settlement from the harness transcript, closes the detached block on completion (or auto-promotes it into an unfocused Rex tab on `--keep-open` or auth prompts), and returns the clean Markdown reply.
2. **Deterministic zero-LLM inspection** (`--read` / `--exec`): runs inside a detached Rex terminal block (`session.new_block`) with base64 framing and automatic block cleanup—sub-second startup, 0 LLM tokens, no tab flicker, and byte-accurate output.

> Always invoke `<skill-dir>/scripts/rexian` from the directory containing this `SKILL.md` (`~/.gemini/config/skills/rexian/scripts/rexian` in Antigravity `agy`; `~/.pi/agent/skills/rexian/scripts/rexian` in Pi). Do not invoke another client's skill path.

## Choose the right mode

| Need | Mode | Why |
| :--- | :--- | :--- |
| Multi-turn or state-changing work on `mac`, `ali`, or `stepmind` (codebase investigation, file edits, worktree Git ops, build/test/debug loops, authorized `worklog` updates, or long/lid-close-resilient jobs) | Interactive `rexian` (`<<'EOF'`, launched in background) | Runs autonomously inside the target Rex server (defaults to `gemini-4-neon` on `agy`), survives `mac` sleep/disconnects, and returns only the settled summary |
| Single-turn deterministic inspection on remote hosts (`path:start-end` slices, `git status`, `git diff`, process/log checks) | `rexian --read` / `rexian --exec` | Zero LLM cold-start/tokens, sub-second, exact bytes |

## Interactive delegation

Launch asynchronously so the main session stays responsive, parallel workers run concurrently, and `mac` wakes automatically when the job finishes:

- **From Antigravity (`agy`)**: call `run_command` with `WaitMsBeforeAsync: 500`.
- **From Pi**: call `bg_run`.

Pass a descriptive `--name` for new sessions (resumed `--session-id` calls inherit the existing name if `--name` is omitted) and pass the self-contained prompt over stdin:

```bash
# New local multi-turn session on mac (inherits caller harness by default: agy -> agy, pi -> pi; uniform defaults on all hosts: agy -> gemini-4-neon/high, pi -> gw/gpt-6.1-sol/high)
<skill-dir>/scripts/rexian \
  --host mac \
  --cwd /Users/moskenstraumen/Documents/Work/step \
  --name local-refactor <<'EOF'
Investigate `projects/...` and implement ... in an isolated `agent/<name>` worktree.
Return the root-cause findings (`file:line`), commit SHA, `git show --stat`, and verification output.
EOF

# New remote session on ali or stepmind
<skill-dir>/scripts/rexian \
  --host ali \
  --cwd /mnt/cpfs/xuyucheng-fileset/projects/steptron \
  --name rl-refactor <<'EOF'
Inspect `playground/...` and implement ... in an isolated `agent/<name>` worktree.
Return the root-cause findings (`file:line`), commit SHA, `git show --stat`, and verification output.
EOF

# Resume an existing session (e.g. follow-up instruction or answering an open question)
<skill-dir>/scripts/rexian \
  --host ali \
  --cwd /mnt/cpfs/xuyucheng-fileset/projects/steptron \
  --session-id <session_id> <<'EOF'
Keep W1/W4 unchanged and rerun verification.
EOF
```

## Deterministic zero-LLM inspection (`--read` / `--exec`)

Run short reads and checks synchronously (`WaitMsBeforeAsync: 5000`–`10000` in `agy`):

```bash
# Read specific line slices (repeatable; defaults to 200-line cap when no range is given)
<skill-dir>/scripts/rexian \
  --host ali \
  --cwd /mnt/cpfs/xuyucheng-fileset/projects/routine \
  --read routine/mcp_server.py:1-80 \
  --read routine/paths.py:1-30

# Run deterministic shell commands or post-delegation git diff verification
<skill-dir>/scripts/rexian \
  --host ali \
  --cwd /mnt/cpfs/xuyucheng-fileset/projects/routine \
  --exec 'git status -sb && git log -n 2 --oneline && git diff main -- docs/ README.md tests/'
```

## Options

- `--host <ali|stepmind|mac>`: target Rex host (defaults to `ali`).
- `--cwd <abs-path>`: working directory on the target host (defaults to host workspace root).
- `--name <label>`: Rex block/tab label (required for new interactive sessions; optional label for `--read`/`--exec`).
- `--harness <auto|agy|pi>`: target interactive CLI harness (`auto` matches the calling client; pass `agy` or `pi` explicitly for cross-harness dispatch).
- `--session-id <id>`: resume an existing `agy` conversation ID or `pi` session ID on `--host`.
- `--model <id>`: optional model override passed through to the target harness (`--model`). Defaults uniformly across all hosts (`mac`, `ali`, `stepmind`) to `gemini-4-neon` for `agy` and `gw/gpt-6.1-sol` for `pi` (combined with `high` when `--effort` is also omitted).
- `--effort <level>`: optional reasoning effort override (`--effort` for `agy`, `--thinking` for `pi`). When `--model` is omitted, applies to the harness's default model across all hosts (default: `high`).
- `--keep-open`: promote the detached block into an unfocused Rex tab and keep it open after completion.
- `--show-block <block_id>`: promote a running or kept detached `rexian` block on `--host` into an unfocused Rex tab and print its `window_id`.
- `--close-block <block_id>`: close a detached or placed `rexian` block on `--host`.
- `--close-window <window_id>`: close a kept-open Rex window on `--host`.
- `--attach-window <window_id>` / `--attach-block <block_id>` / `--job-id <uuid>`: re-attach and collect an already-running `rexian` block/window after a client restart.
- `--read <path[:start-end]>`: read file slice(s) in a detached Rex block (repeatable; `--max-lines 200`, `--raw` for raw bytes).
- `--exec <shell-cmd>`: run a deterministic shell command in a detached Rex block (`--timeout 60`, `--max-bytes 262144`).
- `--rex-session <id-or-label>`: attach to a specific Rex session on `--host`.
- `--timeout <seconds>`: wall-clock timeout (`14400` default for interactive sessions, `0` for unlimited, `60` default for `--read`/`--exec`).
- `--json`: print the structured JSON result envelope.

## Rules

- Never nest `rexian` inside a `rexian` worker (`REXIAN_CHILD=1` is rejected automatically).
- Handle single-turn read-only inspection directly (`read_file` or a single local read-only command on `mac`; `--read` `path:start-end` and `--exec` on remote hosts); use interactive `rexian` for multi-turn or state-changing work across `mac`, `ali`, and `stepmind`.
- Access known CPFS paths on `ali` one directory level at a time, and pass an explicit `--timeout` when `--exec` runs builds or checks exceeding 60 seconds.
