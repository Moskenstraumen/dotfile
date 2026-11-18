#!/usr/bin/env bash
# Starline-aligned status line for Antigravity CLI (agy).
# Segments: state · model · effort · cwd · git · title · context · quota/usage · tasks
set -euo pipefail

R=$'\033[0m'
B=$'\033[1m'
D=$'\033[2m'
FG_RED=$'\033[91m'
FG_GREEN=$'\033[92m'
FG_YELLOW=$'\033[93m'
FG_CYAN=$'\033[96m'
FG_PURPLE=$'\033[95m'
FG_GRAY=$'\033[90m'
FG_WHITE=$'\033[97m'

SEP="${FG_GRAY} · ${R}"

PAYLOAD="$(cat)"

{
  IFS= read -r STATE
  IFS= read -r CONFIRM
  IFS= read -r MODEL_NAME
  IFS= read -r EFFORT
  IFS= read -r CYCLE_MODE
  IFS= read -r CWD
  IFS= read -r VCS_TYPE
  IFS= read -r VCS_BRANCH
  IFS= read -r VCS_DIRTY
  IFS= read -r TITLE
  IFS= read -r USED_PCT
  IFS= read -r IN_TOK
  IFS= read -r OUT_TOK
  IFS= read -r QUOTA_STR
  IFS= read -r COST_USD
  IFS= read -r BG_TASKS
  IFS= read -r SUB_RUN
  IFS= read -r COLS
} < <(
  printf '%s' "$PAYLOAD" | jq -r '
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
    (if .tool_confirmation_pending == true then "true" else "false" end),
    (.model.display_name // .model.id // ""),
    (.model.effort // ""),
    (.cycle_mode // ""),
    (.workspace.current_dir // .cwd // ""),
    (.vcs.type // ""),
    (.vcs.branch // ""),
    (if .vcs.dirty == true then "true" elif .vcs.dirty == false then "false" else "" end),
    ((.conversation_title // "") | gsub("[\\r\\n\\t]+"; " ")),
    (.context_window.used_percentage // 0),
    (.context_window.total_input_tokens // 0),
    (.context_window.total_output_tokens // 0),
    (
      if (.quota | type) == "object" then
        ([.quota | to_entries[] | select((.value | type) == "object" and (.value.disabled // false | not))] ) as $qs |
        ($qs | length) as $qn |
        [
          $qs[] |
          bucket_tag(.key; $qn) as $tag |
          if (.value.remaining_fraction | type) == "number" then
            ((.value.remaining_fraction * 100) | round) as $pct |
            fmt_reset(.value.reset_in_seconds) as $rst |
            "\($tag):pct:\($pct):\(if $pct <= 25 and $rst != "" then $rst else "" end)"
          elif (.value.remaining_amount | type) == "number" then
            "\($tag):amt:\(.value.remaining_amount | floor):"
          else empty end
        ] | join("|")
      else "" end
    ),
    (.cost.total_usd // 0),
    (.task_count // 0),
    (if (.subagents | type) == "array" then ([.subagents[] | select(.status == "running")] | length) else 0 end),
    (.terminal_width // 120)
  ' 2>/dev/null || printf 'idle\nfalse\n\n\n\n\n\n\n\n\n0\n0\n0\n\n0\n0\n0\n120\n'
)

# 1. State icon
if [ "$CONFIRM" = "true" ] || [ "$STATE" = "reviewing" ] || [ "$STATE" = "authenticating" ]; then
  ICON="${FG_YELLOW}${B}?${R}"
else
  case "$STATE" in
    idle)         ICON="${FG_GREEN}${B}●${R}" ;;
    thinking)     ICON="${FG_YELLOW}${B}◆${R}" ;;
    working)      ICON="${FG_CYAN}${B}⚙${R}" ;;
    tool_use)     ICON="${FG_PURPLE}${B}🔧${R}" ;;
    error)        ICON="${FG_RED}${B}!${R}" ;;
    *)            ICON="${D}◐${R}" ;;
  esac
fi

SEGMENTS=()

# 2. Model + thinking effort (+ cycle mode)
if [ -n "$MODEL_NAME" ]; then
  CLEAN_MODEL="$MODEL_NAME"
  if [ -n "$EFFORT" ]; then
    # Strip trailing "(Medium)" etc. when effort is shown explicitly
    CLEAN_MODEL="$(printf '%s' "$CLEAN_MODEL" | sed -E 's/[[:space:]]*\((Low|Medium|High|Max|XHigh)\)$//I')"
    MODEL_SEG="${ICON} ${FG_WHITE}${B}${CLEAN_MODEL}${R} ${D}${EFFORT}${R}"
  else
    MODEL_SEG="${ICON} ${FG_WHITE}${B}${CLEAN_MODEL}${R}"
  fi
else
  MODEL_SEG="${ICON} ${D}${STATE}${R}"
fi

if [ -n "$CYCLE_MODE" ]; then
  case "$CYCLE_MODE" in
    plan)         MODEL_SEG="${MODEL_SEG} ${FG_YELLOW}[plan]${R}" ;;
    auto)         MODEL_SEG="${MODEL_SEG} ${FG_CYAN}[auto]${R}" ;;
    accept-edits) MODEL_SEG="${MODEL_SEG} ${FG_GREEN}[accept]${R}" ;;
    *)            MODEL_SEG="${MODEL_SEG} ${D}[${CYCLE_MODE}]${R}" ;;
  esac
fi
SEGMENTS+=("$MODEL_SEG")

# 3. CWD (bold cyan, full on wide terminals, depth-2 on narrow)
if [ -n "$CWD" ]; then
  if [[ "$CWD" == "$HOME"* ]]; then
    DISP_CWD="~${CWD#"$HOME"}"
  else
    DISP_CWD="$CWD"
  fi
  if [ "$COLS" -lt 115 ]; then
    SLASH_COUNT="$(printf '%s' "$DISP_CWD" | tr -cd '/' | wc -c | tr -d ' ')"
    if [ "$SLASH_COUNT" -ge 3 ]; then
      TAIL2="$(printf '%s' "$DISP_CWD" | awk -F/ '{print $(NF-1)"/"$NF}')"
      DISP_CWD="…/${TAIL2}"
    fi
  fi
  SEGMENTS+=("${FG_CYAN}${B}${DISP_CWD}${R}")
fi

# 4. Git branch + dirty flag (bold purple, fallback to fast git read when schema omits branch)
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
  DIRTY_MARK=""
  [ "$VCS_DIRTY" = "true" ] && DIRTY_MARK="${FG_YELLOW}*${R}"
  SEGMENTS+=("${FG_PURPLE}${B}${VCS_BRANCH}${R}${DIRTY_MARK}")
fi

# 5. Session / conversation title (bold green, wide screens only)
if [ -n "$TITLE" ] && [ "$COLS" -ge 115 ]; then
  if [ "${#TITLE}" -gt 24 ]; then
    TITLE="${TITLE:0:23}…"
  fi
  SEGMENTS+=("${FG_GREEN}${B}${TITLE}${R}")
fi

# 6. Context usage
PCT_INT="${USED_PCT%.*}"
PCT_INT="${PCT_INT:-0}"
PCT_FMT="$(LC_NUMERIC=C printf '%.0f' "$USED_PCT")"
if [ "$PCT_INT" -ge 85 ]; then
  CTX_COLOR="$FG_RED"
elif [ "$PCT_INT" -ge 60 ]; then
  CTX_COLOR="$FG_YELLOW"
else
  CTX_COLOR="$FG_WHITE"
fi

TOT_TOK=$(( ${IN_TOK:-0} + ${OUT_TOK:-0} ))
if [ "$TOT_TOK" -ge 1000000 ]; then
  TOK_FMT="$(LC_NUMERIC=C awk -v t="$TOT_TOK" 'BEGIN { printf "%.1fM", t/1000000 }')"
  CTX_SEG="${FG_GRAY}ctx${R} ${CTX_COLOR}${PCT_FMT}%${R}${D}(${TOK_FMT})${R}"
elif [ "$TOT_TOK" -ge 1000 ]; then
  TOK_FMT="$(( TOT_TOK / 1000 ))k"
  CTX_SEG="${FG_GRAY}ctx${R} ${CTX_COLOR}${PCT_FMT}%${R}${D}(${TOK_FMT})${R}"
else
  CTX_SEG="${FG_GRAY}ctx${R} ${CTX_COLOR}${PCT_FMT}%${R}"
fi
SEGMENTS+=("$CTX_SEG")

# 7. Quota / credits / cost usage
if [ -n "$QUOTA_STR" ]; then
  Q_PARTS=()
  IFS='|' read -r -a Q_ARR <<< "$QUOTA_STR"
  for item in "${Q_ARR[@]}"; do
    [ -z "$item" ] && continue
    IFS=':' read -r q_tag q_kind q_val q_rst <<< "$item"
    if [ "$q_kind" = "pct" ]; then
      if [ "$q_val" -le 10 ]; then
        qc="$FG_RED"
      elif [ "$q_val" -le 25 ]; then
        qc="$FG_YELLOW"
      else
        qc="$FG_WHITE"
      fi
      rst_sfx=""
      [ -n "$q_rst" ] && rst_sfx="${D}(${q_rst})${R}"
      Q_PARTS+=("${FG_GRAY}${q_tag}${R} ${qc}${q_val}%${R}${rst_sfx}")
    elif [ "$q_kind" = "amt" ]; then
      Q_PARTS+=("${FG_GRAY}${q_tag}${R} ${FG_WHITE}${q_val}${R}")
    fi
  done
  if [ "${#Q_PARTS[@]}" -gt 0 ]; then
    Q_JOINED="${Q_PARTS[0]}"
    for ((i = 1; i < ${#Q_PARTS[@]}; i++)); do
      Q_JOINED="${Q_JOINED} ${Q_PARTS[$i]}"
    done
    SEGMENTS+=("$Q_JOINED")
  fi
fi

if LC_NUMERIC=C awk -v c="${COST_USD:-0}" 'BEGIN { exit !(c > 0) }'; then
  COST_FMT="$(LC_NUMERIC=C printf '$%.2f' "$COST_USD")"
  SEGMENTS+=("${D}${COST_FMT}${R}")
fi

# 8. Active background tasks / subagents
ACTIVE_PARTS=()
[ "${BG_TASKS:-0}" -gt 0 ] && ACTIVE_PARTS+=("${FG_CYAN}bg:${BG_TASKS}${R}")
[ "${SUB_RUN:-0}" -gt 0 ] && ACTIVE_PARTS+=("${FG_PURPLE}sub:${SUB_RUN}${R}")
if [ "${#ACTIVE_PARTS[@]}" -gt 0 ]; then
  SEGMENTS+=("${ACTIVE_PARTS[*]}")
fi

OUT="${SEGMENTS[0]}"
for ((i = 1; i < ${#SEGMENTS[@]}; i++)); do
  OUT="${OUT}${SEP}${SEGMENTS[$i]}"
done

printf '%s\n' "$OUT"
