#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=lib.sh
source "${script_dir}/lib.sh"
bridge_load_config

if bridge_has_systemd_service && systemctl --user is-active --quiet codex-bridge.service; then
  systemctl --user stop codex-bridge.service
  rm -f "$BRIDGE_PID_FILE"
  printf '%s\n' "Codex Bridge arrêté par systemd."
  exit 0
fi

broker_pid="$(bridge_find_running_pid 2>/dev/null || true)"
if [[ -z "$broker_pid" ]]; then
  [[ -e "$BRIDGE_PID_FILE" ]] && rm -f "$BRIDGE_PID_FILE"
  printf '%s\n' "Codex Bridge est déjà arrêté."
  exit 0
fi

if ! bridge_pid_matches "$broker_pid"; then
  printf '%s\n' "Refus d’arrêter le PID $broker_pid : il ne correspond pas au broker configuré." >&2
  exit 1
fi

kill -TERM "$broker_pid"
for _ in $(seq 1 50); do
  if ! kill -0 "$broker_pid" 2>/dev/null; then
    rm -f "$BRIDGE_PID_FILE"
    printf '%s\n' "Codex Bridge arrêté (PID $broker_pid)."
    exit 0
  fi
  sleep 0.1
done

printf '%s\n' "Le broker n’a pas quitté après 5 secondes ; aucun SIGKILL n’a été envoyé." >&2
exit 1
