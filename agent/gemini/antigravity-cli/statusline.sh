#!/usr/bin/env bash
# Plain pipe-separated status line for Antigravity CLI (agy).
# Segments: model | effort | cwd (depth 2) | git | context | gemini usage | tasks
set -euo pipefail

SEP=" | "
PAYLOAD="$(cat)"

SETTINGS_JSON=""
if [[ "$PAYLOAD" == *[Oo]rchestrator* ]]; then
  SETTINGS_PATH="${HOME}/.gemini/antigravity-cli/settings.json"
  if [[ "$PAYLOAD" =~ \"transcript_path\"[[:space:]]*:[[:space:]]*\"([^\"]+)/brain/ ]]; then
    CANDIDATE_SETTINGS="${BASH_REMATCH[1]}/settings.json"
    [ -r "$CANDIDATE_SETTINGS" ] && SETTINGS_PATH="$CANDIDATE_SETTINGS"
  fi
  [ -r "$SETTINGS_PATH" ] && SETTINGS_JSON="$(<"$SETTINGS_PATH")"
fi

{
  IFS= read -r STATE
  IFS= read -r MODEL_NAME
  IFS= read -r EFFORT
  IFS= read -r CWD
  IFS= read -r VCS_TYPE
  IFS= read -r VCS_BRANCH
  IFS= read -r VCS_DIRTY
  IFS= read -r USED_PCT
  IFS= read -r CTX_WIN
  IFS= read -r QUOTA_STR
  IFS= read -r BG_TASKS
  IFS= read -r SUB_RUN
  IFS= read -r COLS
  IFS= read -r CONV_ID
  IFS= read -r TRANSCRIPT_PATH
} < <(
  printf '%s' "$PAYLOAD" | jq -r --arg settings "$SETTINGS_JSON" '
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
    def is_gemini_bucket($k):
      ($k | ascii_downcase) as $lk |
      ($lk | test("(^|[-_])gemini($|[-_])")) and (($lk | test("non[-_]?gemini")) | not);
    def bucket_tag($k):
      ($k | ascii_downcase | sub("^gemini[-_]?"; "")) as $rest |
      if $rest == "" then "quota"
      elif ($rest | test("^(5h|five[-_]?hour|short|burst)$")) then "5h"
      elif ($rest | test("^(weekly|week|7d)$")) then "wk"
      elif ($rest | test("^(daily|day|24h)$")) then "1d"
      else
        ($rest
          | gsub("weekly|week|7d"; "wk")
          | gsub("five[-_]?hour"; "5h")
          | gsub("daily|day|24h"; "1d"))
      end;
    def bucket_order($tag):
      if $tag == "5h" then 0
      elif $tag == "1d" then 1
      elif $tag == "wk" then 2
      else 3
      end;
    def is_orchestrator_model($m):
      (($m.id // "") | ascii_downcase | startswith("gemini-pro-orchestrator"))
      or (($m.display_name // "") | startswith("Orchestrator"));
    def parse_orchestrator_planner($raw):
      ($raw | sub("^ +"; "") | sub(" +$"; "")) as $p |
      if $p == "" then null
      elif ($p | test("\\((low|medium|high|xhigh|max)\\)$"; "i")) then
        ($p | capture("^(?<base>.*?)\\s*\\((?<eff>low|medium|high|xhigh|max)\\)$"; "i")) as $m |
        {
          label: ($m.base | sub("^Gemini\\s+[0-9.]+\\s+"; "")),
          effort: ($m.eff | ascii_downcase)
        }
      elif ($p | test("-(low|medium|high|xhigh|max)$"; "i")) then
        ($p | capture("^(?<base>.*)-(?<eff>low|medium|high|xhigh|max)$"; "i")) as $m |
        {
          label: (
            if ($m.base | test("^gemini-[0-9.]+-[a-z0-9]+$"; "i")) then
              ($m.base | sub("^gemini-[0-9.]+-"; ""; "i") | (.[0:1] | ascii_upcase) + (.[1:] | ascii_downcase))
            else $m.base end
          ),
          effort: ($m.eff | ascii_downcase)
        }
      else
        {
          label: ($p | sub("^Gemini\\s+[0-9.]+\\s+"; "")),
          effort: ""
        }
      end;
    (
      if (.model | type) == "object" and is_orchestrator_model(.model) then
        parse_orchestrator_planner(
          .orchestrator.planner
          // (($settings | try fromjson catch {}) | .orchestrator.planner)
          // ""
        )
      else null end
    ) as $orch |
    (.agent_state // "idle"),
    (if $orch != null and $orch.label != "" then "Orchestrator (\($orch.label))" else (.model.display_name // .model.id // "") end),
    (if (.model.effort // "") != "" then .model.effort elif $orch != null then $orch.effort else "" end),
    (.workspace.current_dir // .cwd // ""),
    (.vcs.type // ""),
    (.vcs.branch // ""),
    (if .vcs.dirty == true then "true" elif .vcs.dirty == false then "false" else "" end),
    (.context_window.used_percentage // 0),
    fmt_count(.context_window.context_window_size // 0),
    (
      if (.quota | type) == "object" then
        [
          .quota
          | to_entries[]
          | select(
              is_gemini_bucket(.key)
              and (.value | type) == "object"
              and (.value.disabled // false | not)
            )
          | bucket_tag(.key) as $tag
          | {
              tag: $tag,
              ord: bucket_order($tag),
              text: (
                if (.value.remaining_fraction | type) == "number" then
                  ((.value.remaining_fraction * 100) | round) as $pct |
                  fmt_reset(.value.reset_in_seconds) as $rst |
                  if $pct <= 25 and $rst != "" then "\($tag) \($pct)%(\($rst))"
                  else "\($tag) \($pct)%" end
                elif (.value.remaining_amount | type) == "number" then
                  "\($tag) \(.value.remaining_amount | floor)"
                else "" end
              )
            }
          | select(.text != "")
        ]
        | sort_by(.ord, .tag)
        | map(.text)
        | join(" ")
      else "" end
    ),
    (.task_count // 0),
    (if (.subagents | type) == "array" then ([.subagents[] | select(.status == "running")] | length) else 0 end),
    (.terminal_width // 120),
    (.conversation_id // .session_id // ""),
    (.transcript_path // "")
  ' 2>/dev/null || printf 'idle\n\n\n\n\n\n\n0\n\n\n0\n0\n120\n\n\n'
)

if [ -n "${REXIAN_STATE_FILE:-}" ]; then
  TMP_STATE="${REXIAN_STATE_FILE}.tmp.$$"
  jq -nc \
    --arg cid "${CONV_ID:-}" \
    --arg tp "${TRANSCRIPT_PATH:-}" \
    --arg st "${STATE:-idle}" \
    --argjson bg "${BG_TASKS:-0}" \
    --argjson sub "${SUB_RUN:-0}" \
    '{conversation_id:$cid, transcript_path:$tp, agent_state:$st, task_count:$bg, running_subagents:$sub}' \
    > "$TMP_STATE" 2>/dev/null && mv -f "$TMP_STATE" "$REXIAN_STATE_FILE" 2>/dev/null || rm -f "$TMP_STATE"
  if [ -n "${REXIAN_TTY:-}" ] && [ -w "$REXIAN_TTY" ]; then
    if [ "${STATE:-idle}" = "idle" ] && [ "${BG_TASKS:-0}" -eq 0 ] && [ "${SUB_RUN:-0}" -eq 0 ] && [ -n "${CONV_ID:-}" ]; then
      printf '\033]7501;state=done:app=agy\033\\' > "$REXIAN_TTY" 2>/dev/null || true
    else
      printf '\033]7501;state=working:app=agy\033\\' > "$REXIAN_TTY" 2>/dev/null || true
    fi
  fi
fi

SEGMENTS=()

add_segment() {
  local text="$1"
  [ -n "$text" ] || return 0
  SEGMENTS+=("$text")
}

# 1. model
if [ -n "$MODEL_NAME" ]; then
  CLEAN_MODEL="$MODEL_NAME"
  if [ -n "$EFFORT" ]; then
    CLEAN_MODEL="$(printf '%s' "$CLEAN_MODEL" | sed -E 's/[[:space:]]*\((Low|Medium|High|Max|XHigh)\)$//I')"
  fi
  if [ "$STATE" != "idle" ]; then
    add_segment "⠿ ${CLEAN_MODEL}"
  else
    add_segment "$CLEAN_MODEL"
  fi
fi

# 2. thinking / effort
if [ -n "$EFFORT" ] && [ "${EFFORT}" != "off" ]; then
  add_segment "$EFFORT"
fi

# 3. cwd (depth 2)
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
  add_segment "$DISP_CWD"
fi

# 4. git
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
  add_segment "$GIT_TEXT"
fi

# 5. context
PCT_INT="$(LC_NUMERIC=C awk -v p="${USED_PCT:-0}" 'BEGIN { printf "%d", (p < 0 ? 0 : p + 0.5) }')"
if [ -n "$CTX_WIN" ]; then
  add_segment "${PCT_INT}%/${CTX_WIN}"
else
  add_segment "${PCT_INT}%"
fi

# 6. gemini quota usage
add_segment "$QUOTA_STR"

# 7. running subagents / background tasks
if [ "${SUB_RUN:-0}" -gt 0 ]; then
  if [ "$SUB_RUN" -eq 1 ]; then
    add_segment "1 agent"
  else
    add_segment "${SUB_RUN} agents"
  fi
fi
if [ "${BG_TASKS:-0}" -gt 0 ]; then
  if [ "$BG_TASKS" -eq 1 ]; then
    add_segment "1 task"
  else
    add_segment "${BG_TASKS} tasks"
  fi
fi

COUNT="${#SEGMENTS[@]}"
[ "$COUNT" -gt 0 ] || exit 0

# Drop overflowing segments from the right and append +N counter on narrow terminals.
SEP_W="${#SEP}"
KEPT="$COUNT"
SHOW_COUNTER=0
while [ "$KEPT" -gt 1 ]; do
  TOTAL_W=0
  for ((i = 0; i < KEPT; i++)); do
    [ "$i" -gt 0 ] && TOTAL_W=$(( TOTAL_W + SEP_W ))
    TOTAL_W=$(( TOTAL_W + ${#SEGMENTS[i]} ))
  done
  if [ "$SHOW_COUNTER" -eq 1 ]; then
    DROPPED=$(( COUNT - KEPT ))
    COUNTER_TXT="+${DROPPED}"
    TOTAL_W=$(( TOTAL_W + SEP_W + ${#COUNTER_TXT} ))
  fi
  if [ "$TOTAL_W" -le "${COLS:-120}" ]; then
    break
  fi
  KEPT=$(( KEPT - 1 ))
  SHOW_COUNTER=1
done

RENDER_SEGMENTS=("${SEGMENTS[@]:0:KEPT}")
if [ "$SHOW_COUNTER" -eq 1 ]; then
  DROPPED=$(( COUNT - KEPT ))
  RENDER_SEGMENTS+=("+${DROPPED}")
fi

OUT="${RENDER_SEGMENTS[0]}"
for ((i = 1; i < ${#RENDER_SEGMENTS[@]}; i++)); do
  OUT+="${SEP}${RENDER_SEGMENTS[i]}"
done

printf '%s\n' "$OUT"
