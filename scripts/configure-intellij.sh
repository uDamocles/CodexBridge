#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=lib.sh
source "${script_dir}/lib.sh"
bridge_load_config
bridge_read_token

if [[ ! -x "$BRIDGE_BIN" ]]; then
  printf '%s\n' "Bridge introuvable : $BRIDGE_BIN" >&2
  exit 1
fi
if [[ -z "$BRIDGE_REAL_CODEX_BIN" || ! -x "$BRIDGE_REAL_CODEX_BIN" ]]; then
  printf '%s\n' "Vrai binaire Codex introuvable : ${BRIDGE_REAL_CODEX_BIN:-non configuré}" >&2
  exit 1
fi
if [[ "$BRIDGE_REAL_CODEX_BIN" == "$BRIDGE_BIN" ]]; then
  printf '%s\n' "CODEX_REAL_BIN ne peut pas pointer vers le Bridge lui-même." >&2
  exit 1
fi

if [[ "$(bridge_platform)" == "Darwin" ]]; then
  launchctl setenv CODEX_REAL_BIN "$BRIDGE_REAL_CODEX_BIN"
  launchctl setenv CODEX_PATH "$BRIDGE_BIN"
  launchctl setenv CODEX_BRIDGE_TOKEN "$BRIDGE_TOKEN"
  launchctl setenv CODEX_BRIDGE_CONFIG_DIR "$BRIDGE_CONFIG_DIR"
  launchctl setenv CODEX_BRIDGE_BROKER_ADDR "$BRIDGE_BROKER_ADDR"
  launchctl setenv CODEX_BRIDGE_CONTROL_ADDR "$BRIDGE_CONTROL_ADDR"
  launchctl unsetenv CODEX_BRIDGE_CONFIG 2>/dev/null || true
  launchctl unsetenv CODEX_BRIDGE_CWD 2>/dev/null || true
  launchctl unsetenv CODEX_BRIDGE_ADDR 2>/dev/null || true
  launchctl unsetenv CODEX_BRIDGE_PROJECT_ID 2>/dev/null || true
  launchctl unsetenv CODEX_BRIDGE_PROJECT_NAME 2>/dev/null || true
  printf '%s\n' "IntelliJ utilisera désormais Codex Bridge."
  printf '%s\n' "Quittez complètement IntelliJ, puis relancez-le pour appliquer la configuration."
  exit 0
fi

if [[ "$(bridge_platform)" != "Linux" ]]; then
  printf '%s\n' "Système non pris en charge : $(bridge_platform)" >&2
  exit 1
fi

environment_dir="${XDG_CONFIG_HOME:-${HOME}/.config}/environment.d"
environment_file="${environment_dir}/90-codex-bridge.conf"
mkdir -p "$environment_dir"
chmod 700 "$environment_dir"

environment_escape() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  printf '"%s"' "$value"
}

temporary="${environment_file}.$$"
{
  printf 'CODEX_REAL_BIN=%s\n' "$(environment_escape "$BRIDGE_REAL_CODEX_BIN")"
  printf 'CODEX_PATH=%s\n' "$(environment_escape "$BRIDGE_BIN")"
  printf 'CODEX_BRIDGE_TOKEN=%s\n' "$(environment_escape "$BRIDGE_TOKEN")"
  printf 'CODEX_BRIDGE_CONFIG_DIR=%s\n' "$(environment_escape "$BRIDGE_CONFIG_DIR")"
  printf 'CODEX_BRIDGE_BROKER_ADDR=%s\n' "$(environment_escape "$BRIDGE_BROKER_ADDR")"
  printf 'CODEX_BRIDGE_CONTROL_ADDR=%s\n' "$(environment_escape "$BRIDGE_CONTROL_ADDR")"
} > "$temporary"
chmod 600 "$temporary"
mv -f "$temporary" "$environment_file"

if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
  systemctl --user set-environment \
    "CODEX_REAL_BIN=$BRIDGE_REAL_CODEX_BIN" \
    "CODEX_PATH=$BRIDGE_BIN" \
    "CODEX_BRIDGE_TOKEN=$BRIDGE_TOKEN" \
    "CODEX_BRIDGE_CONFIG_DIR=$BRIDGE_CONFIG_DIR" \
    "CODEX_BRIDGE_BROKER_ADDR=$BRIDGE_BROKER_ADDR" \
    "CODEX_BRIDGE_CONTROL_ADDR=$BRIDGE_CONTROL_ADDR"
  systemctl --user unset-environment \
    CODEX_BRIDGE_CONFIG CODEX_BRIDGE_CWD CODEX_BRIDGE_ADDR \
    CODEX_BRIDGE_PROJECT_ID CODEX_BRIDGE_PROJECT_NAME || true
fi

printf '%s\n' "Environnement IntelliJ écrit dans $environment_file."
printf '%s\n' "Fermez votre session Ubuntu, reconnectez-vous, puis relancez complètement IntelliJ."
