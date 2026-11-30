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

PI_HOME="$HOME/.pi"
PI_ROOT="$PI_HOME/agent"
persist_root="$(cd "$DOTFILES_ROOT/../.." 2>/dev/null && pwd -P || true)"
if [ "$(uname -s)" != Darwin ] && [ -n "$persist_root" ] && [ "$persist_root" != "$HOME" ] && [ -d "$persist_root/.pi" ] && [ ! -e "$PI_HOME" ] && [ ! -L "$PI_HOME" ]; then
	ln -s "$persist_root/.pi" "$PI_HOME"
	log "linked $PI_HOME -> $persist_root/.pi"
fi

preflight_manifest() {
	local entry source
	for entry in "$@"; do
		source="$DOTFILES_ROOT/${entry%%|*}"
		if [ ! -f "$source" ] || [ -L "$source" ]; then
			die "$source: not a regular file in the checkout; nothing was linked"
		fi
	done
}

preflight_manifest ${MANIFEST_PI[@]+"${MANIFEST_PI[@]}"}
if [ "$(uname -s)" = Darwin ]; then
	preflight_manifest ${MANIFEST_PI_LOCAL[@]+"${MANIFEST_PI_LOCAL[@]}"}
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

ensure_real_directory "$PI_ROOT"
chmod 700 "$PI_ROOT"
ensure_real_directory "$PI_ROOT/skills/rex"
ensure_real_directory "$PI_ROOT/skills/worklog/scripts"
if [ -L "$PI_ROOT/WORKLOG.md" ]; then
	rm -f "$PI_ROOT/WORKLOG.md"
fi

log "linking Pi config into $PI_ROOT"
apply_manifest ${MANIFEST_PI[@]+"${MANIFEST_PI[@]}"}
rm -rf "$PI_ROOT/skills/rex-pane"
if [ "$(uname -s)" = Darwin ]; then
	ensure_real_directory "$PI_ROOT/skills/rexian/scripts"
	apply_manifest ${MANIFEST_PI_LOCAL[@]+"${MANIFEST_PI_LOCAL[@]}"}
else
	rm -rf "$PI_ROOT/skills/rexian"
fi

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
