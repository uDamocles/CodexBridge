#!/usr/bin/env bash
set -euo pipefail
[[ -n "${MAC_CERTIFICATE_BASE64:-}" ]] || { printf 'No Apple identity configured; building a ZIP without Developer ID.\n'; exit 0; }
[[ "${GITHUB_ACTIONS:-}" == "true" && -n "${RUNNER_TEMP:-}" ]] || { printf 'This helper is restricted to ephemeral CI runners.\n' >&2; exit 1; }
: "${MAC_CERTIFICATE_PASSWORD:?Missing certificate password}"
: "${MAC_DEVELOPER_ID:?Missing Developer ID identity}"
: "${MAC_APPLE_ID:?Missing notary account}"
: "${MAC_APP_PASSWORD:?Missing notary app password}"
: "${MAC_TEAM_ID:?Missing Apple team}"
umask 077
certificate="${RUNNER_TEMP}/bridge-release.p12"
keychain="${RUNNER_TEMP}/bridge-release.keychain-db"
export BRIDGE_RELEASE_CERTIFICATE="$certificate"
python3 - <<'PY'
import base64,os
from pathlib import Path
Path(os.environ['BRIDGE_RELEASE_CERTIFICATE']).write_bytes(base64.b64decode(os.environ['MAC_CERTIFICATE_BASE64'],validate=True))
PY
password="$(openssl rand -hex 32)"
security create-keychain -p "$password" "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$certificate" -P "$MAC_CERTIFICATE_PASSWORD" -A -t cert -f pkcs12 -k "$keychain" >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
# This process runs only in an ephemeral runner, never on a developer's Mac.
security list-keychains -d user -s "$keychain" "${HOME}/Library/Keychains/login.keychain-db"
xcrun notarytool store-credentials bridge-release --keychain "$keychain" --apple-id "$MAC_APPLE_ID" --password "$MAC_APP_PASSWORD" --team-id "$MAC_TEAM_ID" >/dev/null
printf 'CODEX_BRIDGE_MAC_SIGN_IDENTITY=%s\nCODEX_BRIDGE_MAC_NOTARY_PROFILE=bridge-release\nCODEX_BRIDGE_MAC_KEYCHAIN=%s\n' "$MAC_DEVELOPER_ID" "$keychain" >> "$GITHUB_ENV"
rm -f -- "$certificate"
