#!/usr/bin/env bash
set -euo pipefail
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
repository_root="$(cd "${script_dir}/.." && pwd -P)"
target="${1:?Use linux or macos}"
case "$target" in linux|macos) ;; *) printf 'Unsupported desktop target\n' >&2; exit 1 ;; esac
cd "${repository_root}/frontend"
"${CODEX_BRIDGE_FLUTTER_BIN:-flutter}" build "$target" --release --no-pub
exec python3 "${script_dir}/package-desktop.py" "$target" --output "${CODEX_BRIDGE_DESKTOP_OUTPUT:-${repository_root}/dist/desktop}"
