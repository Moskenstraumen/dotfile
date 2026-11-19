#!/usr/bin/env bash
# Terminal window title for Rex tabs: conversation title + [active background tasks].
# Falls back to conversation_summaries.db when agy omits conversation_title for new conversations,
# then to directory basename before the conversation gets a title.
set -euo pipefail

PAYLOAD="$(cat)"

{
  IFS= read -r TITLE
  IFS= read -r CONV_ID
  IFS= read -r TRANSCRIPT_PATH
  IFS= read -r CWD
  IFS= read -r ACTIVE
} < <(
  printf '%s' "$PAYLOAD" | jq -r '
    ((.conversation_title // "") | gsub("[\\r\\n\\t]+"; " ") | sub("^ +"; "") | sub(" +$"; "")),
    (.conversation_id // .session_id // ""),
    (.transcript_path // ""),
    (.workspace.current_dir // .cwd // ""),
    ((.task_count // 0) + (if (.subagents | type) == "array" then ([.subagents[] | select(.status == "running")] | length) else 0 end))
  ' 2>/dev/null || printf '\n\n\n\n0\n'
)

if [ -z "$TITLE" ] && [[ "$CONV_ID" =~ ^[0-9a-fA-F-]+$ ]] && command -v sqlite3 >/dev/null 2>&1; then
  if [[ "$TRANSCRIPT_PATH" == */brain/* ]]; then
    SUMMARY_DB="${TRANSCRIPT_PATH%%/brain/*}/conversation_summaries.db"
  else
    SUMMARY_DB="${HOME}/.gemini/antigravity-cli/conversation_summaries.db"
  fi
  if [ -r "$SUMMARY_DB" ]; then
    DB_TITLE="$(
      sqlite3 -cmd '.timeout 100' -cmd 'PRAGMA query_only=ON;' "$SUMMARY_DB" \
        "SELECT title FROM conversation_summaries WHERE conversation_id = '${CONV_ID}' LIMIT 1;" \
        2>/dev/null || true
    )"
    if [ -n "$DB_TITLE" ]; then
      TITLE="$(printf '%s' "$DB_TITLE" | tr '\r\n\t' '   ' | sed -E 's/  +/ /g; s/^ +//; s/ +$//')"
    fi
  fi
fi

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
