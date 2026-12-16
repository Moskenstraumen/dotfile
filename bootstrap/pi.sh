#!/usr/bin/env bash
# Link Pi configuration and install declared packages on first use;
# credentials and permission rules stay local.
set -euo pipefail

DOTFILES_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
export DOTFILES_ROOT

# shellcheck source=bootstrap/common.sh
. "$DOTFILES_ROOT/bootstrap/common.sh"
# shellcheck source=bootstrap/manifest.sh
. "$DOTFILES_ROOT/bootstrap/manifest.sh"

if [ "${PI_CODING_AGENT_DIR+x}" = x ]; then
	warn 'ignoring inherited PI_CODING_AGENT_DIR; bootstrap uses ~/.pi/agent'
	unset PI_CODING_AGENT_DIR
fi

usage() {
	printf '%s\n' \
		'Usage: bash bootstrap/pi.sh' \
		'Links Pi configuration into ~/.pi/agent and installs declared packages if absent.'
}

if [ "$#" -gt 0 ]; then
	case "$1" in
		-h|--help|help) usage; exit 0 ;;
		*) usage >&2; die "unexpected argument: $1" ;;
	esac
fi

bash "$DOTFILES_ROOT/bootstrap/agent.sh"

PI_HOME="$HOME/.pi"
PI_ROOT="$PI_HOME/agent"
PI_SETTINGS_SRC="$DOTFILES_ROOT/agent/pi/settings.json"

persist_root="$(detect_persist_root)"
if [ -n "$persist_root" ] && [ ! -e "$PI_HOME" ] && [ ! -L "$PI_HOME" ]; then
	ln -s "$persist_root/.pi" "$PI_HOME"
	log "linked $PI_HOME -> $persist_root/.pi"
fi

preflight_manifest ${MANIFEST_PI[@]+"${MANIFEST_PI[@]}"}
if [ ! -f "$PI_SETTINGS_SRC" ] || [ -L "$PI_SETTINGS_SRC" ]; then
	die "$PI_SETTINGS_SRC: not a regular file in the checkout; nothing was linked"
fi

ensure_real_directory "$PI_ROOT"
chmod 700 "$PI_ROOT"
ensure_real_directory "$PI_ROOT/skills/worklog/scripts"
ensure_real_directory "$PI_ROOT/skills/rexian/scripts"
ensure_real_directory "$PI_ROOT/skills/memory"
ensure_real_directory "$PI_ROOT/skills/dream/scripts"

log "linking Pi config into $PI_ROOT"
apply_manifest ${MANIFEST_PI[@]+"${MANIFEST_PI[@]}"}
merge_memory_mcp "$PI_ROOT/mcp.json" pi

# Merge declarative settings into local ~/.pi/agent/settings.json while preserving
# runtime changelog keys that pi updates automatically on upgrade.
python3 - "$PI_SETTINGS_SRC" "$PI_ROOT/settings.json" <<'PY'
import json, os, sys

src_path, dst_path = sys.argv[1], sys.argv[2]
RUNTIME_KEYS = ("lastChangelogVersion", "extensionChangelogVersions")

with open(src_path, "r", encoding="utf-8") as fh:
    desired = json.load(fh)

existing = {}
if os.path.exists(dst_path):
    try:
        with open(dst_path, "r", encoding="utf-8") as fh:
            raw = fh.read().strip()
            if raw:
                parsed = json.loads(raw)
                if isinstance(parsed, dict):
                    existing = parsed
    except (OSError, json.JSONDecodeError):
        existing = {}

merged = dict(desired)
for key in RUNTIME_KEYS:
    if key in existing and key not in merged:
        merged[key] = existing[key]

if os.path.islink(dst_path):
    os.unlink(dst_path)

tmp = dst_path + ".tmp"
with open(tmp, "w", encoding="utf-8") as fh:
    json.dump(merged, fh, indent=2)
    fh.write("\n")
os.replace(tmp, dst_path)
PY

if have pi && [ ! -d "$PI_ROOT/npm/node_modules" ]; then
	log "installing declared Pi packages in $PI_ROOT"
	pi update --extensions --no-approve ||
		warn "could not install Pi packages in $PI_ROOT; retry when online"
elif ! have pi; then
	warn 'pi CLI is unavailable; run setup.sh to install it'
fi

if [ ! -f "$PI_ROOT/auth.json" ]; then
	log "no Pi credentials yet; open pi and use /login, or add gateway keys to $PI_ROOT/auth.json"
fi
