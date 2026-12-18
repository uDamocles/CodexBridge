#!/usr/bin/env bash
set -euo pipefail
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
repository_root="$(cd "${script_dir}/.." && pwd -P)"
cd "${repository_root}/frontend"
"${CODEX_BRIDGE_DART_BIN:-dart}" run tool/render_readme.dart
port="${CODEX_BRIDGE_README_PREVIEW_PORT:-8800}"
printf 'README : http://127.0.0.1:%s/preview.html?page=readme-en.html&device=desktop\n' "$port"
exec python3 -m http.server "$port" --bind 127.0.0.1 --directory build/web
