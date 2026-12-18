#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
repository_root="$(cd "${script_dir}/.." && pwd -P)"
release_dir="${CODEX_BRIDGE_RELEASE_DIR:-${repository_root}/release}"
kdrive_release_dir="${CODEX_BRIDGE_KDRIVE_DIR:-}"
sync_kdrive="${CODEX_BRIDGE_SYNC_KDRIVE:-false}"
build_apk="${CODEX_BRIDGE_BUILD_APK:-true}"
go_bin="${CODEX_BRIDGE_GO_BIN:-$(command -v go 2>/dev/null || true)}"
flutter_bin="${CODEX_BRIDGE_FLUTTER_BIN:-$(command -v flutter 2>/dev/null || true)}"

resolved_home="$(cd "$HOME" && pwd -P)"
if [[ -L "$release_dir" ]]; then
  printf '%s\n' "Le dossier de release ne doit pas être un lien symbolique : $release_dir" >&2
  exit 1
fi
mkdir -p "$(dirname "$release_dir")"
release_dir="$(cd "$(dirname "$release_dir")" && pwd -P)/$(basename "$release_dir")"
if [[ -d "$release_dir" ]]; then
  release_dir="$(cd "$release_dir" && pwd -P)"
fi
if [[ "$release_dir" == "/" || "$release_dir" == "$resolved_home" || "$release_dir" == "$repository_root" ]]; then
  printf '%s\n' "Dossier de release non sécurisé refusé : $release_dir" >&2
  exit 1
fi
if [[ "$sync_kdrive" == "true" && -d "$kdrive_release_dir" ]]; then
  kdrive_release_dir="$(cd "$kdrive_release_dir" && pwd -P)"
  if [[ "$kdrive_release_dir" == "/" || "$kdrive_release_dir" == "$resolved_home" || "$kdrive_release_dir" == "$repository_root" ]]; then
    printf '%s\n' "Dossier KDrive non sécurisé refusé : $kdrive_release_dir" >&2
    exit 1
  fi
fi

if [[ -z "$flutter_bin" ]]; then
  for candidate in "${HOME}/dev/flutter/bin/flutter" "${HOME}/flutter/bin/flutter"; do
    if [[ -x "$candidate" ]]; then
      flutter_bin="$candidate"
      break
    fi
  done
fi

if [[ -z "$go_bin" || ! -x "$go_bin" ]]; then
  printf '%s\n' "Go est requis pour construire les archives backend." >&2
  printf '%s\n' "Définissez CODEX_BRIDGE_GO_BIN=/chemin/vers/go si nécessaire." >&2
  exit 1
fi

version="$(awk '/^version:/ {print $2; exit}' "${repository_root}/frontend/pubspec.yaml")"
version="${version%%+*}"
if [[ -z "$version" ]]; then
  printf '%s\n' "Version introuvable dans frontend/pubspec.yaml." >&2
  exit 1
fi

apk_path="${CODEX_BRIDGE_APK_PATH:-${repository_root}/dist/codex-bridge-${version}-android.apk}"
if [[ "$build_apk" == "true" ]]; then
  if [[ -z "$flutter_bin" || ! -x "$flutter_bin" ]]; then
    printf '%s\n' "Flutter est requis pour reconstruire l’APK de production." >&2
    printf '%s\n' "Définissez CODEX_BRIDGE_FLUTTER_BIN=/chemin/vers/flutter si nécessaire." >&2
    exit 1
  fi
  printf '%s\n' "Construction de l’APK Android release…"
  CODEX_BRIDGE_FLUTTER_BIN="$flutter_bin" "${script_dir}/build-android.sh" --release --no-pub
  mkdir -p "$(dirname "$apk_path")"
  cp "${repository_root}/frontend/build/app/outputs/flutter-apk/app-release.apk" "$apk_path"
fi
if [[ ! -f "$apk_path" ]]; then
  printf '%s\n' "APK manquante : $apk_path" >&2
  printf '%s\n' "Relancez sans CODEX_BRIDGE_BUILD_APK=false pour la construire." >&2
  exit 1
fi

staging_root="$(mktemp -d "${TMPDIR:-/tmp}/codex-bridge-release.XXXXXX")"
replacement_dir=""
cleanup_packaging() {
  rm -rf -- "$staging_root"
  if [[ -n "$replacement_dir" && -d "$replacement_dir" ]]; then
    rm -rf -- "$replacement_dir"
  fi
}
trap cleanup_packaging EXIT
pack_root="${staging_root}/pack"
mkdir -p "$pack_root"

source_archive="codex-bridge-${version}-source.tar.gz"
python3 "${script_dir}/export-source.py" "${pack_root}/${source_archive}"
# Only ship documentation and sample screenshots accepted by the source scan.
guides="${staging_root}/guides"
mkdir -p "$guides"
tar -xzf "${pack_root}/${source_archive}" -C "$guides" --strip-components=1 \
  codex-bridge/{README.md,README.fr.md,LICENSE,OPEN_SOURCE.md,DISTRIBUTION.md} \
  codex-bridge/frontend/{THIRD_PARTY_NOTICES.md,assets/fonts/OFL.txt} \
  codex-bridge/docs/{OPERATIONS.fr.md,USAGE.md,USAGE.fr.md,DOWNLOADS.md,RELEASING.md,BRANDING.md} \
  codex-bridge/docs/readme-viewer/markdown-LICENSE.txt \
  codex-bridge/docs/screenshots/{en,fr}/{desktop-conversation,desktop-documentation,desktop-file-modal,mobile-conversation-dark,mobile-conversations,mobile-new-conversation,tablet-conversation,tablet-conversations-panel,tablet-preferences}.png
cp "$guides/frontend/THIRD_PARTY_NOTICES.md" "$guides/THIRD_PARTY_NOTICES.md"

sed "s/@VERSION@/${version}/g" "${repository_root}/DISTRIBUTION.md" > "$guides/DISTRIBUTION.md"

targets=(
  "darwin arm64 macos-arm64"
  "darwin amd64 macos-intel"
  "linux amd64 ubuntu-amd64"
  "linux arm64 ubuntu-arm64"
)

archives=()
for target in "${targets[@]}"; do
  read -r goos goarch label <<< "$target"
  bundle_name="codex-bridge-${version}"
  bundle_root="${staging_root}/${label}/${bundle_name}"
  binary_dir="${bundle_root}/backend/bin/${goos}-${goarch}"
  mkdir -p "$binary_dir" "${bundle_root}/scripts"

  printf 'Construction de %s…\n' "$label"
  (
    cd "${repository_root}/backend"
    CGO_ENABLED=0 GOOS="$goos" GOARCH="$goarch" \
      "$go_bin" build -tags purego -buildvcs=false -trimpath \
      -o "${binary_dir}/codex-mobile-bridge" .
  )
  chmod 700 "${binary_dir}/codex-mobile-bridge"

  cp "${repository_root}/codex-bridge" "${bundle_root}/codex-bridge"
  cp -R "$guides/." "$bundle_root/"
  cp "${repository_root}/.codex-bridge.example.json" "${bundle_root}/.codex-bridge.example.json"
  cp "${script_dir}/install.sh" "${bundle_root}/scripts/install.sh"
  cp "${script_dir}/lib.sh" "${bundle_root}/scripts/lib.sh"
  cp "${script_dir}/start-backend.sh" "${bundle_root}/scripts/start-backend.sh"
  cp "${script_dir}/stop-backend.sh" "${bundle_root}/scripts/stop-backend.sh"
  cp "${script_dir}/status-backend.sh" "${bundle_root}/scripts/status-backend.sh"
  cp "${script_dir}/configure-intellij.sh" "${bundle_root}/scripts/configure-intellij.sh"
  cp "${script_dir}/codex-bridge-dashboard.command" "${bundle_root}/scripts/codex-bridge-dashboard.command"
  chmod 700 "${bundle_root}/codex-bridge" "${bundle_root}/scripts/"*.sh
  chmod 700 "${bundle_root}/scripts/codex-bridge-dashboard.command"

  archive="codex-bridge-${version}-backend-${label}.tar.gz"
  python3 "${script_dir}/create-public-archive.py" "${staging_root}/${label}" "$bundle_name" "${pack_root}/${archive}"
  archives+=("$archive")
done

# A portable Windows host is separate from the Flutter desktop installer.
windows_archive="codex-bridge-${version}-backend-windows-amd64-unsigned.zip"
(
  cd "${repository_root}/backend"
  CGO_ENABLED=0 GOOS=windows GOARCH=amd64 "$go_bin" build -tags purego -buildvcs=false -trimpath \
    -o "${staging_root}/codex-bridge.exe" .
)
python3 - "${staging_root}" "${pack_root}/${windows_archive}" <<'WINZIP'
import sys
import zipfile
from pathlib import Path

root = Path(sys.argv[1])
guides = root / 'guides'
with zipfile.ZipFile(sys.argv[2], 'x') as out:
    for source in [root / 'codex-bridge.exe', *sorted(guides.rglob('*'))]:
        if not source.is_file():
            continue
        name = source.relative_to(guides).as_posix() if source.is_relative_to(guides) else source.name
        info = zipfile.ZipInfo('codex-bridge/' + name)
        info.external_attr = (0o100755 if source.suffix == '.exe' else 0o100644) << 16
        out.writestr(info, source.read_bytes(), compress_type=zipfile.ZIP_DEFLATED)
WINZIP
archives+=("$windows_archive")

apk_name="codex-bridge-${version}-android.apk"
cp "$apk_path" "${pack_root}/${apk_name}"
sed "s/@VERSION@/${version}/g" \
  "${repository_root}/DISTRIBUTION.md" > "${pack_root}/LISEZ-MOI.md"
cp -R "$guides/." "$pack_root/"
cp "$pack_root/LISEZ-MOI.md" "$pack_root/DISTRIBUTION.md"
sed 's|(../OPEN_SOURCE.md)|(OPEN_SOURCE.md)|g; s|(\.\./README\.fr\.md|(README.fr.md|g' "$guides/docs/OPERATIONS.fr.md" > "$pack_root/GUIDE_COMPLET.md"
mkdir -p "$pack_root/assets/fonts"
cp "$guides/frontend/assets/fonts/OFL.txt" "$pack_root/assets/fonts/"

checksum_file="${pack_root}/SHA256SUMS"
: > "$checksum_file"
artifacts=("$apk_name" "${archives[@]}" "$source_archive")
if [[ -n "${CODEX_BRIDGE_MACOS_ZIP:-}" ]]; then
  mac_name="codex-bridge-${version}-macos-universal-unsigned.zip"
  [[ -f "$CODEX_BRIDGE_MACOS_ZIP" && "$(basename "$CODEX_BRIDGE_MACOS_ZIP")" == "$mac_name" ]] || {
    printf 'Expected a macOS package named %s\n' "$mac_name" >&2
    exit 1
  }
  cp "$CODEX_BRIDGE_MACOS_ZIP" "$pack_root/$mac_name"
  artifacts+=("$mac_name")
fi
if [[ -n "${CODEX_BRIDGE_UBUNTU_DEB:-}" ]]; then
  deb_name="codex-bridge-${version}-ubuntu-amd64.deb"
  [[ -f "$CODEX_BRIDGE_UBUNTU_DEB" && "$(basename "$CODEX_BRIDGE_UBUNTU_DEB")" == "$deb_name" ]] || {
    printf 'Expected an Ubuntu package named %s\n' "$deb_name" >&2
    exit 1
  }
  cp "$CODEX_BRIDGE_UBUNTU_DEB" "$pack_root/$deb_name"
  artifacts+=("$deb_name")
fi
for artifact in "${artifacts[@]}"; do
  if command -v sha256sum >/dev/null 2>&1; then
    (cd "$pack_root" && sha256sum "$artifact") >> "$checksum_file"
  else
    digest="$(shasum -a 256 "${pack_root}/${artifact}" | awk '{print $1}')"
    printf '%s  %s\n' "$digest" "$artifact" >> "$checksum_file"
  fi
done

release_parent="$(dirname "$release_dir")"
release_name="$(basename "$release_dir")"
replacement_dir="$(mktemp -d "${release_parent}/.${release_name}.new.XXXXXX")"
cp -R "${pack_root}/." "$replacement_dir/"
backup_dir="${release_dir}.backup.$(date +%Y%m%d-%H%M%S)"
if [[ -e "$backup_dir" ]]; then
  printf '%s\n' "Sauvegarde de release déjà présente : $backup_dir" >&2
  exit 1
fi
if [[ -d "$release_dir" ]]; then mv "$release_dir" "$backup_dir"; fi
if ! mv "$replacement_dir" "$release_dir"; then
  if [[ -d "$backup_dir" ]]; then mv "$backup_dir" "$release_dir"; fi
  printf '%s\n' "Impossible d’activer la nouvelle release ; l’ancienne a été restaurée." >&2
  exit 1
fi
replacement_dir=""
if [[ -d "$backup_dir" ]]; then printf '\nAncienne release conservée dans :\n  %s\n' "$backup_dir"; fi

if [[ "$sync_kdrive" == "true" ]]; then
  if [[ -d "$kdrive_release_dir" ]]; then
    find "$kdrive_release_dir" -maxdepth 1 -type f \
      -name 'codex-bridge-*-android.apk' ! -name "$apk_name" -delete
    cp -f "${release_dir}/${apk_name}" "${kdrive_release_dir}/${apk_name}"
    printf '\nAPK synchronisée vers KDrive :\n  %s\n' "${kdrive_release_dir}/${apk_name}"
  else
    printf '\nKDrive non synchronisé (dossier absent) :\n  %s\n' "$kdrive_release_dir" >&2
  fi
fi

printf '\nArchives prêtes dans %s :\n' "$release_dir"
printf '  %s\n' "$apk_name"
printf '  %s\n' "${archives[@]}"
printf '  %s\n' "SHA256SUMS"
printf '  %s\n' "LISEZ-MOI.md"
printf '  %s\n' "GUIDE_COMPLET.md"
printf '\nÀ transmettre : le dossier %s en entier.\n' "$release_dir"
