#!/usr/bin/env bash
# pi-starline Powerline Pill status line for Antigravity CLI (agy).
# Matches ~/.config/pi/agent/starline.json:
#   pill segments: model, thinking, cwd (depth 2), git, sessionName, context, quota, tasks
#   no middle-dot separator, no price/cost segment.
set -euo pipefail

RESET=$'\033[0m'
BOLD=$'\033[1m'
DEFAULT_BG=$'\033[49m'
TEXT_DARK=$'\033[30m'
TEXT_LIGHT=$'\033[97m'

CAP_LEFT=""
CAP_RIGHT=""
SEP_SOLID=""
SEP_THIN=""

PAYLOAD="$(cat)"

{
  IFS= read -r STATE
  IFS= read -r MODEL_NAME
  IFS= read -r EFFORT
  IFS= read -r CYCLE_MODE
  IFS= read -r CWD
  IFS= read -r VCS_TYPE
  IFS= read -r VCS_BRANCH
  IFS= read -r VCS_DIRTY
  IFS= read -r TITLE
  IFS= read -r USED_PCT
  IFS= read -r CTX_WIN
  IFS= read -r QUOTA_STR
  IFS= read -r QUOTA_MIN_PCT
  IFS= read -r BG_TASKS
  IFS= read -r SUB_RUN
  IFS= read -r COLS
} < <(
  printf '%s' "$PAYLOAD" | jq -r '
    def fmt_count($v):
      if ($v // 0) <= 0 then ""
      elif $v < 1000 then "\($v | floor)"
      elif $v < 10000 then "\(((($v / 100) | round) / 10))k"
      elif $v < 1000000 then "\((($v / 1000) | round))k"
      elif $v < 10000000 then "\(((($v / 100000) | round) / 10))M"
      else "\((($v / 1000000) | round))M"
      end;
    def fmt_reset($s):
      if ($s // 0) <= 0 then ""
      elif $s >= 86400 then "\(($s / 86400 | floor))d"
      elif $s >= 3600 then "\(($s / 3600 | floor))h"
      else "\((($s + 59) / 60 | floor))m"
      end;
    def bucket_tag($k; $n):
      ($k | ascii_downcase) as $lk |
      if ($lk | test("5h|five|hour|short|burst")) then "5h"
      elif ($lk | test("week|7d")) then "wk"
      elif ($lk | test("day|daily|24h")) then "1d"
      elif ($lk | test("credit|g1")) then "cr"
      elif $n == 1 then "quota"
      else ($lk | gsub("[^a-z0-9]+"; "-") | split("-") | map(select(length > 0))[0] // "q")[0:6]
      end;
    (.agent_state // "idle"),
    (.model.display_name // .model.id // ""),
    (.model.effort // ""),
    (.cycle_mode // ""),
    (.workspace.current_dir // .cwd // ""),
    (.vcs.type // ""),
    (.vcs.branch // ""),
    (if .vcs.dirty == true then "true" elif .vcs.dirty == false then "false" else "" end),
    ((.conversation_title // "") | gsub("[\\r\\n\\t]+"; " ")),
    (.context_window.used_percentage // 0),
    fmt_count(.context_window.context_window_size // 0),
    (
      if (.quota | type) == "object" then
        ([.quota | to_entries[] | select((.value | type) == "object" and (.value.disabled // false | not))]) as $qs |
        ($qs | length) as $qn |
        [
          $qs[] |
          bucket_tag(.key; $qn) as $tag |
          if (.value.remaining_fraction | type) == "number" then
            ((.value.remaining_fraction * 100) | round) as $pct |
            fmt_reset(.value.reset_in_seconds) as $rst |
            if $pct <= 25 and $rst != "" then "\($tag) \($pct)%(\($rst))"
            else "\($tag) \($pct)%" end
          elif (.value.remaining_amount | type) == "number" then
            "\($tag) \(.value.remaining_amount | floor)"
          else empty end
        ] | join(" ")
      else "" end
    ),
    (
      if (.quota | type) == "object" then
        ([.quota | to_entries[] | select((.value | type) == "object" and (.value.disabled // false | not) and (.value.remaining_fraction | type) == "number") | ((.value.remaining_fraction * 100) | round)] | if length > 0 then min else 100 end)
      else 100 end
    ),
    (.task_count // 0),
    (if (.subagents | type) == "array" then ([.subagents[] | select(.status == "running")] | length) else 0 end),
    (.terminal_width // 120)
  ' 2>/dev/null || printf 'idle\n\n\n\n\n\n\n\n\n0\n\n\n100\n0\n0\n120\n'
)

PILL_TEXTS=()
PILL_COLORS=()

add_pill() {
  local text="$1" color="$2"
  [ -n "$text" ] || return 0
  PILL_TEXTS+=("$text")
  PILL_COLORS+=("$color")
}

# 1. model (starline default: blue)
if [ -n "$MODEL_NAME" ]; then
  CLEAN_MODEL="$MODEL_NAME"
  if [ -n "$EFFORT" ]; then
    CLEAN_MODEL="$(printf '%s' "$CLEAN_MODEL" | sed -E 's/[[:space:]]*\((Low|Medium|High|Max|XHigh)\)$//I')"
  fi
  if [ "$STATE" != "idle" ]; then
    add_pill "⠿ ${CLEAN_MODEL}" "blue"
  else
    add_pill "$CLEAN_MODEL" "blue"
  fi
fi

# 2. thinking / effort (+ non-default cycle mode)
if [ -n "$EFFORT" ] && [ "${EFFORT}" != "off" ]; then
  case "$EFFORT" in
    high|max|xhigh) add_pill "$EFFORT" "purple" ;;
    medium)         add_pill "$EFFORT" "blue" ;;
    *)              add_pill "$EFFORT" "neutral" ;;
  esac
fi

if [ -n "$CYCLE_MODE" ]; then
  case "$CYCLE_MODE" in
    plan)         add_pill "plan" "yellow" ;;
    auto)         add_pill "auto" "cyan" ;;
    accept-edits) add_pill "accept" "green" ;;
    *)            add_pill "$CYCLE_MODE" "neutral" ;;
  esac
fi

# 3. cwd (starline: bold cyan, pathDisplay mode=full, depth=2)
if [ -n "$CWD" ]; then
  NORM_CWD="${CWD%/}"
  [ -z "$NORM_CWD" ] && NORM_CWD="/"
  if [ "$NORM_CWD" = "$HOME" ]; then
    DISP_CWD="~"
  elif [[ "$NORM_CWD" == "$HOME/"* ]]; then
    REL="${NORM_CWD#"$HOME/"}"
    IFS='/' read -r -a PARTS <<< "$REL"
    N="${#PARTS[@]}"
    if [ "$N" -le 2 ]; then
      DISP_CWD="~/${REL}"
    else
      DISP_CWD="…/${PARTS[N-2]}/${PARTS[N-1]}"
    fi
  elif [ "$NORM_CWD" = "/" ]; then
    DISP_CWD="/"
  else
    REL="${NORM_CWD#/}"
    IFS='/' read -r -a PARTS <<< "$REL"
    N="${#PARTS[@]}"
    if [ "$N" -le 2 ]; then
      DISP_CWD="/${REL}"
    else
      DISP_CWD="…/${PARTS[N-2]}/${PARTS[N-1]}"
    fi
  fi
  add_pill "$DISP_CWD" "cyan"
fi

# 4. git (starline: bold purple, icons.git="", dirty="!")
if [ -z "$VCS_BRANCH" ] && [ -n "$CWD" ] && { [ "$VCS_TYPE" = "git" ] || [ -e "$CWD/.git" ]; }; then
  VCS_BRANCH="$(git -C "$CWD" --no-optional-locks symbolic-ref --short HEAD 2>/dev/null || git -C "$CWD" --no-optional-locks rev-parse --short HEAD 2>/dev/null || true)"
  if [ -n "$VCS_BRANCH" ] && [ -z "$VCS_DIRTY" ]; then
    if [ -n "$(git -C "$CWD" --no-optional-locks status --porcelain -uno --ignore-submodules=dirty 2>/dev/null | head -c 1)" ]; then
      VCS_DIRTY="true"
    else
      VCS_DIRTY="false"
    fi
  fi
fi

if [ -n "$VCS_BRANCH" ]; then
  GIT_TEXT="$VCS_BRANCH"
  [ "$VCS_DIRTY" = "true" ] && GIT_TEXT="${GIT_TEXT} !"
  add_pill "$GIT_TEXT" "purple"
fi

# 5. sessionName (starline: bold green)
if [ -n "$TITLE" ]; then
  if [ "${#TITLE}" -gt 24 ]; then
    TITLE="${TITLE:0:23}…"
  fi
  add_pill "$TITLE" "green"
fi

# 6. context (starline: 14%/1M, thresholds warning=70 error=90)
PCT_INT="$(LC_NUMERIC=C awk -v p="${USED_PCT:-0}" 'BEGIN { printf "%d", (p < 0 ? 0 : p + 0.5) }')"
if [ -n "$CTX_WIN" ]; then
  CTX_TEXT="${PCT_INT}%/${CTX_WIN}"
else
  CTX_TEXT="${PCT_INT}%"
fi
if [ "$PCT_INT" -ge 90 ]; then
  add_pill "$CTX_TEXT" "red"
elif [ "$PCT_INT" -ge 70 ]; then
  add_pill "$CTX_TEXT" "yellow"
else
  add_pill "$CTX_TEXT" "gray"
fi

# 7. quota usage (no cost/price)
if [ -n "$QUOTA_STR" ]; then
  if [ "${QUOTA_MIN_PCT:-100}" -le 10 ]; then
    add_pill "$QUOTA_STR" "red"
  elif [ "${QUOTA_MIN_PCT:-100}" -le 25 ]; then
    add_pill "$QUOTA_STR" "yellow"
  else
    add_pill "$QUOTA_STR" "neutral"
  fi
fi

# 8. running subagents / background tasks
if [ "${SUB_RUN:-0}" -gt 0 ]; then
  if [ "$SUB_RUN" -eq 1 ]; then
    add_pill "1 agent" "green"
  else
    add_pill "${SUB_RUN} agents" "green"
  fi
fi
if [ "${BG_TASKS:-0}" -gt 0 ]; then
  if [ "$BG_TASKS" -eq 1 ]; then
    add_pill "1 task" "yellow"
  else
    add_pill "${BG_TASKS} tasks" "yellow"
  fi
fi

COUNT="${#PILL_TEXTS[@]}"
[ "$COUNT" -gt 0 ] || exit 0

bg_sgr() {
  case "$1" in
    blue)    printf '\033[44m' ;;
    cyan)    printf '\033[46m' ;;
    purple)  printf '\033[45m' ;;
    green)   printf '\033[42m' ;;
    yellow)  printf '\033[43m' ;;
    red)     printf '\033[41m' ;;
    gray)    printf '\033[100m' ;;
    *)       printf '\033[48;2;69;71;90m' ;;
  esac
}

fg_of_bg() {
  case "$1" in
    blue)    printf '\033[34m' ;;
    cyan)    printf '\033[36m' ;;
    purple)  printf '\033[35m' ;;
    green)   printf '\033[32m' ;;
    yellow)  printf '\033[33m' ;;
    red)     printf '\033[31m' ;;
    gray)    printf '\033[90m' ;;
    *)       printf '\033[38;2;69;71;90m' ;;
  esac
}

contrast_fg() {
  case "$1" in
    gray) printf '%s' "$TEXT_DARK" ;;
    *)    printf '%s' "$TEXT_LIGHT" ;;
  esac
}

# Drop overflowing pills from the right and append +N counter like pi-starline.
KEPT="$COUNT"
SHOW_COUNTER=0
while [ "$KEPT" -gt 1 ]; do
  TOTAL_W=2
  for ((i = 0; i < KEPT; i++)); do
    [ "$i" -gt 0 ] && TOTAL_W=$(( TOTAL_W + 1 ))
    TOTAL_W=$(( TOTAL_W + ${#PILL_TEXTS[i]} + 2 ))
  done
  if [ "$SHOW_COUNTER" -eq 1 ]; then
    DROPPED=$(( COUNT - KEPT ))
    COUNTER_TXT="+${DROPPED}"
    TOTAL_W=$(( TOTAL_W + 1 + ${#COUNTER_TXT} + 2 ))
  fi
  if [ "$TOTAL_W" -le "${COLS:-120}" ]; then
    break
  fi
  KEPT=$(( KEPT - 1 ))
  SHOW_COUNTER=1
done

RENDER_TEXTS=("${PILL_TEXTS[@]:0:KEPT}")
RENDER_COLORS=("${PILL_COLORS[@]:0:KEPT}")
if [ "$SHOW_COUNTER" -eq 1 ]; then
  DROPPED=$(( COUNT - KEPT ))
  RENDER_TEXTS+=("+${DROPPED}")
  RENDER_COLORS+=("neutral")
fi

N_RENDER="${#RENDER_TEXTS[@]}"
OUT="${DEFAULT_BG}$(fg_of_bg "${RENDER_COLORS[0]}")${CAP_LEFT}${RESET}"

for ((i = 0; i < N_RENDER; i++)); do
  c="${RENDER_COLORS[i]}"
  t="${RENDER_TEXTS[i]}"
  OUT+="$(bg_sgr "$c")$(contrast_fg "$c")${BOLD} ${t} ${RESET}"
  if [ $(( i + 1 )) -lt "$N_RENDER" ]; then
    nc="${RENDER_COLORS[i+1]}"
    if [ "$c" = "$nc" ]; then
      OUT+="$(bg_sgr "$c")$(contrast_fg "$c")${SEP_THIN}${RESET}"
    else
      OUT+="$(bg_sgr "$nc")$(fg_of_bg "$c")${SEP_SOLID}${RESET}"
    fi
  else
    OUT+="${DEFAULT_BG}$(fg_of_bg "$c")${CAP_RIGHT}${RESET}"
  fi
done

printf '%s\n' "$OUT"
