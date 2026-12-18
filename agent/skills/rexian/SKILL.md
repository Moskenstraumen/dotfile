---
name: rexian
description: Read files, run deterministic shell checks, and delegate visible pi or agy workers across Rex hosts.
---

# Rexian

Use `scripts/rexian` from this skill directory. With agy it is installed at `~/.gemini/config/skills/rexian/scripts/rexian`; with pi at `~/.pi/agent/skills/rexian/scripts/rexian`. Rex snapshot API 37 and Python 3 are required, and the target host needs Python 3 and zsh. Workers also need the selected authenticated harness.

## Choose a host and mode

| Need | Route | Why |
| :--- | :--- | :--- |
| Local read-only inspections (`read_file`, `git status`, `git diff`, `git log`), Feishu `worklog`, `~/.agent/memory/`, post-review merges, or trivial few-line edits | Direct in main `agy` | Single-turn or coordinator-owned work with no worker overhead |
| Cross-host file slices (`path:start-end`), status checks, or post-delegation `git diff` verification | Synchronous `rexian --read` or `rexian --exec` (`WaitMsBeforeAsync: 5000` to `10000`) | Zero LLM tokens, sub-second startup, exact bytes |
| Code implementation, multi-file edits or refactoring, isolated worktree Git operations, build, test, or debug loops, multi-turn codebase investigations, parallel tasks, or cross-host multi-step work (on both local and remote hosts) | Async interactive `rexian` worker (`WaitMsBeforeAsync: 500` in `agy`, `bg_run` in standalone `pi`) | Defaults to `pi` (`modelproxy/gpt-6.1-sol-coding`, `high`), runs in a visible Rex window, and returns a settled summary |

`--host` accepts `stepmind`, `ali`, `mac`, or `local`. It defaults to `REXIAN_SELF_HOST` when set; otherwise Darwin selects `mac`, the CPFS workspace selects `ali`, `/data/projects` selects `stepmind`, and other hosts select `local`. Commands for the detected self host or `local` use local Rex; other hosts use `rex -S HOST`.

Set `--cwd` to a path on the target host. It defaults to `/mnt/cpfs/xuyucheng-fileset` on `ali`, `/data/projects` on `stepmind`, and the caller's current directory elsewhere. `--cwd` does not select a Rex session.

Use `--rex-session ID_OR_LABEL` to select a specific Rex session. Without it, local calls use the caller's current Rex session when it is present in the session list. Otherwise Rexian uses the sole existing session, or creates `work` if none exists. If multiple sessions remain and no current session can be determined, worker window operations (dispatch, `--attach-block`, wait, and `--close-window`) fail before acting, tell the caller to pass `--rex-session`, and list available session labels and IDs. Non-window `--read`, `--exec`, and `--answer --no-wait` calls retain the first-session fallback; a remote host's reported current session is not used.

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

Launch interactive workers asynchronously so the main session stays responsive and parallel workers run concurrently:

- From `agy`: invoke `run_command` with `WaitMsBeforeAsync: 500`, then wait for the completion notification instead of polling.
- From standalone `pi`: invoke `bg_run`.

```sh
# Local code edit in an isolated worktree (defaults to pi with modelproxy/gpt-6.1-sol-coding, high)
scripts/rexian --host local --cwd /data/projects/steptron --name fix-rollout-mask <<'EOF'
Create worktree /data/projects/.worktrees/steptron/fix-rollout-mask on branch agent/fix-rollout-mask from the current main-checkout branch.
Modify only <exact paths> to <goal>, keep docs and repository tests untouched, run <verification command> outside the repo, and commit locally with a Conventional Commit message.
Return file:line root-cause findings, commit SHA, git show --stat, and full verification output.
EOF

# Remote code edit or multi-step investigation on ali (default pi)
scripts/rexian --host ali --cwd /mnt/cpfs/xuyucheng-fileset/projects/steptron --name rl-config-refactor <<'EOF'
Inspect <paths>, implement <change> in an isolated worktree, verify with <command>, and commit on agent/rl-config-refactor.
Return commit SHA, git show --stat, and verification output.
EOF

# Explicit agy worker when needed
scripts/rexian --host ali --cwd /mnt/cpfs/xuyucheng-fileset --name inspect-training --harness agy < prompt.txt

# Resume an existing worker session
scripts/rexian --host mac --cwd /Users/moskenstraumen/Documents/Work/step --session-id UUID --prompt 'Address the review feedback and rerun verification.'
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

### Blocked dialogs and Pi answers

Rexian returns `state=blocked` for Pi `ask_user_question` (`blocked_kind=question`) and other OSC 7501 blocking dialogs, such as `permission`. It always keeps blocked windows open. Results include `blocked_kind`, `blocked_message`, `bridge_available`, and `pending_questions` with tool-call IDs, zero-based question and option indices, labels, descriptions, and available previews. Authentication still returns `state=auth_required`.

When `bridge_available=true`, answer an open Pi questionnaire using the returned job and block IDs:

```sh
scripts/rexian --host stepmind --rex-session SESSION_ID --job-id UUID --attach-block BLOCK_ID \
  --answer '{"answers":[{"questionIndex":0,"optionIndexes":[0]}]}'

# Explicit target; read the answer JSON from stdin
printf '%s\n' '{"answers":[{"questionIndex":0,"text":"Custom answer","notes":"Context"}],"globalNote":"Overall note"}' | \
  scripts/rexian --host stepmind --job-id UUID --attach-block BLOCK_ID --tool-call-id TOOL_CALL_ID --answer -

# Decline the questionnaire and return after delivery, without waiting for the worker
scripts/rexian --host stepmind --job-id UUID --answer '{"cancel":true}' --no-wait
```

`--tool-call-id` is optional when exactly one questionnaire is open and required when several are open; `toolCallId` in the JSON also selects a target. Answers must cover every question with valid indices or non-blank custom text. Rejected answers leave the dialog open and return `state=answer_rejected`. By default, an accepted answer continues waiting for completion or the next blocking dialog, so `--attach-block` is required. `--no-wait` instead returns `state=answered` after delivery and does not require a block ID. `--answer` requires `--harness pi` and `--job-id` and cannot be combined with dispatch, read, execution, or close-window modes.

Answering directly in the Rex window remains compatible: the first answer wins. For generic dialogs or unavailable bridges, answer in that window and reattach with the returned IDs.

## Worker boundaries

A worker receives `REXIAN_CHILD=1` and must execute directly within scope. It must never invoke Rexian recursively. Return verifiable evidence, including `file:line`, commit SHA, diffs, and verification output. Feishu documents and shared memory are read-only for workers; return candidate facts to the main session. Only the main authorized agy session on `stepmind` maintains Feishu research worklogs, following the `worklog` skill. Never write experiment reports or report drafts to disk.
