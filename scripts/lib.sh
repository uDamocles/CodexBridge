#!/usr/bin/env bash

# Shared runtime helpers for the Codex Bridge management scripts.

bridge_script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

bridge_platform() {
  uname -s
}

bridge_load_config() {
  local config_home="${XDG_CONFIG_HOME:-${HOME}/.config}"
  BRIDGE_CONFIG_DIR="${CODEX_BRIDGE_CONFIG_DIR:-${config_home}/codex-bridge}"
  BRIDGE_INSTALL_CONFIG="${CODEX_BRIDGE_INSTALL_CONFIG:-${BRIDGE_CONFIG_DIR}/install.conf}"

  if [[ -r "$BRIDGE_INSTALL_CONFIG" ]]; then
    # shellcheck source=/dev/null
    source "$BRIDGE_INSTALL_CONFIG"
  fi

  local repository_binary="$(cd "${bridge_script_dir}/.." && pwd -P)/backend/codex-mobile-bridge"
  local installed_binary="${bridge_script_dir}/codex-mobile-bridge"
  local binary_default="$repository_binary"
  [[ -x "$installed_binary" ]] && binary_default="$installed_binary"

  BRIDGE_BIN="${CODEX_BRIDGE_BIN:-${BRIDGE_BIN:-$binary_default}}"
  BRIDGE_TOKEN_FILE="${CODEX_BRIDGE_TOKEN_FILE:-${TOKEN_FILE:-${BRIDGE_CONFIG_DIR}/bridge.token}}"
  BRIDGE_BROKER_ADDR="${CODEX_BRIDGE_BROKER_ADDR:-${BROKER_ADDR:-10.14.0.1:8787}}"
  BRIDGE_CONTROL_ADDR="${CODEX_BRIDGE_CONTROL_ADDR:-${CONTROL_ADDR:-127.0.0.1:8786}}"
  BRIDGE_REAL_CODEX_BIN="${CODEX_BRIDGE_REAL_CODEX_BIN:-${REAL_CODEX_BIN:-${CODEX_REAL_BIN:-}}}"

  if [[ "$(bridge_platform)" == "Darwin" ]]; then
    BRIDGE_STATE_DIR="${CODEX_BRIDGE_STATE_DIR:-${HOME}/Library/Application Support/Codex Bridge}"
    BRIDGE_LOG_DIR="${CODEX_BRIDGE_LOG_DIR:-${HOME}/Library/Logs/CodexBridge}"
  else
    local state_home="${XDG_STATE_HOME:-${HOME}/.local/state}"
    BRIDGE_STATE_DIR="${CODEX_BRIDGE_STATE_DIR:-${state_home}/codex-bridge}"
    BRIDGE_LOG_DIR="${CODEX_BRIDGE_LOG_DIR:-${BRIDGE_STATE_DIR}}"
  fi
  BRIDGE_PID_FILE="${BRIDGE_STATE_DIR}/broker.pid"
  BRIDGE_LOG_FILE="${BRIDGE_LOG_DIR}/broker.log"
}

bridge_read_token() {
  if [[ ! -r "$BRIDGE_TOKEN_FILE" ]]; then
    printf '%s\n' "Jeton introuvable : $BRIDGE_TOKEN_FILE" >&2
    printf '%s\n' "Relancez scripts/install.sh pour terminer la configuration." >&2
    return 1
  fi
  BRIDGE_TOKEN="$(tr -d '\r\n' < "$BRIDGE_TOKEN_FILE")"
  if (( ${#BRIDGE_TOKEN} < 32 )); then
    printf '%s\n' "Le jeton de $BRIDGE_TOKEN_FILE doit contenir au moins 32 caractères." >&2
    return 1
  fi
}

bridge_health_url() {
  printf 'http://%s/internal/healthz\n' "$BRIDGE_CONTROL_ADDR"
}

bridge_curl() {
  local curl_bin
  curl_bin="$(command -v curl 2>/dev/null || true)"
  if [[ -z "$curl_bin" ]]; then
    printf '%s\n' "curl est requis pour contrôler Codex Bridge." >&2
    return 1
  fi
  "$curl_bin" "$@"
}

bridge_is_healthy() {
  bridge_curl --silent --fail --max-time 2 \
    --header "Authorization: Bearer ${BRIDGE_TOKEN}" \
    "$(bridge_health_url)" >/dev/null 2>&1
}

bridge_health_json() {
  bridge_curl --silent --fail --max-time 2 \
    --header "Authorization: Bearer ${BRIDGE_TOKEN}" \
    "$(bridge_health_url)"
}

bridge_pid_matches() {
  local pid="$1"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  kill -0 "$pid" 2>/dev/null || return 1
  local command_line binary_name
  command_line="$(ps -p "$pid" -o command= 2>/dev/null)" || return 1
  binary_name="$(basename "$BRIDGE_BIN")"
  [[ "$command_line" == "${BRIDGE_BIN} broker" || "$command_line" == *"/${binary_name} broker"* ]]
}

bridge_record_pid() {
  local pid="$1"
  mkdir -p "$BRIDGE_STATE_DIR"
  chmod 700 "$BRIDGE_STATE_DIR"
  local temporary="${BRIDGE_PID_FILE}.$$"
  printf '%s\n' "$pid" > "$temporary"
  chmod 600 "$temporary"
  mv -f "$temporary" "$BRIDGE_PID_FILE"
}

bridge_find_running_pid() {
  if [[ -r "$BRIDGE_PID_FILE" ]]; then
    local recorded
    recorded="$(tr -d '\r\n' < "$BRIDGE_PID_FILE")"
    if bridge_pid_matches "$recorded"; then
      printf '%s\n' "$recorded"
      return 0
    fi
  fi

  local lsof_bin control_host control_port pid
  lsof_bin="$(command -v lsof 2>/dev/null || true)"
  [[ -n "$lsof_bin" ]] || return 1
  control_host="${BRIDGE_CONTROL_ADDR%:*}"
  control_port="${BRIDGE_CONTROL_ADDR##*:}"
  while IFS= read -r pid; do
    if bridge_pid_matches "$pid"; then
      printf '%s\n' "$pid"
      return 0
    fi
  done < <("$lsof_bin" -nP -t -iTCP@"${control_host}":"${control_port}" -sTCP:LISTEN 2>/dev/null || true)
  return 1
}

bridge_has_host_address() {
  local address="$1"
  [[ "$address" == "127.0.0.1" || "$address" == "::1" ]] && return 0
  if command -v ip >/dev/null 2>&1; then
    ip -o addr show 2>/dev/null | grep -Fq " ${address}/"
    return
  fi
  if command -v ifconfig >/dev/null 2>&1; then
    ifconfig 2>/dev/null | grep -Fq "inet ${address} "
    return
  fi
  return 1
}

bridge_systemd_unit() {
  printf '%s/codex-bridge.service\n' "${XDG_CONFIG_HOME:-${HOME}/.config}/systemd/user"
}

bridge_has_systemd_service() {
  [[ "$(bridge_platform)" == "Linux" ]] || return 1
  command -v systemctl >/dev/null 2>&1 || return 1
  [[ -f "$(bridge_systemd_unit)" ]]
}
