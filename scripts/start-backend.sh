#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=lib.sh
source "${script_dir}/lib.sh"
bridge_load_config
bridge_read_token

if [[ ! -x "$BRIDGE_BIN" ]]; then
  printf '%s\n' "Backend introuvable ou non exécutable : $BRIDGE_BIN" >&2
  printf '%s\n' "Relancez scripts/install.sh pour le construire." >&2
  exit 1
fi

mkdir -p "$BRIDGE_STATE_DIR" "$BRIDGE_LOG_DIR"
chmod 700 "$BRIDGE_STATE_DIR" "$BRIDGE_LOG_DIR"

if [[ "${1:-}" == "--foreground" ]]; then
  exec env \
    CODEX_BRIDGE_TOKEN="$BRIDGE_TOKEN" \
    CODEX_BRIDGE_CONFIG_DIR="$BRIDGE_CONFIG_DIR" \
    CODEX_BRIDGE_BROKER_ADDR="$BRIDGE_BROKER_ADDR" \
    CODEX_BRIDGE_CONTROL_ADDR="$BRIDGE_CONTROL_ADDR" \
    "$BRIDGE_BIN" broker
fi

if bridge_is_healthy; then
  running_pid="$(bridge_find_running_pid 2>/dev/null || true)"
  [[ -n "$running_pid" ]] && bridge_record_pid "$running_pid"
  printf 'Codex Bridge est déjà actif%s.\n' "${running_pid:+ (PID $running_pid)}"
  exit 0
fi

if bridge_has_systemd_service; then
  systemctl --user start codex-bridge.service
  for _ in $(seq 1 50); do
    if bridge_is_healthy; then
      printf '%s\n' "Codex Bridge démarré par systemd."
      printf '%s\n' "API des appareils : http://${BRIDGE_BROKER_ADDR}"
      printf '%s\n' "Journal : journalctl --user -u codex-bridge -f"
      exit 0
    fi
    sleep 0.1
  done
  printf '%s\n' "Le service systemd n’est pas devenu disponible." >&2
  printf '%s\n' "Consultez : journalctl --user -u codex-bridge -n 50" >&2
  exit 1
fi

if running_pid="$(bridge_find_running_pid 2>/dev/null)"; then
  printf '%s\n' "Le processus $running_pid existe mais son contrôle interne ne répond pas." >&2
  printf '%s\n' "Consultez $BRIDGE_LOG_FILE avant de l’arrêter." >&2
  exit 1
fi

nohup env \
  CODEX_BRIDGE_TOKEN="$BRIDGE_TOKEN" \
  CODEX_BRIDGE_CONFIG_DIR="$BRIDGE_CONFIG_DIR" \
  CODEX_BRIDGE_BROKER_ADDR="$BRIDGE_BROKER_ADDR" \
  CODEX_BRIDGE_CONTROL_ADDR="$BRIDGE_CONTROL_ADDR" \
  "$BRIDGE_BIN" broker </dev/null >>"$BRIDGE_LOG_FILE" 2>&1 &
broker_pid=$!
bridge_record_pid "$broker_pid"

for _ in $(seq 1 50); do
  if bridge_is_healthy; then
    printf '%s\n' "Codex Bridge démarré (PID $broker_pid)."
    printf '%s\n' "API des appareils : http://${BRIDGE_BROKER_ADDR}"
    printf '%s\n' "Journal : $BRIDGE_LOG_FILE"
    exit 0
  fi
  if ! kill -0 "$broker_pid" 2>/dev/null; then
    printf '%s\n' "Le backend s’est arrêté pendant son démarrage." >&2
    tail -n 20 "$BRIDGE_LOG_FILE" >&2 || true
    exit 1
  fi
  sleep 0.1
done

printf '%s\n' "Le backend n’est pas devenu disponible dans le délai prévu." >&2
printf '%s\n' "Vérifiez le port UDP WireGuard intégré et $BRIDGE_LOG_FILE." >&2
exit 1
