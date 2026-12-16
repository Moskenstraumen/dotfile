#!/usr/bin/env bash
# Link Gemini / Antigravity CLI declarative configuration into ~/.gemini;
# credentials, conversations, logs, and machine-local project state stay local.
set -euo pipefail

DOTFILES_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
export DOTFILES_ROOT

# shellcheck source=bootstrap/common.sh
. "$DOTFILES_ROOT/bootstrap/common.sh"
# shellcheck source=bootstrap/manifest.sh
. "$DOTFILES_ROOT/bootstrap/manifest.sh"

usage() {
	printf '%s\n' \
		'Usage: bash bootstrap/gemini.sh' \
		'Links Gemini / Antigravity CLI configuration into ~/.gemini.'
}

if [ "$#" -gt 0 ]; then
	case "$1" in
		-h|--help|help) usage; exit 0 ;;
		*) usage >&2; die "unexpected argument: $1" ;;
	esac
fi

bash "$DOTFILES_ROOT/bootstrap/agent.sh"

GEMINI_ROOT="$HOME/.gemini"
AGY_CLI_ROOT="$GEMINI_ROOT/antigravity-cli"
GEMINI_CONFIG_ROOT="$GEMINI_ROOT/config"

preflight_manifest ${MANIFEST_GEMINI[@]+"${MANIFEST_GEMINI[@]}"}

persist_root="$(detect_persist_root)"
if [ -n "$persist_root" ]; then
	mkdir -p "$persist_root/.gemini"
	if [ ! -L "$GEMINI_ROOT" ]; then
		if [ -e "$GEMINI_ROOT" ]; then
			backup="${GEMINI_ROOT}.backup.$(date +%Y%m%d%H%M%S)"
			mv "$GEMINI_ROOT" "$backup"
			log "backed up $GEMINI_ROOT -> $backup"
		fi
		ln -s "$persist_root/.gemini" "$GEMINI_ROOT"
		log "linked $GEMINI_ROOT -> $persist_root/.gemini"
	fi
	if [ -x "$persist_root/.gemini/bin/agy" ]; then
		mkdir -p "$INSTALL_DIR"
		ln -sfn "$persist_root/.gemini/bin/agy" "$INSTALL_DIR/agy"
	fi
fi

if [ ! -L "$GEMINI_ROOT" ] || [ ! -d "$GEMINI_ROOT" ]; then
	ensure_real_directory "$GEMINI_ROOT"
fi
ensure_real_directory "$AGY_CLI_ROOT"
ensure_real_directory "$GEMINI_CONFIG_ROOT"
ensure_real_directory "$GEMINI_CONFIG_ROOT/skills/worklog/scripts"
ensure_real_directory "$GEMINI_CONFIG_ROOT/skills/rexian/scripts"
ensure_real_directory "$GEMINI_CONFIG_ROOT/skills/memory"
ensure_real_directory "$GEMINI_CONFIG_ROOT/skills/dream/scripts"
# Remove obsolete managed memory-script symlinks; leave any real local files alone.
for stale in "$GEMINI_CONFIG_ROOT/skills/memory/scripts/"*; do
	if [ -L "$stale" ]; then rm "$stale"; fi
done
if [ -d "$GEMINI_CONFIG_ROOT/skills/memory/scripts" ]; then
	rmdir "$GEMINI_CONFIG_ROOT/skills/memory/scripts" 2>/dev/null || true
fi

log "linking Gemini / Antigravity CLI config into $GEMINI_ROOT"
apply_manifest ${MANIFEST_GEMINI[@]+"${MANIFEST_GEMINI[@]}"}
merge_memory_mcp "$GEMINI_CONFIG_ROOT/mcp_config.json" agy

# Merge our named hooks without overwriting other local hooks.
python3 - "$GEMINI_CONFIG_ROOT/hooks.json" <<'PY'
import json, os, sys
path = sys.argv[1]
data = {}
if os.path.exists(path):
    with open(path, "r", encoding="utf-8") as fh:
        raw = fh.read().strip()
        if raw:
            data = json.loads(raw)
data["block-subagent"] = {
    "enabled": True,
    "PreToolUse": [
        {
            "matcher": "invoke_subagent|define_subagent",
            "hooks": [
                {
                    "type": "command",
                    "command": "python3 ~/.gemini/config/block-subagent.py",
                    "timeout": 10,
                }
            ],
        }
    ],
}
data["inject-memory"] = {
    "enabled": True,
    "SessionStart": [
        {
            "type": "command",
            "command": "python3 ~/.gemini/config/inject-memory.py",
            "timeout": 10,
        }
    ],
}
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
    fh.write("\n")
os.replace(tmp, path)
PY

if [ "$(uname -s)" = "Linux" ] && [ -d "/data/projects" ] && [ ! -d "/mnt/cpfs/xuyucheng-fileset" ]; then
	SYSTEMD_USER_DIR="$HOME/.config/systemd/user"
	ensure_real_directory "$SYSTEMD_USER_DIR"
	for unit in rex-ops-dream.service rex-ops-dream.timer rex-ops-worklog.service rex-ops-worklog.timer; do
		link_managed_path "$DOTFILES_ROOT/agent/gemini/systemd/$unit" "$SYSTEMD_USER_DIR/$unit"
	done
	if have systemctl; then
		case "$(systemctl --user is-system-running 2>/dev/null || true)" in
			running|degraded)
				systemctl --user daemon-reload
				systemctl --user enable --now rex-ops-dream.timer rex-ops-worklog.timer
				log "enabled stepmind systemd user timers: rex-ops-dream.timer, rex-ops-worklog.timer"
				;;
			*)
				warn "systemd --user is not active; timers linked in $SYSTEMD_USER_DIR but not enabled"
				;;
		esac
	fi
fi

if ! have agy; then
	warn 'agy CLI is unavailable; run setup.sh on macOS to install antigravity-cli'
elif [ ! -f "$AGY_CLI_ROOT/jetski_state.pbtxt" ]; then
	log "no Antigravity CLI login state yet; run agy to authenticate"
fi
