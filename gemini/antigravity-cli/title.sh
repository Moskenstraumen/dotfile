#!/usr/bin/env bash
# Terminal window title for Rex tabs: conversation title + [active background tasks].
# Falls back to directory basename before the conversation gets a title.
set -euo pipefail

{
  IFS= read -r TITLE
  IFS= read -r CWD
  IFS= read -r ACTIVE
} < <(
  jq -r '
    ((.conversation_title // "") | gsub("[\\r\\n\\t]+"; " ") | sub("^ +"; "") | sub(" +$"; "")),
    (.workspace.current_dir // .cwd // ""),
    ((.task_count // 0) + (if (.subagents | type) == "array" then ([.subagents[] | select(.status == "running")] | length) else 0 end))
  ' 2>/dev/null || printf '\n\n0\n'
)

if [ -n "$TITLE" ]; then
  LABEL="$TITLE"
elif [ -z "$CWD" ]; then
  LABEL="agy"
elif [ "$CWD" = "$HOME" ]; then
  LABEL="~"
elif [ "$CWD" = "/" ]; then
  LABEL="/"
else
  LABEL="$(basename "$CWD")"
fi

if [ "${ACTIVE:-0}" -gt 0 ]; then
  printf '%s [%s]\n' "$LABEL" "$ACTIVE"
else
  printf '%s\n' "$LABEL"
fi
