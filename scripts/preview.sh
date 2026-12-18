#!/usr/bin/env bash
set -euo pipefail
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
repository_root="$(cd "${script_dir}/.." && pwd -P)"
cd "${repository_root}/frontend"
"${CODEX_BRIDGE_FLUTTER_BIN:-flutter}" build web --target=lib/design_preview.dart --no-pub --no-web-resources-cdn
printf '\nAperçu : http://127.0.0.1:%s/preview.html\n' "${CODEX_BRIDGE_PREVIEW_PORT:-8799}"
exec python3 -m http.server "${CODEX_BRIDGE_PREVIEW_PORT:-8799}" --bind 127.0.0.1 --directory build/web
