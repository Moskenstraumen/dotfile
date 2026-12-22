---
name: rexian
description: Read files, run deterministic shell checks, and delegate visible pi or agy workers across Rex hosts.
---
# Rexian

Use `scripts/rexian`: `~/.gemini/config/skills/rexian/scripts/rexian` for agy or `~/.pi/agent/skills/rexian/scripts/rexian` for pi. Requires Python 3 and Rex; target hosts need Python 3, zsh, and the selected authenticated harness.

## Host and mode
- Direct in main `agy`: local read-only checks, worklog and memory updates, post-review merges and cleanup, and trivial few-line edits needing no worktree or verification loop.
- Sync `--read` and `--exec`: cross-host exact file slices and deterministic checks; use `WaitMsBeforeAsync: 5000` to `10000` in agy.
- Async interactive worker: code edits, worktree Git operations, build, test, debug, multi-turn investigations, parallel and cross-host multi-step work, including local work. Use `run_command` with `WaitMsBeforeAsync: 500` in agy or `bg_run` in standalone pi; await completion notifications, not polling. `--detach --on-settle` instead returns launch IDs immediately and monitors settlement independently.
- `--host` accepts `stepmind`, `ali`, `mac`, or `local`; defaults to `REXIAN_SELF_HOST`, otherwise Darwin → mac, CPFS workspace → ali, `/data/projects` → stepmind, otherwise local. Self-host and local calls use local Rex; others use `rex -S HOST`.
- `--cwd` is on the target host, defaulting to `/mnt/cpfs/xuyucheng-fileset` on ali, `/data/projects` on stepmind, and the caller's cwd elsewhere; it does not select a Rex session.
- `--rex-session ID_OR_LABEL` selects a session. Without it, local calls prefer the caller's current listed session, otherwise the sole session, or create `work` if none. Ambiguous window operations fail before acting and list sessions: pass `--rex-session`. Non-window `--read`, `--exec`, and `--answer --no-wait` retain first-session fallback; remote reported current sessions are ignored.
- `--create-session --rex-session LABEL` creates the label on the target host if missing, for standalone launches or worker dispatch. Existing sessions are reused; without `--create-session`, missing selectors fail. The option requires `--rex-session` and rejects selectors starting with `session:`.

## Reads and shell checks
```sh
scripts/rexian --host ali --read path/to/file.py:10-60
scripts/rexian --host stepmind --cwd /data/projects --exec 'git status --short'
```
- Repeat `--read PATH[:START-END]`; `PATH:START` reads from that line. `--max-lines` defaults to 200 without an end; `--max-bytes` defaults to 262144 per file or output stream. Directories and binary files are rejected.
- `--exec SHELL_CMD` uses a zsh login shell and returns its exit status. `--timeout` defaults to 60 seconds here; zero is unlimited.
- `--raw` emits exact bytes without headers; raw reads without a range disable the line cap, not the byte cap. `--json` includes base64 content or stdout and stderr, exit status, and truncation metadata.

## Interactive workers
```sh
scripts/rexian --host local --cwd /data/projects/steptron --name fix-rollout-mask --prompt 'Create an isolated worktree; edit only <paths>, verify outside the repo with <command>, and commit locally. Return evidence and full verification output.'
scripts/rexian --host ali --cwd /mnt/cpfs/xuyucheng-fileset --name inspect-training --harness agy < /tmp/prompt.txt
scripts/rexian --host mac --session-id UUID --prompt 'Address review feedback and rerun verification.'
scripts/rexian --host stepmind --rex-session SESSION_ID --attach-window WINDOW_ID --attach-block BLOCK_ID --job-id UUID --harness pi
scripts/rexian --host stepmind --rex-session SESSION_ID --close-window WINDOW_ID
```
- New workers require `--name`; resumed sessions keep their name unless overridden. Prompts come from `--prompt` or stdin. Give full context, exact paths, read-only versus edit scope, non-overlapping file ownership, and verification commands; inspect actual diffs and output, not just summaries.
- Defaults on every host: `--harness pi`, `modelproxy/gpt-6.1-sol-coding`, `high` thinking, `PI_PROGRAM_STATUS=1`; explicit `--harness agy` uses `gemini-4-neon`, `high` effort, and status reporting. Override with `--model` and `--effort`. Workers are visible normal Rex windows with `focus = false`; Rexian neither switches nor launches clients.
- `--session-id` resumes a harness conversation. Worker `--timeout` defaults to 14400 seconds; zero is unlimited. Settlement requires a final response and completed background work. Done and failed windows close unless `--keep-open`; blocked and authentication windows remain open.
- Start and result output include Rex session, window, block, and job IDs. Timeout or disconnect never stops or relaunches the worker; reattach with those IDs. `--attach-block` discovers its window if omitted; `--job-id` recovers transcript or state, and pass `--session-id` for resumed conversations. `--json` includes reply, state, IDs, usage, and `window_open`.

## Standalone interactive sessions
```sh
scripts/rexian --host local --rex-session studio --create-session --cwd /data/projects/dotfile --standalone --name research --harness pi
scripts/rexian --host mac --standalone --harness agy --session-id UUID --prompt 'Continue the investigation.'
```
- `--standalone` opens an independent top-level pi or agy window and returns immediately. Default harness, model, and effort match workers; worker identity and inherited callback defaults are cleared. No `REXIAN_CHILD=1`, Pi ask-user bridge, monitor, or auto-close is installed; the window stays open without focus changes.
- New sessions require `--name`; `--session-id` resumes a conversation with its existing name or a cwd-based fallback. Explicit `--prompt` must contain non-whitespace text; otherwise stdin is read only when non-interactive, and empty input opens a blank harness.
- Standalone excludes `--read`, `--exec`, `--close-window`, `--attach-block`, `--attach-window`, `--answer`, `--tool-call-id`, `--no-wait`, `--detach`, `--on-settle`, `--callback-context`, and internal monitor flags. Workers still cannot invoke Rexian, including standalone. Text and `--json` return launch IDs, not settlement results; JSON reports `state: "standalone"`, `kept_open: true`, and `window_open: true`.

## Detached settlement and callbacks
```sh
scripts/rexian --host local --rex-session pa-studio --cwd /tmp --name check --detach --callback-context 'feishu:test-ctx' --on-settle 'python3 -c "import os; print(os.environ[\"REXIAN_RESULT_FILE\"])"' --prompt 'Reply with exactly: OK'
REXIAN_ON_SETTLE='my-notifier "$REXIAN_RESULT_FILE"' scripts/rexian --host local --name check --detach --prompt 'Reply with exactly: OK'
```
- `--detach` returns exit 0 immediately after launch, attachment, or accepted `--answer` delivery; a separate monitor follows the same worker. Output includes `result_file` and `detach_log`; `--json` returns `ok: true`, `state: "detached"`, host, name, Rex session, window, block, and job IDs. It cannot combine with `--read`, `--exec`, `--close-window`, or `--no-wait`; detached reattachment requires `--job-id`.
- `--on-settle SHELL_CMD` defaults to `REXIAN_ON_SETTLE` only when `--detach` is set. On settlement (including done, failed, blocked, auth_required, timeout, or answer_rejected), atomically write full result JSON, then run the command with `/bin/zsh -lc`, or `/bin/sh -c` if zsh is missing; wait at most 60 seconds. Callback failures log to stderr without changing the settlement exit status. Explicit callbacks also work without `--detach`.
- Results live strictly at `/tmp/rexian-<uid>/results/result-<job_id>.json`, never caller-chosen paths, repositories, or `$HOME`; logs use `/tmp/rexian-<uid>/logs/detach-<job_id>.log`. Files are 0600 in 0700 directories; result writes and detached starts prune result and log files older than 24 hours. Detached monitors write results even without callbacks.
- `--callback-context TEXT` is opaque, default empty; non-empty values appear as `callback_context` in result JSON. Callback env: `REXIAN_STATE`, `REXIAN_NAME`, `REXIAN_HOST`, `REXIAN_JOB_ID`, `REXIAN_WINDOW_ID`, `REXIAN_BLOCK_ID`, `REXIAN_SESSION_ID`, `REXIAN_REX_SESSION`, `REXIAN_RESULT_FILE`, `REXIAN_EXIT_CODE`, `REXIAN_CALLBACK_CONTEXT`. Inherited `REXIAN_*` values, including `REXIAN_ON_SETTLE`, are cleared before adding these values, preventing accidental callback loops. Detached callback stderr goes to `detach_log`.

## Blocked dialogs and Pi answers
Rexian returns `state=blocked` for Pi questionnaires and other blocking dialogs, always keeping the window open. Results include `blocked_kind`, `blocked_message`, `bridge_available`, and `pending_questions` with tool-call IDs, zero-based question and option indices, labels, descriptions, and previews; authentication returns `auth_required`.
```sh
scripts/rexian --host stepmind --rex-session SESSION_ID --job-id UUID --attach-block BLOCK_ID --answer '{"answers":[{"questionIndex":0,"optionIndexes":[0]}]}'
```
Use `--answer` only with pi, a job ID, and an available bridge; it cannot combine with dispatch, reads, execution, or close-window. Use `--answer -` for stdin, `text` and optional `notes` for custom answers, `globalNote` for overall context, or `{"cancel":true}` to decline.
Cover every question with valid indices or non-blank custom text. `--tool-call-id` or JSON `toolCallId` selects the target and is required when several questionnaires are open; rejected answers return `answer_rejected` and leave the dialog open.
Accepted answers keep waiting for completion or another dialog, requiring `--attach-block`; `--no-wait` instead returns `answered` after delivery without requiring a block. Direct window answers remain valid: first answer wins. For generic dialogs or unavailable bridges, answer in the existing window and reattach.

## Worker boundaries
`REXIAN_CHILD=1` workers execute directly within scope, never invoke Rexian recursively, and return verifiable `file:line` evidence, commit SHA, diffs, and verification output.
Feishu docs and shared memory are read-only for workers: return findings and candidate facts to the main session. Only authorized main agy on stepmind maintains worklogs under the `worklog` skill; never write experiment reports or drafts to disk.
