#!/usr/bin/env bash
# Ensure userspace tailscaled and the unified Orca mesh TCP forwarder are running.
# Reads peer definitions from ~/.config/orca/peers.conf and forwards every peer
# except the current host in a single ts-tcp-forward.py process.
set -euo pipefail

BIN_DIR="$HOME/.local/bin"
STATE_DIR="$HOME/.local/state/tailscale"
PEERS_FILE="${ORCA_PEERS_FILE:-$HOME/.config/orca/peers.conf}"

TAILSCALED_BIN="${BIN_DIR}/tailscaled"
TAILSCALE_BIN="${BIN_DIR}/tailscale"
FORWARDER_BIN="${BIN_DIR}/ts-tcp-forward.py"

TS_SOCK="${STATE_DIR}/tailscaled.sock"
TS_LOG="${STATE_DIR}/tailscaled.log"
FWD_LOG="${STATE_DIR}/orca-mesh-forward.log"

# Keep tailscaled.state on persistent storage when available (so node identity and
# Tailscale IP survive container rebuilds, and atomic renames stay on persistent FS),
# while keeping tailscaled.sock and logs on fast local rootfs.
resolve_persist_root() {
  if [[ -n "${DOTFILES_PERSIST_ROOT:-}" && -d "${DOTFILES_PERSIST_ROOT}" && "${DOTFILES_PERSIST_ROOT}" != "$HOME" ]]; then
    printf '%s\n' "${DOTFILES_PERSIST_ROOT}"
    return 0
  fi
  local script_real repo_root candidate
  script_real="$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || printf '%s' "${BASH_SOURCE[0]}")"
  repo_root="$(cd "$(dirname "${script_real}")/.." 2>/dev/null && pwd -P || true)"
  candidate="$(cd "${repo_root}/../.." 2>/dev/null && pwd -P || true)"
  if [[ -n "${candidate}" && "${candidate}" != "$HOME" ]] && { [[ -d "${candidate}/.tailscale" ]] || [[ -d "${candidate}/.pi" ]]; }; then
    printf '%s\n' "${candidate}"
  fi
}

PERSIST_ROOT="$(resolve_persist_root)"
if [[ -n "${PERSIST_ROOT}" && -d "${PERSIST_ROOT}/.tailscale" ]]; then
  TS_STATE="${PERSIST_ROOT}/.tailscale/tailscaled.state"
else
  TS_STATE="${STATE_DIR}/tailscaled.state"
fi

SOCKS_HOST="127.0.0.1"
SOCKS_PORT="1055"
LISTEN_HOST="127.0.0.1"

SELF_NAME=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --self) SELF_NAME="${2:?missing value for --self}"; shift 2 ;;
    *) echo "Usage: $0 [--self <peer-name>]" >&2; exit 1 ;;
  esac
done

mkdir -p "${STATE_DIR}"

port_listening() {
  local port="$1"
  ss -tln 2>/dev/null | awk '{print $4}' | grep -qx "${LISTEN_HOST}:${port}"
}

wait_for_port() {
  local port="$1"
  local attempts="${2:-50}"
  local i
  for ((i = 0; i < attempts; i++)); do
    if port_listening "${port}"; then
      return 0
    fi
    sleep 0.1
  done
  return 1
}

CLEAN_ENV=(
  env
  -u GODEBUG
  -u http_proxy -u https_proxy
  -u HTTP_PROXY -u HTTPS_PROXY
  -u all_proxy -u ALL_PROXY
  -u no_proxy -u NO_PROXY
)

# 1. Ensure userspace tailscaled is running with SOCKS5 on 127.0.0.1:1055.
ts_pid="$(pgrep -u "$(id -u)" -f "^${TAILSCALED_BIN} .*--socket=${TS_SOCK}" | head -n 1 || true)"
if [[ -z "${ts_pid}" ]] || ! port_listening "${SOCKS_PORT}"; then
  setsid "${CLEAN_ENV[@]}" \
    "${TAILSCALED_BIN}" \
    --tun=userspace-networking \
    --state="${TS_STATE}" \
    --socket="${TS_SOCK}" \
    --socks5-server="${SOCKS_HOST}:${SOCKS_PORT}" \
    >>"${TS_LOG}" 2>&1 </dev/null &

  if ! wait_for_port "${SOCKS_PORT}" 100 || [[ ! -S "${TS_SOCK}" ]]; then
    echo "ERROR: tailscaled failed to listen on ${SOCKS_HOST}:${SOCKS_PORT}" >&2
    exit 1
  fi
  ts_pid="$(pgrep -u "$(id -u)" -f "^${TAILSCALED_BIN} .*--socket=${TS_SOCK}" | head -n 1 || true)"
  echo "started tailscaled (pid=${ts_pid})"
else
  echo "tailscaled already running (pid=${ts_pid})"
fi

# 2. Resolve self Tailscale IP and collect peer forward specs from peers.conf.
if [[ ! -r "${PEERS_FILE}" ]]; then
  echo "ERROR: peers file not found: ${PEERS_FILE}" >&2
  exit 1
fi

self_ip=""
for _ in $(seq 1 50); do
  self_ip="$("${CLEAN_ENV[@]}" "${TAILSCALE_BIN}" --socket="${TS_SOCK}" ip -4 2>/dev/null | head -n 1 || true)"
  [[ -n "${self_ip}" ]] && break
  sleep 0.2
done
if [[ -z "${self_ip}" && -z "${SELF_NAME}" ]]; then
  echo "ERROR: could not determine self Tailscale IPv4; pass --self <name> or bring tailscale up" >&2
  exit 1
fi

forward_args=()
listen_ports=()
while read -r peer_name peer_ip peer_port local_port _rest; do
  [[ -z "${peer_name}" || "${peer_name}" == \#* ]] && continue
  if [[ -n "${SELF_NAME}" && "${peer_name}" == "${SELF_NAME}" ]]; then
    continue
  fi
  if [[ -n "${self_ip}" && "${peer_ip}" == "${self_ip}" ]]; then
    continue
  fi
  forward_args+=(--forward "${local_port}:${peer_ip}:${peer_port}")
  listen_ports+=("${local_port}")
done < "${PEERS_FILE}"

if [[ "${#forward_args[@]}" -eq 0 ]]; then
  echo "no remote peers to forward"
  exit 0
fi

# 3. Ensure a single ts-tcp-forward.py process serves the exact desired forward set.
desired_cmd="python3 ${FORWARDER_BIN} --listen-host ${LISTEN_HOST} --socks-host ${SOCKS_HOST} --socks-port ${SOCKS_PORT} ${forward_args[*]}"
existing_pids=()
while IFS= read -r pid; do
  [[ -n "${pid}" ]] && existing_pids+=("${pid}")
done < <(pgrep -u "$(id -u)" -f "^python3 ${FORWARDER_BIN} " || true)

all_ports_up=1
for p in "${listen_ports[@]}"; do
  if ! port_listening "${p}"; then
    all_ports_up=0
    break
  fi
done

if [[ "${#existing_pids[@]}" -eq 1 && "${all_ports_up}" -eq 1 ]]; then
  current_cmd="$(ps -o args= -p "${existing_pids[0]}" 2>/dev/null | sed 's/[[:space:]]*$//' || true)"
  if [[ "${current_cmd}" == "${desired_cmd}" ]]; then
    echo "ts-tcp-forward.py already running (pid=${existing_pids[0]}, ports=${listen_ports[*]})"
    exit 0
  fi
fi

# Replace any stale or split forwarder processes cleanly.
if [[ "${#existing_pids[@]}" -gt 0 ]]; then
  kill "${existing_pids[@]}" 2>/dev/null || true
  for _ in $(seq 1 30); do
    still_alive=0
    for pid in "${existing_pids[@]}"; do
      if kill -0 "${pid}" 2>/dev/null; then
        still_alive=1
        break
      fi
    done
    [[ "${still_alive}" -eq 0 ]] && break
    sleep 0.1
  done
  for pid in "${existing_pids[@]}"; do
    kill -9 "${pid}" 2>/dev/null || true
  done
fi

setsid "${CLEAN_ENV[@]}" \
  python3 "${FORWARDER_BIN}" \
  --listen-host "${LISTEN_HOST}" \
  --socks-host "${SOCKS_HOST}" \
  --socks-port "${SOCKS_PORT}" \
  "${forward_args[@]}" \
  >>"${FWD_LOG}" 2>&1 </dev/null &

for p in "${listen_ports[@]}"; do
  if ! wait_for_port "${p}" 50; then
    echo "ERROR: ts-tcp-forward.py failed to listen on ${LISTEN_HOST}:${p}" >&2
    exit 1
  fi
done

fwd_pid="$(pgrep -u "$(id -u)" -f "^python3 ${FORWARDER_BIN} " | head -n 1 || true)"
echo "started ts-tcp-forward.py (pid=${fwd_pid}, ports=${listen_ports[*]})"
