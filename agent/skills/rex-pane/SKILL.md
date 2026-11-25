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

> Always invoke `<skill-dir>/scripts/rex-pane` from the directory containing this `SKILL.md` (`~/.gemini/config/skills/rex-pane/scripts/rex-pane` in Antigravity `agy`; `~/.pi/agent/skills/rex-pane/scripts/rex-pane` in Pi). Do not invoke another client's skill path.

## Choose the right mode

| Need | Mode | Why |
|---|---|---|
| Codebase survey, root-cause analysis, code edits, test/verification runs | Interactive `rex-pane` (`<<'EOF'`) | Keeps reading, reasoning, editing, and testing inside one remote `--session-id` |
| Targeted file slice (`path:start-end`) or post-delegation `git status` / `git diff` verification | `rex-pane --read` / `rex-pane --exec` | Zero LLM latency/tokens, exact bytes, replaces `rex run + sleep + capture` and full-file verbatim dumps |

## Interactive Pi delegation

Always launch asynchronously so the main session stays responsive and independent panes run in parallel:

- **From Antigravity (`agy`)**: call `run_command` with `WaitMsBeforeAsync: 500`.
- **From Pi**: call `bg_run` (not blocking `bash`).

Pass a descriptive `--name` for every new interactive pane (resumed `--session-id` calls inherit the session's existing name automatically) and pass the prompt over stdin with a single-quoted heredoc (`<<'EOF'`):

```bash
<skill-dir>/scripts/rex-pane \
  --host ali \
  --cwd /mnt/cpfs/xuyucheng-fileset/projects/steptron \
  --name rl-refactor <<'EOF'
Inspect `playground/...` and implement ... in an isolated `agent/<name>` worktree.
Return the root-cause findings (`file:line`), commit SHA, `git show --stat`, and verification output.
EOF
```

## Answering `ask_user_question` in place (`state=blocked`)

When a remote Pi pane triggers `ask_user_question`, `rex-pane` keeps the original Rex tab open and returns `state=blocked` with numbered options (`1.`, `2.`, ...), `session_id`, and `window_id`. Ask the user, then send their answer back to that **same** live pane asynchronously (`WaitMsBeforeAsync: 500`)—`rex-pane` injects the answer, verifies the `toolResult` in JSONL, and keeps waiting on the same tab until `done` (then auto-closes it):

```bash
# Single-select by 1-based option number (optional --answer-note)
<skill-dir>/scripts/rex-pane \
  --host ali \
  --session-id <uuid> \
  --window-id <window_id> \
  --answer 1

# Custom free-form text (or multi-select like --answer "1,3", or repeatable --answer for multi-question)
<skill-dir>/scripts/rex-pane \
  --host ali \
  --session-id <uuid> \
  --window-id <window_id> \
  --answer "保留 W1/W4，不要改 steptron/"

# Cancel the questionnaire (sends Esc and waits for Pi to settle)
<skill-dir>/scripts/rex-pane \
  --host ali \
  --session-id <uuid> \
  --window-id <window_id> \
  --cancel
```

## Deterministic zero-LLM inspection (`--read` / `--exec`)

Run synchronously (`WaitMsBeforeAsync: 5000`–`10000`) for fast bounded checks or exact slices:

```bash
# Read specific line slices (repeatable; defaults to 200-line cap when no range is given)
<skill-dir>/scripts/rex-pane \
  --host ali \
  --cwd /mnt/cpfs/xuyucheng-fileset/projects/routine \
  --read routine/mcp_server.py:1-80 \
  --read routine/paths.py:1-30

# Verify exact git state / diff without launching Pi
<skill-dir>/scripts/rex-pane \
  --host ali \
  --cwd /mnt/cpfs/xuyucheng-fileset/projects/routine \
  --exec 'git status -sb && git log -n 2 --oneline && git diff main -- docs/ README.md tests/'
```

## Options

- `--host <ali|stepmind|mac>`: target Rex host (defaults to `ali`).
- `--cwd <abs-path>`: working directory on the target host (defaults to host workspace root).
- `--name <label>`: tab/block label in Rex. **Required** when starting a new interactive Pi pane; optional when resuming `--session-id` (automatically reuses the session's existing name unless overridden).
- `--session-id <uuid>`: resume an earlier Pi pane's conversation with full context, or identify the session for `--answer` / `--cancel`.
- `--window-id <window_id>` / `--block-id <block_id>`: target an existing kept-open Rex pane for `--answer` / `--cancel` (auto-discovered by label if omitted and unique).
- `--answer <choice-or-text>` / `--answer-note <text>` / `--answer-json <json>` / `--cancel`: reply to (or cancel) an open `ask_user_question` dialog in place and keep waiting on the same tab until completion.
- `--model <provider/id>` / `--thinking <low|medium|high|xhigh>`: optional Pi model or reasoning override.
- `--read <path[:start-end]>`: read file slice(s) in a detached Rex block (repeatable; `--max-lines 200`, `--raw` for raw bytes).
- `--exec <shell-cmd>`: run a fast deterministic read-only check in a detached Rex block (`--timeout 60`, `--max-bytes 262144`).
- `--keep-open`: leave the Rex tab open after `done` (tabs stay open automatically on `blocked`, `error`, `exited`, or `timeout`).
- `--close-window <window_id>`: close a previously kept-open window on `--host` (either standalone or before a follow-up command).

## Delegation rules

- Never ask an interactive `rex-pane` to print entire source files verbatim back to `mac`; let the remote Pi read and edit within its `--session-id`, and use `--read path:start-end` or `--exec 'git show <sha>'` when `mac` needs exact lines.
- Give a self-contained prompt with exact paths, scope (read-only vs authorized worktree edits), and verification commands.
- When delegating code edits, include all `Change boundaries` rules from `AGENTS.md` verbatim.
- Concurrent panes in the same repository must have non-overlapping file assignments.
- When a pane returns `state=blocked` from `ask_user_question`, report the extracted questions/options to the user and reply in place with `--answer` / `--cancel` on that `window_id` + `session_id` rather than opening a duplicate tab. For terminal-only `blocked` prompts (e.g. `auth` / `permission`), report the prompt message and `window_id` to the user.
