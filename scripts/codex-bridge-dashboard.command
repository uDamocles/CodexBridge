#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
if [[ -x "${script_dir}/codex-bridge" ]]; then
  bridge_command="${script_dir}/codex-bridge"
else
  bridge_command="$(cd "${script_dir}/.." && pwd -P)/codex-bridge"
fi

exec "$bridge_command" dashboard
