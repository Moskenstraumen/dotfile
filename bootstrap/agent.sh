#!/usr/bin/env bash
# Install the shared agent memory engine; runtime memory is never linked into git.
set -euo pipefail

DOTFILES_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
export DOTFILES_ROOT

# shellcheck source=bootstrap/common.sh
. "$DOTFILES_ROOT/bootstrap/common.sh"
# shellcheck source=bootstrap/manifest.sh
. "$DOTFILES_ROOT/bootstrap/manifest.sh"

if [ "$#" -gt 0 ]; then
	case "$1" in
		-h|--help|help) printf '%s\n' 'Usage: bash bootstrap/agent.sh'; exit 0 ;;
		*) die "unexpected argument: $1" ;;
	esac
fi

preflight_manifest ${MANIFEST_AGENT[@]+"${MANIFEST_AGENT[@]}"}
AGENT_ROOT="$HOME/.agent"
persist_root="$(detect_persist_root)"
if [ -n "$persist_root" ]; then
	mkdir -p "$persist_root/.agent"
	if [ ! -L "$AGENT_ROOT" ]; then
		if [ -e "$AGENT_ROOT" ]; then
			backup="${AGENT_ROOT}.backup.$(date +%Y%m%d%H%M%S)"
			mv "$AGENT_ROOT" "$backup"
			log "backed up $AGENT_ROOT -> $backup"
		fi
		ln -s "$persist_root/.agent" "$AGENT_ROOT"
		log "linked $AGENT_ROOT -> $persist_root/.agent"
	fi
fi

if [ ! -L "$AGENT_ROOT" ] || [ ! -d "$AGENT_ROOT" ]; then
	ensure_real_directory "$AGENT_ROOT"
fi
for dir in memory memory/global memory/projects memory/journal lib/memory bin; do
	ensure_real_directory "$AGENT_ROOT/$dir"
	chmod 700 "$AGENT_ROOT/$dir"
done
chmod 700 "$AGENT_ROOT" "$AGENT_ROOT/memory"
mkdir -p "$INSTALL_DIR"
log "linking shared memory engine into $AGENT_ROOT"
apply_manifest ${MANIFEST_AGENT[@]+"${MANIFEST_AGENT[@]}"}
