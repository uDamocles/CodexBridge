#!/usr/bin/env bash
set -euo pipefail
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
repository_root="$(cd "${script_dir}/.." && pwd -P)"
version="$(awk '/^version:/ {print $2; exit}' "${repository_root}/frontend/pubspec.yaml")"
version="${version%%+*}"
# Production credentials stay outside the checkout. CI supplies the equivalent
# variables through encrypted secrets instead of generating a new key.
if [[ -z "${CODEX_BRIDGE_ANDROID_KEYSTORE:-}" && -z "${CODEX_BRIDGE_ANDROID_SIGNING_FILE:-}" ]]; then
  python3 "${script_dir}/create-android-signing.py"
fi
export CODEX_BRIDGE_PUBLIC_RELEASE=true
export CODEX_BRIDGE_WITHOUT_FIREBASE=true
export CODEX_BRIDGE_SYNC_KDRIVE=false
export CODEX_BRIDGE_APK_PATH="${CODEX_BRIDGE_APK_PATH:-${repository_root}/dist/public-assets/codex-bridge-${version}-android.apk}"
export CODEX_BRIDGE_RELEASE_DIR="${CODEX_BRIDGE_PUBLIC_OUTPUT:-${repository_root}/dist/public/v${version}}"
"${script_dir}/package-release.sh"
python3 "${script_dir}/validate-public-release.py" "$CODEX_BRIDGE_RELEASE_DIR"
python3 "${script_dir}/release-manifest.py" "$CODEX_BRIDGE_RELEASE_DIR"
