---
name: rexian
description: Read files, run deterministic shell checks, and delegate visible pi or agy workers across Rex hosts.
---

# Rexian

Use `scripts/rexian` from this skill directory. With agy it is installed at `~/.gemini/config/skills/rexian/scripts/rexian`; with pi at `~/.pi/agent/skills/rexian/scripts/rexian`. Rex snapshot API 37 and Python 3 are required, and the target host needs Python 3 and zsh. Workers also need the selected authenticated harness.

## Choose a host and mode

`--host` accepts `stepmind`, `ali`, `mac`, or `local`. It defaults to `REXIAN_SELF_HOST` when set; otherwise Darwin selects `mac`, the CPFS workspace selects `ali`, `/data/projects` selects `stepmind`, and other hosts select `local`. Commands for the detected self host or `local` use local Rex; other hosts use `rex -S HOST`.

Set `--cwd` to a path on the target host. It defaults to `/mnt/cpfs/xuyucheng-fileset` on `ali`, `/data/projects` on `stepmind`, and the caller's current directory elsewhere. Use `--rex-session ID_OR_LABEL` to select a specific Rex session. Otherwise Rexian uses the first existing session, creating `work` only if none exists.

### File reads and shell checks

```sh
scripts/rexian --host ali --cwd /mnt/cpfs/xuyucheng-fileset --read path/to/file.py:10-60
scripts/rexian --host stepmind --cwd /data/projects --exec 'git status --short'
```

- `--read PATH[:START-END]` is repeatable. `PATH:START` reads from that line. `--max-lines` defaults to 200 per file when no end is given; `--max-bytes` defaults to 262144 per file or output stream. Binary files and directories are rejected.
- `--exec SHELL_CMD` runs a zsh login-shell command and returns its exit status. `--timeout` defaults to 60 seconds for reads and commands; zero is unlimited.
- `--raw` prints exact selected file bytes or command output without headers. For a raw read with no line range, the line cap is disabled but the byte cap remains. `--json` returns a JSON result with base64-encoded content or stdout and stderr, exit status, and truncation metadata.
- These modes use `rex.exec.session(argv, opts)`, not interactive worker windows. On API 37 the CLI supplies `rex do -s SESSION`: calling `session.attach` alone does not establish its execution context, and a `session_id` option is unsupported. Probe results travel in nonce-delimited base64 envelopes, so login-shell noise and ANSI output cannot be mistaken for JSON.

### Interactive workers

```sh
scripts/rexian --host stepmind --cwd /data/projects --name inspect-deployment --prompt 'Inspect the specified deployment configuration, make no changes, and return file:line evidence.'
scripts/rexian --host ali --cwd /mnt/cpfs/xuyucheng-fileset --name inspect-training --harness agy < prompt.txt
scripts/rexian --host mac --cwd /path/to/repo --session-id UUID --prompt 'Continue the previous investigation.'
```

New workers require `--name`. A resumed session uses its existing name unless overridden. Prompts come from `--prompt` or stdin. Give every worker full context, exact paths, non-overlapping file ownership, and verification commands. Inspect returned diffs and actual verification output, not just the summary.

`--harness` defaults to `pi`; choose `agy` explicitly when needed. Defaults are identical on all hosts:

- pi: `modelproxy/gpt-6.1-sol-coding`, `high` thinking effort, and `PI_PROGRAM_STATUS=1`.
- agy: `gemini-4-neon`, `high` effort, and `REXIAN_STATE_FILE` status reporting.

Override with `--model` and `--effort`. Workers run as normal visible Rex windows with `focus = false`, not detached panes. The window opens in the selected session and is visible to any Rex client viewing that session; Rexian does not switch or launch a client. Start uses the idempotency key `rexian-<job_id>`.

`--session-id` resumes a harness conversation. `--timeout` defaults to 14400 seconds for workers; zero waits indefinitely. Rexian waits for a final transcript response and settlement of background jobs or tasks, rather than trusting an idle screen alone. pi settlement reads JSONL messages and `bg_run` completion events; agy settlement combines the transcript and statusline state. Authentication failures keep the window open. Completed or failed workers close their windows unless `--keep-open` was requested.

Rexian prints the Rex session, window, block, and job IDs at start and in its result. A timeout or client disconnect does not stop the worker. The reconnect loop targets the same window and never relaunches it.

```sh
scripts/rexian --host stepmind --rex-session SESSION_ID --attach-window WINDOW_ID --attach-block BLOCK_ID --job-id UUID --harness pi
scripts/rexian --host stepmind --rex-session SESSION_ID --close-window WINDOW_ID
```

Use the returned IDs to reattach after a timeout. Pass `--session-id` when attaching to a resumed conversation; `--job-id` recovers a new pi session ID or agy state file. `--attach-block` can discover its current window when `--attach-window` is omitted. `--json` returns the reply, settlement state, IDs, usage, and whether the window remains open.

## Worker boundaries

A worker receives `REXIAN_CHILD=1` and must execute directly within scope. It must never invoke Rexian recursively. Return verifiable evidence, including `file:line`, commit SHA, diffs, and verification output. Feishu documents and shared memory are read-only for workers; return candidate facts to the main session. Only the main authorized agy session on `stepmind` maintains Feishu research worklogs, following the `worklog` skill. Never write experiment reports or report drafts to disk.
