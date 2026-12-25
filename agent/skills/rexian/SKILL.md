---
name: rexian
description: Read files, run shell checks, list/adopt live Rex windows, and delegate visible pi or agy workers across Rex hosts.
---
# Rexian

Use `scripts/rexian`: `~/.gemini/config/skills/rexian/scripts/rexian` for agy or `~/.pi/agent/skills/rexian/scripts/rexian` for pi. Requires Python 3 and Rex; target hosts need Python 3, zsh, and the selected authenticated harness.

## Subcommands and shared flags
Subcommands: `run`, `standalone`, `ls`, `adopt`, `adopted`, `unadopt`, `exec`, `read`, `answer`.
- Direct in main `agy`: local read-only checks, worklog and memory updates, post-review merges and cleanup, and trivial few-line edits needing no worktree or verification loop.
- Shared flags on every subcommand: `--host HOST` (any non-empty Rex host label; defaults to `REXIAN_SELF_HOST`, otherwise Darwin → `mac`, CPFS workspace → `ali`, `/data/projects` → `stepmind`, otherwise `local`; self-host/`local` use local Rex and others use `rex -S HOST`), `--session ID_OR_LABEL` (missing non-`session:` labels auto-create via `session.create`; explicit missing `session:` IDs fail fast), and `--json`.
- Async/callback flags on `run`, `adopt`, `exec`, `read`, `answer`: `--wait`, `--on-settle SHELL_CMD` (defaults to `REXIAN_ON_SETTLE` unless `--wait` is set; `--on-settle ''` disables inheritance), `--callback-context TEXT`, and `--timeout SEC` (defaults to `14400` for `run`/`adopt`/`answer`, `60` for `exec`/`read`; `0` is unlimited).
- `--cwd` (on `run`, `standalone`, `exec`, `read`) defaults to `/mnt/cpfs/xuyucheng-fileset` on `ali`, `/data/projects` on `stepmind`, and the caller's cwd elsewhere; it does not select a Rex session.
- To close a window, use native `rex [-S HOST] window close`.

## Reads and shell checks (`read`, `exec`)
```sh
scripts/rexian read --host ali path/to/file.py:10-60 path/to/other.py:1-40
scripts/rexian exec --host stepmind --cwd /data/projects 'git status --short'
```
- `read PATH[:START-END] ...`: `PATH:START` reads from that line; `--max-lines` defaults to `200`, `--max-bytes` to `262144`. Directories and binary files are rejected. Enforces `--timeout` on the target host via `SIGALRM`.
- `exec CMD`: runs in a zsh login shell and returns its exit status when synchronous.
- Both accept `--name`, `--raw` (exact bytes without headers; raw reads without a range disable line cap, not byte cap), `--max-bytes`, and `--json`.

## Managed workers (`run`)
```sh
scripts/rexian run --host local --session steptron --cwd /data/projects/steptron --name fix-rollout-mask --prompt 'Create an isolated worktree; edit only <paths>, verify outside the repo with <command>, and commit locally. Return evidence and full verification output.'
scripts/rexian run --host ali --cwd /mnt/cpfs/xuyucheng-fileset --name inspect-training --harness agy < /tmp/prompt.txt
scripts/rexian run --host mac --session-id UUID --prompt 'Address review feedback and rerun verification.'
```
- New workers require `--name`; resumed `--session-id` workers reuse their existing name unless overridden. Prompts come from `--prompt` or stdin.
- Defaults on every host: `--harness pi`, `modelproxy/gpt-6.1-sol-coding`, `high` thinking, `PI_PROGRAM_STATUS=1`; `--harness agy` uses `gemini-4-neon`, `high` effort, and status reporting. Override with `--model` and `--effort`. Workers run in normal visible windows (`focus = false`) with `REXIAN_CHILD=1`.
- Done and failed windows close unless `--keep-open`; blocked and authentication windows stay open. Timeout or disconnect never stops the worker; reattach with `adopt`.

## Standalone sessions (`standalone`)
```sh
scripts/rexian standalone --host local --session studio --cwd /data/projects/dotfile --name research --harness pi
scripts/rexian standalone --host mac --harness agy --session-id UUID --prompt 'Continue the investigation.'
```
- Opens an independent top-level `pi` or `agy` window and returns immediately (`state: "standalone"`, `kept_open: true`, `window_open: true`). Clears `REXIAN_*` and `ANTIGRAVITY_*`, installs no `REXIAN_CHILD=1`, bridge, monitor, or auto-close, and accepts no callback/`--wait`/`--timeout` flags.

## Live window discovery and adoption (`ls`, `adopt`, `adopted`, `unadopt`)
```sh
scripts/rexian ls --host stepmind --json
scripts/rexian adopt --host stepmind block:01a2...
scripts/rexian adopt --host stepmind pa-studio-agy --prompt 'Summarize current status.'
scripts/rexian adopt --host stepmind block:01a2... --job-id UUID
scripts/rexian adopted --json
scripts/rexian unadopt --host stepmind block:01a2...
```
- `ls`: queries native `session.list`, `session.view`, `session.list_blocks`, `process`, `program_status`, and `pwd`. By default lists live `agy`/`pi` agent blocks across all sessions (or `--session`); pass `--all` to include non-agent blocks.
- `adopt TARGET`: resolves a `block:...` ID or window/block label via native `target.resolve` / `session.list_blocks` and ALWAYS keeps the window open (`kept_open: true`).
  - Default async mode (when `--on-settle` / `REXIAN_ON_SETTLE` is non-empty and `--wait` / `--job-id` are unset): registers `(host, block_id)` in `${XDG_STATE_HOME:-$HOME/.local/state}/rexian/adopted.json` (idempotent; reuses a single live persistent watcher) and stays attached across turns via native `block_event` until `unadopt`, process exit, or window close. Adopting an already-settled pane records its current baseline and returns immediately without firing a redundant callback; adopting a currently-`working` pane marks the in-flight turn so its settlement notifies.
  - Proactive notification filter on persistent watchers: `adopt --prompt` turns, adopted in-flight turns, `blocked`, `failed`/`error`, `auth_needed`, and `exited` always invoke `on_settle`. Human-driven `done`/`idle` turns shorter than `--notify-min-sec` (`REXIAN_NOTIFY_MIN_SEC`, default `180`s) silently refresh the registry without callbacks; longer human turns check Rex native app attachment/focus plus a bounded read-only macOS probe on `--presence-host` (`REXIAN_PRESENCE_HOST`, default `mac`; empty disables) requiring unlocked console, `HIDIdleTime < --idle-threshold-sec` (`REXIAN_IDLE_THRESHOLD_SEC`, default `60`s), and frontmost `Rex` (fail-open on probe errors).
  - With `--prompt TEXT`: enforces the pre-send gate (rejecting `exited`, `working`, `blocked`, auth prompts, pending prompts, or unset-state blocking prompts with zero input sent), submits atomically in one `com.superlogical.terminal.input` call (`paste` + `enter`), and monitors the fresh turn.
  - With `--wait` or `--job-id`: runs single-turn synchronous takeover or managed-worker reattach.
- `adopted`: lists adopted panes with live watcher status, latest state, and screen summary.
- `unadopt [TARGET | --all]`: stops persistent watcher(s) and removes registry entries while leaving target Rex windows open.

## Auto-detach and settlement callbacks
- When `--on-settle` (or inherited `REXIAN_ON_SETTLE`) is non-empty and `--wait` is not set:
  - `run`, `adopt`, and `answer --block` detach immediately into a background monitor (`start_new_session=True`), returning exit `0` with `state: "detached"`, `job_id`, `result_file`, `detach_log`, and `callback_context`.
  - `exec` and `read` wait synchronously up to 5 seconds (`AUTO_DETACH_GRACE_SEC`); finishing within 5s returns normal output with no result file or callback. Otherwise they detach without restarting the RPC, write full result JSON on completion/timeout (`state`: `done`/`failed`/`timeout`, `exit_code`, `stdout`/`stderr` or `files`), and run the callback.
- `--wait` forces synchronous waiting and suppresses inherited `REXIAN_ON_SETTLE` (explicit `--on-settle` on workers still runs on settlement; synchronous `exec`/`read` never invoke callbacks).
- Results live strictly at `/tmp/rexian-<uid>/results/result-<job_id>.json` and logs at `/tmp/rexian-<uid>/logs/detach-<job_id>.log` (`0600` in `0700` dirs; >24h files pruned). Callbacks run via `/bin/zsh -lc` (fallback `/bin/sh -c`, 60s timeout) with inherited `REXIAN_*` cleared and `REXIAN_STATE`, `REXIAN_NAME`, `REXIAN_HOST`, `REXIAN_JOB_ID`, `REXIAN_WINDOW_ID`, `REXIAN_BLOCK_ID`, `REXIAN_SESSION_ID`, `REXIAN_REX_SESSION`, `REXIAN_RESULT_FILE`, `REXIAN_EXIT_CODE`, `REXIAN_CALLBACK_CONTEXT` exported.

## Blocked dialogs and Pi answers (`answer`)
```sh
scripts/rexian answer --host stepmind --job-id UUID --block BLOCK_OR_LABEL '{"answers":[{"questionIndex":0,"optionIndexes":[0]}]}'
scripts/rexian answer --host stepmind --job-id UUID - < /tmp/answer.json
```
- Delivers a JSON answer object (or `-` from stdin) to an open `pi` ask_user_question bridge (`--tool-call-id` optional when unambiguous).
- Omitting `--block` returns `state: "answered"` immediately after delivery without closing the window. Passing `--block TARGET` delivers and continues monitoring (auto-detaching if callback is active, or waiting with `--wait`); done and failed windows then close and empty sessions are cleaned up unless `--keep-open` is set. Blocked and authentication windows always stay open, including when the worker asks another question after an answer.

## Worker boundaries
`REXIAN_CHILD=1` workers execute directly within scope, never invoke Rexian recursively (including `standalone`/`ls`/`adopt`), and return verifiable `file:line` evidence, commit SHA, diffs, and verification output.
Feishu docs and shared memory are read-only for workers: return findings and candidate facts to the main session. Only authorized main agy on stepmind maintains worklogs under the `worklog` skill; never write experiment reports or drafts to disk.
