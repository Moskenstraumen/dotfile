---
name: rexian
description: >-
  Dispatch interactive agent sessions (agy, pi) across Rex hosts with lid-close
  reconnect recovery, or run fast zero-LLM file slices (--read) and shell
  commands (--exec) in a detached Rex block.
---

# rexian

Use [scripts/rexian](./scripts/rexian) and [scripts/rexian.lua](./scripts/rexian.lua) from `mac` in two modes:

1. **Interactive agent delegation** (default): opens an unfocused Rex tab on `--host` (`ali`, `stepmind`, or `mac`) running interactive `agy` or `pi`, survives `mac` sleep/SSH drops via automatic reconnect polling, verifies session + child-task settlement from the harness transcript, closes the tab, and returns the clean Markdown reply.
2. **Deterministic zero-LLM inspection** (`--read` / `--exec`): runs inside a detached Rex terminal block (`session.new_block`) with base64 framing and automatic block cleanup—sub-second startup, 0 LLM tokens, no tab flicker, and byte-accurate output.

> Always invoke `<skill-dir>/scripts/rexian` from the directory containing this `SKILL.md` (`~/.gemini/config/skills/rexian/scripts/rexian` in Antigravity `agy`; `~/.pi/agent/skills/rexian/scripts/rexian` in Pi). Do not invoke another client's skill path.

## Choose the right mode

| Need | Mode | Why |
| :--- | :--- | :--- |
| Remote multi-step analysis/edits, build/test loops, long job supervision, or tasks that must keep running while `mac` lid is closed | Interactive `rexian` (`<<'EOF'`, launched in background) | Runs autonomously inside the remote Rex server, survives `mac` sleep/disconnects, and returns only the settled summary |
| Targeted file slice (`path:start-end`) or fast deterministic check (`git status`, `git diff`, process/log check) | `rexian --read` / `rexian --exec` | Zero LLM cold-start/tokens, sub-second, exact bytes |

## Interactive delegation

Launch asynchronously so the main session stays responsive, parallel workers run concurrently, and `mac` wakes automatically when the job finishes:

- **From Antigravity (`agy`)**: call `run_command` with `WaitMsBeforeAsync: 500`.
- **From Pi**: call `bg_run`.

Pass a descriptive `--name` for new sessions (resumed `--session-id` calls inherit the existing name if `--name` is omitted) and pass the self-contained prompt over stdin:

```bash
# New remote session (inherits caller harness by default: agy -> agy, pi -> pi; remote defaults: agy -> gemini-4-neon/high, pi -> gw/gpt-6.1-sol/high)
<skill-dir>/scripts/rexian \
  --host ali \
  --cwd /mnt/cpfs/xuyucheng-fileset/projects/steptron \
  --name rl-refactor <<'EOF'
Inspect `playground/...` and implement ... in an isolated `agent/<name>` worktree.
Return the root-cause findings (`file:line`), commit SHA, `git show --stat`, and verification output.
EOF

# Resume an existing remote session (e.g. follow-up instruction or answering an open question)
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
- `--name <label>`: Rex tab label (required for new interactive sessions; optional label for `--read`/`--exec`).
- `--harness <auto|agy|pi>`: target interactive CLI harness (`auto` matches the calling client; pass `agy` or `pi` explicitly for cross-harness dispatch).
- `--session-id <id>`: resume an existing `agy` conversation ID or `pi` session ID on `--host`.
- `--model <id>`: optional model override passed through to the target harness (`--model`). For remote hosts (`--host` other than `mac`/`local`), defaults to `gemini-4-neon` for `agy` and `gw/gpt-6.1-sol` for `pi` (combined with `high` when `--effort` is also omitted); `--host mac` inherits local host defaults unless specified.
- `--effort <level>`: optional reasoning effort override (`--effort` for `agy`, `--thinking` for `pi`). For remote sessions with no explicit `--model`, applies to the harness's remote default model (default: `high`).
- `--keep-open`: leave the remote Rex tab open after completion.
- `--close-window <window_id>`: close a kept-open Rex window on `--host`.
- `--attach-window <window_id>` / `--attach-block <block_id>` / `--job-id <uuid>`: re-attach and collect an already-running `rexian` window after a client restart.
- `--read <path[:start-end]>`: read file slice(s) in a detached Rex block (repeatable; `--max-lines 200`, `--raw` for raw bytes).
- `--exec <shell-cmd>`: run a deterministic shell command in a detached Rex block (`--timeout 60`, `--max-bytes 262144`).
- `--rex-session <id-or-label>`: attach to a specific Rex session on `--host`.
- `--timeout <seconds>`: wall-clock timeout (`14400` default for interactive sessions, `0` for unlimited, `60` default for `--read`/`--exec`).
- `--json`: print the structured JSON result envelope.

## Rules

- Never nest `rexian` inside a `rexian` worker (`REXIAN_CHILD=1` is rejected automatically).
- Prefer `--read` (`path:start-end`) and `--exec` for fast slices and diff checks; use interactive `rexian` for multi-step remote reasoning, edits, verification loops, and lid-close-resilient jobs.
- Access known CPFS paths on `ali` one directory level at a time, and pass an explicit `--timeout` when `--exec` runs builds or checks exceeding 60 seconds.
