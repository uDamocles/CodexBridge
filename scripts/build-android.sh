#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
repository_root="$(cd "${script_dir}/.." && pwd -P)"
if [[ "${CODEX_BRIDGE_PUBLIC_RELEASE:-false}" == "true" && "${CODEX_BRIDGE_PUBLIC_STAGED:-false}" != "true" ]]; then
  exec python3 "${script_dir}/build-public-android.py" "$@"
fi
config_file="${CODEX_BRIDGE_BUILD_CONFIG:-${repository_root}/config/local.json}"
flutter_bin="${CODEX_BRIDGE_FLUTTER_BIN:-flutter}"
defines=()
if [[ "${CODEX_BRIDGE_WITHOUT_FIREBASE:-false}" == "true" ]]; then
  printf '%s\n' 'Construction sans Firebase : le direct reste disponible.'
elif [[ -f "$config_file" ]]; then
  python3 "${script_dir}/validate-build-config.py" "$config_file"
  defines+=("--dart-define-from-file=$config_file")
fi

# Explicit environment settings take precedence over the local file.
if [[ "${CODEX_BRIDGE_WITHOUT_FIREBASE:-false}" != "true" ]]; then
  count=0
  names=(CODEX_BRIDGE_FIREBASE_API_KEY CODEX_BRIDGE_FIREBASE_APP_ID CODEX_BRIDGE_FIREBASE_SENDER_ID CODEX_BRIDGE_FIREBASE_PROJECT_ID)
  for name in "${names[@]}"; do
    value="${!name:-}"
    if [[ -n "$value" ]]; then
      count=$((count + 1))
      defines+=("--dart-define=$name=$value")
    fi
  done
  if (( count != 0 && count != 4 )); then
    printf '%s\n' 'Définissez ensemble les quatre variables CODEX_BRIDGE_FIREBASE_*.' >&2
    exit 1
  fi
fi
cd "${repository_root}/frontend"
exec "$flutter_bin" build apk "${defines[@]}" "$@"
