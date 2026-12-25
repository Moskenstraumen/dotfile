---
name: rexian
description: Read, exec, adopt Rex windows, and delegate pi or agy workers.
---
# Rexian
Use `scripts/rexian`: `~/.gemini/config/skills/rexian/scripts/rexian` for agy; `~/.pi/agent/skills/rexian/scripts/rexian` for pi.
Python 3 + Rex; targets need zsh and authenticated harness.
Commands: `run`, `standalone`, `ls`, `adopt`, `adopted`, `unadopt`, `exec`, `read`, `answer`.

## Shared flags
- `--host HOST`: non-empty; default `REXIAN_SELF_HOST`, else Darwin -> `mac`, CPFS -> `ali`, `/data/projects` -> `stepmind`, else `local`. Self/`local`: local; remote: `rex -S HOST`.
- `--session ID_OR_LABEL`: missing labels auto-create; missing explicit `session:` IDs fail. `--json`: JSON output.
- `--cwd` (`run`, `standalone`, `exec`, `read`): `ali` -> `/mnt/cpfs/xuyucheng-fileset`, `stepmind` -> `/data/projects`, else caller cwd; not session selection.
- `run`, `adopt`, `exec`, `read`, `answer`: `--on-settle CMD` inherits `REXIAN_ON_SETTLE`; `--on-settle ''` disables it. `--callback-context TEXT`: context.
- `--wait`: synchronous, no inherited callback. Explicit worker callbacks run; synchronous `read`/`exec` never call back.
- `--timeout SEC`: `run`/`adopt`/`answer` default `14400`, `exec`/`read` default `60`; `0`: unlimited.
- Close: native `rex [-S HOST] window close`.

## Read and exec
```sh
scripts/rexian read --host ali file.py:10-60 other.py:20
scripts/rexian exec --host stepmind --cwd /data/projects 'git status --short'
```
- `read PATH[:START-END] ...`; `PATH:START` reads onward. Defaults: `--max-lines 200`, `--max-bytes 262144`. Rejects directories/binaries; target-host timeout.
- `exec CMD`: zsh login shell, synchronous exit status. Both: `--name`, `--raw` (no headers), `--max-bytes`; raw unranged reads drop only the line cap.
- Callback-enabled `read`/`exec`: 5s grace; finish within 5s -> output, no callback/result file; else detach without replay, write results, call back.

## Run and standalone
```sh
scripts/rexian run --name inspect --harness agy --prompt 'Inspect.'
scripts/rexian standalone --name research
```
- `run`: new -> `--name`; resume -> `--session-id UUID`, name reused unless overridden. `--prompt TEXT` or stdin. Visible/unfocused, `REXIAN_CHILD=1`.
- Defaults: `--harness pi`, `modelproxy/gpt-6.1-sol-coding`, `high`; `--harness agy`: `gemini-4-neon`, `high`. Override `--model`/`--effort`.
- `run`: done/failed closes unless `--keep-open`; blocked/auth stays open. Timeout/disconnect never stops workers; reattach with `adopt`.
- `standalone`: immediate independent top-level `pi`/`agy`; no `REXIAN_CHILD`, monitor, auto-close, `--wait`/callback/`--timeout`. Supports resume/prompt.

## Discover and adopt
```sh
scripts/rexian ls --host stepmind --json
scripts/rexian adopt --host stepmind BLOCK_OR_LABEL --prompt 'Summarize status.'
scripts/rexian adopted --json
scripts/rexian unadopt --host stepmind BLOCK_OR_LABEL
```
- `ls`: live pi/agy blocks, all sessions or `--session`; `--all`: non-agents too. `adopt`: block ID or window/block label; ALWAYS `kept_open: true`.
- Async `adopt`: callback, no `--wait`/`--job-id`; one watcher per host/block, reused across turns until unadopt/exit/window close. Settled: silent baseline; working: `adopted_in_flight`.
- `adopt --prompt TEXT`: reject exited/working/blocked/auth, pending prompts, unset-state blocking prompts BEFORE input; atomic send, new-turn watch.
- `adopt --wait`/`--job-id UUID`: single-turn takeover or managed-worker reattach.
- `adopted`: watcher status/state/screen. `unadopt TARGET`/`--all`: stop watchers, remove adoption, leave windows open.

## Persistent proactive filter
- Human `done`/`idle`, no auth, unknown duration or duration < `--notify-min-sec`: silent, no probe. `180`s default (`REXIAN_NOTIFY_MIN_SEC`).
- `window_closed` without prompt/adopted in-flight turn: silent, no probe.
- Others (`prompt`, `adopted_in_flight`, `blocked`, `failed`/`error`, `exited`, `auth_needed`, adopted/prompt `window_closed`, long human): check presence.
- Present: Rex App connected/attached to that session AND Mac on-console, unlocked, `HIDIdleTime < --idle-threshold-sec` (default `60`s; `REXIAN_IDLE_THRESHOLD_SEC`). No focus/front-app requirement.
- `--presence-host`: default `mac` (`REXIAN_PRESENCE_HOST`); empty skips Mac, App attachment alone means present.
- Present: silent registry refresh, no `on_settle`; absent/offline/probe error: fail-open callback, diagnostics. Both clear turn/pending prompt; exit/window close removes adoption/stops watcher. One-shot `run` unaffected.

## Detach and answer
- Non-empty `--on-settle`/`REXIAN_ON_SETTLE`: `run`, `adopt`, `answer --block` detach immediately unless `--wait`.
- JSON: `/tmp/rexian-<uid>/results/result-<job_id>.json`. Flags/callback env: `scripts/rexian <subcmd> --help` or source.
- `answer --job-id UUID PAYLOAD`: Pi JSON object or `-` (stdin); `--tool-call-id`: disambiguate.
- No `--block`: returns `answered`, window stays open. `--block TARGET`: monitor; done/failed closes unless `--keep-open`, blocked/auth stays open.
- `scripts/rexian answer --job-id UUID --block BLOCK '{"answers":[{"questionIndex":0,"optionIndexes":[0]}]}'`.
- `REXIAN_CHILD=1` workers never invoke `rexian` recursively.
