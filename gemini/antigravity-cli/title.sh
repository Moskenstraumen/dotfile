#!/usr/bin/env bash
# Compact terminal window title for Rex tabs: directory name only (Rex renders status natively).
set -euo pipefail

CWD="$(jq -r '.workspace.current_dir // .cwd // ""' 2>/dev/null || true)"

if [ -z "$CWD" ]; then
  printf 'agy\n'
elif [ "$CWD" = "$HOME" ]; then
  printf '~\n'
elif [ "$CWD" = "/" ]; then
  printf '/\n'
else
  printf '%s\n' "$(basename "$CWD")"
fi
