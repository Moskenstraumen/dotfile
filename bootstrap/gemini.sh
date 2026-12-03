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

GEMINI_ROOT="$HOME/.gemini"
AGY_CLI_ROOT="$GEMINI_ROOT/antigravity-cli"
GEMINI_CONFIG_ROOT="$GEMINI_ROOT/config"

preflight_manifest() {
	local entry source
	for entry in "$@"; do
		source="$DOTFILES_ROOT/${entry%%|*}"
		if [ ! -f "$source" ] || [ -L "$source" ]; then
			die "$source: not a regular file in the checkout; nothing was linked"
		fi
	done
}

preflight_manifest ${MANIFEST_GEMINI[@]+"${MANIFEST_GEMINI[@]}"}

persist_root="$(cd "$DOTFILES_ROOT/../.." 2>/dev/null && pwd -P || true)"
if [ "$(uname -s)" != Darwin ] && [ -n "$persist_root" ] && [ "$persist_root" != "$HOME" ] && [ -d "$persist_root/.pi" ]; then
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

ensure_real_directory() {
	local dir="$1" backup
	if [ -L "$dir" ] || { [ -e "$dir" ] && [ ! -d "$dir" ]; }; then
		backup="${dir}.backup.$(date +%Y%m%d%H%M%S)"
		mv "$dir" "$backup"
		log "backed up $dir -> $backup"
	fi
	mkdir -p "$dir"
}

if [ ! -L "$GEMINI_ROOT" ] || [ ! -d "$GEMINI_ROOT" ]; then
	ensure_real_directory "$GEMINI_ROOT"
fi
ensure_real_directory "$AGY_CLI_ROOT"
ensure_real_directory "$GEMINI_CONFIG_ROOT"
ensure_real_directory "$GEMINI_CONFIG_ROOT/skills/worklog/scripts"

log "linking Gemini / Antigravity CLI config into $GEMINI_ROOT"
apply_manifest ${MANIFEST_GEMINI[@]+"${MANIFEST_GEMINI[@]}"}

# Merge block-subagent into local hooks.json without overwriting host-specific Orca hooks.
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
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
    fh.write("\n")
os.replace(tmp, path)
PY

if ! have agy; then
	warn 'agy CLI is unavailable; run setup.sh on macOS to install antigravity-cli'
elif [ ! -f "$AGY_CLI_ROOT/jetski_state.pbtxt" ]; then
	log "no Antigravity CLI login state yet; run agy to authenticate"
fi
