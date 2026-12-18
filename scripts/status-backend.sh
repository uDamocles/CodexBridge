#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=lib.sh
source "${script_dir}/lib.sh"
bridge_load_config
bridge_read_token

broker_pid="$(bridge_find_running_pid 2>/dev/null || true)"
if bridge_is_healthy; then
  status_json="$(bridge_health_json)"
  printf 'Codex Bridge : actif%s\n' "${broker_pid:+ (PID $broker_pid)}"
  printf '%s\n' "API des appareils : http://${BRIDGE_BROKER_ADDR}"
	CODEX_BRIDGE_CONFIG_DIR="$BRIDGE_CONFIG_DIR" "$BRIDGE_BIN" phone server
  printf '%s\n' "État : $status_json"
  exit 0
fi

if bridge_has_systemd_service && systemctl --user is-failed --quiet codex-bridge.service; then
  printf '%s\n' "Codex Bridge : service systemd en échec" >&2
  printf '%s\n' "Diagnostic : journalctl --user -u codex-bridge -n 50" >&2
  exit 2
fi

if [[ -n "$broker_pid" ]]; then
  printf '%s\n' "Codex Bridge : processus présent mais API interne indisponible (PID $broker_pid)"
  exit 2
fi

printf '%s\n' "Codex Bridge : arrêté"
exit 1
