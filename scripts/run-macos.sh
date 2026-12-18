#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
repository_root="$(cd "${script_dir}/.." && pwd -P)"
source "${script_dir}/lib.sh"
bridge_load_config
bridge_read_token

if ! bridge_is_healthy; then
  "${repository_root}/codex-bridge" start
fi

# Inject local credentials at launch time. Never place them in Dart defines,
# source files, command-line arguments or a distributable application bundle.
if [[ -z "${CODEX_BRIDGE_DESKTOP_CONFIG_JSON:-}" && -z "${CODEX_BRIDGE_DESKTOP_CONFIG:-}" ]]; then
  CODEX_BRIDGE_DESKTOP_CONFIG_JSON="$(
    BRIDGE_DESKTOP_TOKEN="$BRIDGE_TOKEN" BRIDGE_DESKTOP_ADDR="$BRIDGE_CONTROL_ADDR" python3 - <<'PY'
import json, os
print(json.dumps({
    'id': 'local-desktop',
    'name': 'Bridge local',
    'baseUrl': 'http://' + os.environ['BRIDGE_DESKTOP_ADDR'],
    'token': os.environ['BRIDGE_DESKTOP_TOKEN'],
    'schemaVersion': 3,
    'wireGuardEnabled': False,
}))
PY
  )"
  export CODEX_BRIDGE_DESKTOP_CONFIG_JSON
fi

cd "${repository_root}/frontend"
exec "${CODEX_BRIDGE_FLUTTER_BIN:-flutter}" run -d macos "$@"
