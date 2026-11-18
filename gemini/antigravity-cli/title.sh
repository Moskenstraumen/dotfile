#!/usr/bin/env bash
# Compact terminal window title for narrow Rex tabs (~6-15 chars):
#   ● step | ⚙ steptron | ⚙ step ·2 | ? routine
set -euo pipefail

{
  IFS= read -r STATE
  IFS= read -r CONFIRM
  IFS= read -r CWD
  IFS= read -r ACTIVE
} < <(
  jq -r '
    (.agent_state // "idle"),
    (if .tool_confirmation_pending == true then "true" else "false" end),
    (.workspace.current_dir // .cwd // ""),
    ((.task_count // 0) + (if (.subagents | type) == "array" then ([.subagents[] | select(.status == "running")] | length) else 0 end))
  ' 2>/dev/null || printf 'idle\nfalse\n\n0\n'
)

if [ "$CONFIRM" = "true" ] || [ "$STATE" = "reviewing" ] || [ "$STATE" = "authenticating" ]; then
  SYM="?"
else
  case "$STATE" in
    idle)  SYM="●" ;;
    error) SYM="!" ;;
    *)     SYM="⚙" ;;
  esac
fi

if [ -z "$CWD" ]; then
  DIR="agy"
elif [ "$CWD" = "$HOME" ]; then
  DIR="~"
else
  DIR="$(basename "$CWD")"
fi

if [ "${#DIR}" -gt 12 ]; then
  DIR="${DIR:0:11}…"
fi

if [ "${ACTIVE:-0}" -gt 0 ]; then
  printf '%s %s ·%s\n' "$SYM" "$DIR" "$ACTIVE"
else
  printf '%s %s\n' "$SYM" "$DIR"
fi
