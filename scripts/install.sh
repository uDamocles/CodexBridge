#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
repository_root="$(cd "${script_dir}/.." && pwd -P)"
platform="$(uname -s)"

skip_phone=false
skip_checks=false
start_backend=true
copy_token=false
configure_intellij=true
android_device=""
requested_codex=""
requested_go=""
requested_flutter=""
requested_backend=""
install_dir="${CODEX_BRIDGE_INSTALL_DIR:-${HOME}/.local/share/codex-bridge}"
broker_addr="${CODEX_BRIDGE_BROKER_ADDR:-10.14.0.1:8787}"
control_addr="${CODEX_BRIDGE_CONTROL_ADDR:-127.0.0.1:8786}"

usage() {
  cat <<'EOF'
Usage: ./scripts/install.sh [options]

Installe Codex Bridge sur macOS ou Ubuntu, configure IntelliJ et le suivi des
conversations console, et peut installer l’APK Android sur un appareil connecté.

Options :
  --skip-phone           ne construit et n’installe pas l’application Android
  --device ID            cible ADB précise (utile si plusieurs appareils sont connectés)
  --codex-bin PATH       chemin du vrai Codex utilisé par codex-acp
  --go-bin PATH          chemin de Go 1.26 ou ultérieur
  --backend-bin PATH     binaire backend précompilé (Go devient facultatif)
  --flutter-bin PATH     chemin de Flutter
  --install-dir PATH     destination (défaut : ~/.local/share/codex-bridge)
  --broker-address H:P   API du tunnel (défaut : 10.14.0.1:8787 ; gardez cet hôte)
  --control-address H:P  adresse interne (défaut : 127.0.0.1:8786)
  --skip-checks          construit sans relancer les tests Go et Flutter
  --skip-intellij        ne configure pas l’environnement graphique d’IntelliJ
  --no-start             n’essaie pas de démarrer le broker après installation
  --copy-token           copie le jeton dans le presse-papiers à la fin
  -h, --help             affiche cette aide

Le tunnel WireGuard est intégré au backend : aucun logiciel WireGuard système
n’est nécessaire. Le script conserve automatiquement le jeton existant.
EOF
}

while (( $# > 0 )); do
  case "$1" in
    --skip-phone) skip_phone=true ;;
    --skip-checks) skip_checks=true ;;
    --skip-intellij) configure_intellij=false ;;
    --no-start) start_backend=false ;;
    --copy-token) copy_token=true ;;
    --device|--codex-bin|--go-bin|--backend-bin|--flutter-bin|--install-dir|--broker-address|--control-address)
      option="$1"
      shift
      if (( $# == 0 )); then
        printf '%s\n' "Valeur manquante pour $option" >&2
        exit 2
      fi
      case "$option" in
        --device) android_device="$1" ;;
        --codex-bin) requested_codex="$1" ;;
        --go-bin) requested_go="$1" ;;
        --backend-bin) requested_backend="$1" ;;
        --flutter-bin) requested_flutter="$1" ;;
        --install-dir) install_dir="$1" ;;
        --broker-address) broker_addr="$1" ;;
        --control-address) control_addr="$1" ;;
      esac
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf '%s\n' "Option inconnue : $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

if [[ "$platform" != "Darwin" && "$platform" != "Linux" ]]; then
  printf '%s\n' "Système non pris en charge : $platform (macOS et Linux uniquement)." >&2
  exit 1
fi

step() {
  printf '\n==> %s\n' "$1"
}

require_executable() {
  local path="$1"
  local label="$2"
  if [[ -z "$path" || ! -x "$path" ]]; then
    printf '%s\n' "$label introuvable ou non exécutable : ${path:-non trouvé}" >&2
    exit 1
  fi
}

absolute_path() {
  local path="$1"
  (cd "$(dirname "$path")" && printf '%s/%s\n' "$PWD" "$(basename "$path")")
}

find_go() {
  local candidate="${requested_go:-}"
  [[ -z "$candidate" ]] && candidate="$(command -v go 2>/dev/null || true)"
  local fallback
  for fallback in /opt/homebrew/bin/go /usr/local/go/bin/go "$HOME"/sdk/go*/bin/go; do
    if [[ -z "$candidate" && -x "$fallback" ]]; then
      candidate="$fallback"
    fi
  done
  printf '%s\n' "$candidate"
}

find_flutter() {
  local candidate="${requested_flutter:-}"
  [[ -z "$candidate" ]] && candidate="$(command -v flutter 2>/dev/null || true)"
  local fallback
  for fallback in "$HOME/dev/flutter/bin/flutter" "$HOME/flutter/bin/flutter"; do
    if [[ -z "$candidate" && -x "$fallback" ]]; then
      candidate="$fallback"
    fi
  done
  printf '%s\n' "$candidate"
}

find_adb() {
  local candidate
  candidate="$(command -v adb 2>/dev/null || true)"
  local fallback
  for fallback in \
    "${ANDROID_HOME:-}/platform-tools/adb" \
    "${ANDROID_SDK_ROOT:-}/platform-tools/adb" \
    "$HOME/Library/Android/sdk/platform-tools/adb" \
    "$HOME/Android/Sdk/platform-tools/adb"; do
    if [[ -z "$candidate" && -x "$fallback" ]]; then
      candidate="$fallback"
    fi
  done
  printf '%s\n' "$candidate"
}

packaged_backend() {
  local os arch
  case "$platform" in
    Darwin) os="darwin" ;;
    Linux) os="linux" ;;
  esac
  case "$(uname -m)" in
    arm64|aarch64) arch="arm64" ;;
    x86_64|amd64) arch="amd64" ;;
    *) return 1 ;;
  esac
  local candidate="${repository_root}/backend/bin/${os}-${arch}/codex-mobile-bridge"
  [[ -x "$candidate" ]] || return 1
  printf '%s\n' "$candidate"
}

find_real_codex() {
  local candidates=()
  [[ -n "$requested_codex" ]] && candidates+=("$requested_codex")
  [[ -n "${CODEX_REAL_BIN:-}" ]] && candidates+=("$CODEX_REAL_BIN")
  if [[ "$platform" == "Darwin" ]]; then
    local launchctl_codex
    launchctl_codex="$(launchctl getenv CODEX_REAL_BIN 2>/dev/null || true)"
    [[ -n "$launchctl_codex" ]] && candidates+=("$launchctl_codex")
  fi
  local path_codex
  path_codex="$(command -v codex 2>/dev/null || true)"
  [[ -n "$path_codex" ]] && candidates+=("$path_codex")

  local candidate
  for candidate in \
    "${candidates[@]}" \
    "$HOME"/Library/Caches/JetBrains/*/acp-agents/codex-acp/*/node_modules/.bin/codex \
    "$HOME"/.cache/JetBrains/*/acp-agents/codex-acp/*/node_modules/.bin/codex; do
    [[ -x "$candidate" ]] || continue
    candidate="$(absolute_path "$candidate")"
    [[ "$candidate" == "${repository_root}/backend/codex-mobile-bridge" ]] && continue
    printf '%s\n' "$candidate"
    return 0
  done
  return 1
}

flutter_bin="$(find_flutter)"
real_codex_bin="$(find_real_codex || true)"
require_executable "$real_codex_bin" "Le vrai Codex d’IntelliJ"
if ! $skip_phone; then
  require_executable "$flutter_bin" "Flutter"
fi

backend_source=""
if [[ -n "$requested_backend" ]]; then
  backend_source="$(absolute_path "$requested_backend")"
  require_executable "$backend_source" "Backend précompilé"
else
  backend_source="$(packaged_backend || true)"
fi
go_bin=""
if [[ -z "$backend_source" ]]; then
  if [[ ! -f "${repository_root}/backend/go.mod" ]]; then
    printf '%s\n' "Aucun backend précompilé compatible et sources Go absentes." >&2
    printf '%s\n' "Utilisez l’archive correspondant à $(uname -s)/$(uname -m), ou --backend-bin PATH." >&2
    exit 1
  fi
  go_bin="$(find_go)"
  require_executable "$go_bin" "Go"
fi

step "Validation des prérequis"
if (( EUID == 0 )); then
  printf '%s\n' "Lancez l’installation avec votre compte habituel, sans sudo." >&2
  exit 1
fi
require_executable "$(command -v curl || true)" "curl"
printf '%s\n' "Système : $platform"
if [[ -n "$backend_source" ]]; then
  printf '%s\n' "Backend précompilé : $backend_source"
else
  go_version="$($go_bin env GOVERSION)"
  if [[ ! "$go_version" =~ ^go([0-9]+)\.([0-9]+) ]] ||
     (( BASH_REMATCH[1] < 1 || (BASH_REMATCH[1] == 1 && BASH_REMATCH[2] < 26) )); then
    printf '%s\n' "Go 1.26 ou ultérieur est requis ; version détectée : $go_version" >&2
    exit 1
  fi
  "$go_bin" version
fi
printf '%s\n' "Codex : $real_codex_bin"
if ! "$real_codex_bin" app-server --help >/dev/null 2>&1; then
  printf '%s\n' "Le binaire sélectionné ne prend pas en charge 'app-server'." >&2
  exit 1
fi
if ! $skip_phone; then
  "$flutter_bin" --version | head -n 1
fi

config_dir="${CODEX_BRIDGE_CONFIG_DIR:-${XDG_CONFIG_HOME:-${HOME}/.config}/codex-bridge}"
token_file="${config_dir}/bridge.token"
legacy_token_file="${config_dir}/cake_pbx.token"
installed_bin_dir="${install_dir}/bin"
installed_bridge="${installed_bin_dir}/codex-mobile-bridge"

step "Préparation des dossiers privés"
umask 077
if [[ -L "$token_file" || ( -e "$token_file" && ! -f "$token_file" ) ]]; then
  printf '%s\n' "Le jeton doit être un fichier ordinaire privé. Vérifiez bridge.token." >&2
  exit 1
fi
mkdir -p "$config_dir" "$installed_bin_dir"
chmod 700 "$config_dir" "$install_dir" "$installed_bin_dir"

if [[ ! -s "$token_file" ]]; then
  token=""
  if [[ -n "${CODEX_BRIDGE_TOKEN:-}" ]]; then
    token="$CODEX_BRIDGE_TOKEN"
  elif [[ -s "$legacy_token_file" ]]; then
    token="$(tr -d '\r\n' < "$legacy_token_file")"
  elif [[ "$platform" == "Darwin" ]]; then
    token="$(launchctl getenv CODEX_BRIDGE_TOKEN 2>/dev/null || true)"
  fi
  openssl_bin="$(command -v openssl 2>/dev/null || true)"
  require_executable "$openssl_bin" "OpenSSL"
  [[ -z "$token" ]] && token="$("$openssl_bin" rand -hex 32)"
  token="$(printf '%s' "$token" | tr -d '\r\n')"
  if (( ${#token} < 32 )); then
    printf '%s\n' "Le jeton existant est trop court ; corrigez-le avant de relancer l’installation." >&2
    exit 1
  fi
  umask 077
  printf '%s' "$token" > "$token_file"
fi
chmod 600 "$token_file"

step "Installation du backend"
temporary_bridge="${installed_bridge}.$$"
if [[ -n "$backend_source" ]]; then
  cp "$backend_source" "$temporary_bridge"
else
  if ! $skip_checks; then
    (cd "${repository_root}/backend" && "$go_bin" test -race ./test)
  fi
  (cd "${repository_root}/backend" && "$go_bin" build -o "$temporary_bridge" .)
fi
chmod 700 "$temporary_bridge"
mv -f "$temporary_bridge" "$installed_bridge"

step "Configuration globale du mode silencieux Codex"
CODEX_BRIDGE_CONFIG_DIR="$config_dir" \
  CODEX_BRIDGE_CONTROL_ADDR="$control_addr" \
  "$installed_bridge" configure-codex
printf '%s\n' "Le garde-fou global sera chargé par les nouvelles exécutions Codex."
printf '%s\n' "Les nouvelles conversations Codex lancées en console seront aussi suivies par Codex Bridge."
printf '%s\n' "Si Codex demande de valider le hook, ouvrez /hooks et approuvez 'Application du mode silencieux Codex Bridge'."
printf '%s\n' "Approuvez également 'Synchronisation console Codex Bridge' dans /hooks."

step "Installation des commandes"
cp "${script_dir}/lib.sh" "${installed_bin_dir}/lib.sh"
cp "${repository_root}/codex-bridge" "${installed_bin_dir}/codex-bridge"
cp "${script_dir}/start-backend.sh" "${installed_bin_dir}/codex-bridge-start"
cp "${script_dir}/stop-backend.sh" "${installed_bin_dir}/codex-bridge-stop"
cp "${script_dir}/status-backend.sh" "${installed_bin_dir}/codex-bridge-status"
cp "${script_dir}/configure-intellij.sh" "${installed_bin_dir}/codex-bridge-configure-intellij"
cp "${script_dir}/codex-bridge-dashboard.command" "${installed_bin_dir}/codex-bridge-dashboard.command"
chmod 700 \
  "${installed_bin_dir}/lib.sh" \
  "${installed_bin_dir}/codex-bridge" \
  "${installed_bin_dir}/codex-bridge-start" \
  "${installed_bin_dir}/codex-bridge-stop" \
  "${installed_bin_dir}/codex-bridge-status" \
  "${installed_bin_dir}/codex-bridge-configure-intellij" \
  "${installed_bin_dir}/codex-bridge-dashboard.command"

launcher_dir="${CODEX_BRIDGE_LAUNCHER_DIR:-${HOME}/.local/bin}"
launcher_path="${launcher_dir}/codex-bridge"
mkdir -p "$launcher_dir"
if [[ ! -e "$launcher_path" && ! -L "$launcher_path" ]]; then
  ln -s "${installed_bin_dir}/codex-bridge" "$launcher_path"
elif [[ -L "$launcher_path" && "$(readlink "$launcher_path")" == "${installed_bin_dir}/codex-bridge" ]]; then
  :
else
  printf '%s\n' "Le lanceur $launcher_path existe déjà et n’a pas été remplacé." >&2
  printf '%s\n' "La commande reste disponible ici : ${installed_bin_dir}/codex-bridge" >&2
fi

install_config="${config_dir}/install.conf"
temporary_config="${install_config}.$$"
{
  printf 'BRIDGE_BIN=%q\n' "$installed_bridge"
  printf 'TOKEN_FILE=%q\n' "$token_file"
  printf 'BROKER_ADDR=%q\n' "$broker_addr"
  printf 'CONTROL_ADDR=%q\n' "$control_addr"
  printf 'REAL_CODEX_BIN=%q\n' "$real_codex_bin"
} > "$temporary_config"
chmod 600 "$temporary_config"
mv -f "$temporary_config" "$install_config"

xml_escape() {
  local value="$1"
  value="${value//&/&amp;}"
  value="${value//</&lt;}"
  value="${value//>/&gt;}"
  printf '%s' "$value"
}

systemd_escape() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  printf '%s' "$value"
}

configure_shell_path() {
  local directory="$1"
  local shell_name="${SHELL##*/}"
  local profile
  case "$shell_name" in
    zsh)
      profile="${ZDOTDIR:-${HOME}}/.zshrc"
      ;;
    bash)
      profile="${HOME}/.bashrc"
      ;;
    *)
      profile="${HOME}/.profile"
      ;;
  esac

  local begin_marker="# BEGIN CODEX BRIDGE PATH"
  local end_marker="# END CODEX BRIDGE PATH"
  local temporary_profile="${profile}.codex-bridge.$$"
  local quoted_directory
  printf -v quoted_directory '%q' "$directory"

  mkdir -p "$(dirname "$profile")"
  if [[ -e "$profile" ]]; then
    cp -p "$profile" "$temporary_profile"
  else
    : > "$profile"
    cp -p "$profile" "$temporary_profile"
  fi
  awk -v begin="$begin_marker" -v end="$end_marker" '
    $0 == begin { managed = 1; next }
    $0 == end { managed = 0; next }
    !managed { print }
  ' "$profile" > "$temporary_profile"
  {
    printf '\n%s\n' "$begin_marker"
    printf '%s\n' '# Added and maintained by the Codex Bridge installer.'
    printf '_codex_bridge_bin=%s\n' "$quoted_directory"
    printf '%s\n' 'case ":$PATH:" in'
    printf '%s\n' '  *":${_codex_bridge_bin}:"*) ;;'
    printf '%s\n' '  *) PATH="${_codex_bridge_bin}:$PATH" ;;'
    printf '%s\n' 'esac'
    printf '%s\n' 'export PATH'
    printf '%s\n' 'unset _codex_bridge_bin'
    printf '%s\n' "$end_marker"
  } >> "$temporary_profile"
  mv -f "$temporary_profile" "$profile"
  CODEX_BRIDGE_SHELL_PROFILE="$profile"
}

configure_shell_path "$launcher_dir"
printf '%s\n' "Commande codex-bridge ajoutée durablement au PATH dans $CODEX_BRIDGE_SHELL_PROFILE."

if $configure_intellij; then
  step "Configuration d’IntelliJ"
  "${installed_bin_dir}/codex-bridge-configure-intellij"

  if [[ "$platform" == "Darwin" ]]; then
    launch_agents_dir="${HOME}/Library/LaunchAgents"
    launch_agent="${launch_agents_dir}/dev.codexbridge.environment.plist"
    mkdir -p "$launch_agents_dir"
    temporary_agent="${launch_agent}.$$"
    escaped_command="$(xml_escape "${installed_bin_dir}/codex-bridge-configure-intellij")"
    {
      printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>'
      printf '%s\n' '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
      printf '%s\n' '<plist version="1.0"><dict>'
      printf '%s\n' '  <key>Label</key><string>dev.codexbridge.environment</string>'
      printf '%s\n' '  <key>ProgramArguments</key><array>'
      printf '    <string>%s</string>\n' "$escaped_command"
      printf '%s\n' '  </array>'
      printf '%s\n' '  <key>RunAtLoad</key><true/>'
      printf '%s\n' '</dict></plist>'
    } > "$temporary_agent"
    chmod 600 "$temporary_agent"
    mv -f "$temporary_agent" "$launch_agent"
    plutil -lint "$launch_agent" >/dev/null
    launchctl bootout "gui/${UID}" "$launch_agent" >/dev/null 2>&1 || true
    launchctl bootstrap "gui/${UID}" "$launch_agent"
  fi
fi

if [[ "$platform" == "Linux" ]]; then
  step "Installation du service utilisateur systemd"
  systemd_user_dir="${XDG_CONFIG_HOME:-${HOME}/.config}/systemd/user"
  systemd_unit="${systemd_user_dir}/codex-bridge.service"
  mkdir -p "$systemd_user_dir"
  temporary_unit="${systemd_unit}.$$"
  escaped_start="$(systemd_escape "${installed_bin_dir}/codex-bridge-start")"
  {
    printf '%s\n' '[Unit]'
    printf '%s\n' 'Description=Codex Bridge broker'
    printf '%s\n' 'After=network-online.target'
    printf '\n%s\n' '[Service]'
    printf '%s\n' 'Type=simple'
    printf 'ExecStart="%s" --foreground\n' "$escaped_start"
    printf '%s\n' 'Restart=on-failure'
    printf '%s\n' 'RestartSec=2'
    printf '\n%s\n' '[Install]'
    printf '%s\n' 'WantedBy=default.target'
  } > "$temporary_unit"
  chmod 644 "$temporary_unit"
  mv -f "$temporary_unit" "$systemd_unit"
  if systemctl --user daemon-reload >/dev/null 2>&1; then
    systemctl --user enable codex-bridge.service >/dev/null
    printf '%s\n' "Service utilisateur systemd activé : codex-bridge.service"
  else
    printf '%s\n' "Le service utilisateur systemd n’est pas joignable dans cette session." >&2
    printf '%s\n' "Après reconnexion, lancez : systemctl --user enable codex-bridge.service" >&2
  fi
fi

if ! $skip_phone; then
  step "Construction de l’application Android"
  if ! $skip_checks; then
    (cd "${repository_root}/frontend" && "$flutter_bin" pub get)
    (cd "${repository_root}/frontend" && "$flutter_bin" analyze)
    (cd "${repository_root}/frontend" && "$flutter_bin" test test)
  fi
  (cd "${repository_root}/frontend" && "$flutter_bin" build apk --debug)

  adb_bin="$(find_adb)"
  require_executable "$adb_bin" "ADB"
  local_devices="$("$adb_bin" devices | awk '$2 == "device" { print $1 }')"
  if [[ -n "$android_device" ]]; then
    if ! printf '%s\n' "$local_devices" | grep -Fxq "$android_device"; then
      printf '%s\n' "L’appareil ADB '$android_device' n’est pas connecté ou autorisé." >&2
      exit 1
    fi
  else
    android_device="$(printf '%s\n' "$local_devices" | head -n 1)"
  fi
  if [[ -z "$android_device" ]]; then
    printf '%s\n' "Aucun appareil Android autorisé n’est visible dans 'adb devices'." >&2
    printf '%s\n' "Connectez-le en USB ou relancez avec --skip-phone." >&2
    exit 1
  fi

  apk_path="${repository_root}/frontend/build/app/outputs/flutter-apk/app-debug.apk"
  step "Installation sur Android ($android_device)"
  "$adb_bin" -s "$android_device" install -r "$apk_path"
  "$adb_bin" -s "$android_device" shell am start \
    -n dev.codexbridge.codex_bridge/.MainActivity >/dev/null
fi

if $start_backend; then
  step "Démarrage du broker"
  "${installed_bin_dir}/codex-bridge-start"
fi

step "Vérification des accès de l’hôte"
if $start_backend; then
  "${installed_bin_dir}/codex-bridge" doctor
else
  "${installed_bin_dir}/codex-bridge" doctor --skip-service
fi

if $copy_token; then
  if [[ "$platform" == "Darwin" ]] && command -v pbcopy >/dev/null 2>&1; then
    pbcopy < "$token_file"
  elif command -v wl-copy >/dev/null 2>&1; then
    wl-copy < "$token_file"
  elif command -v xclip >/dev/null 2>&1; then
    xclip -selection clipboard < "$token_file"
  else
    printf '%s\n' "Presse-papiers indisponible : installez wl-clipboard ou xclip, puis relancez avec --copy-token." >&2
    exit 1
  fi
  printf '%s\n' "Le jeton a été copié dans le presse-papiers."
fi

step "Installation terminée"
printf '%s\n' "Commande principale : ${launcher_path}"
printf '%s\n' "Tableau de bord : ${launcher_path} dashboard"
printf '%s\n' "Fenêtre minimisable : ${launcher_path} dashboard --window"
printf -v shell_profile_quoted '%q' "$CODEX_BRIDGE_SHELL_PROFILE"
printf '%s\n' "Ouvrez un nouveau terminal, ou rechargez : source ${shell_profile_quoted}"
printf '%s\n' "Commandes installées :"
printf '%s\n' "  ${installed_bin_dir}/codex-bridge-start"
printf '%s\n' "  ${installed_bin_dir}/codex-bridge-stop"
printf '%s\n' "  ${installed_bin_dir}/codex-bridge-status"
printf '%s\n' "Configuration mobile : http://${broker_addr}"
printf '%s\n' "Jeton mobile (non affiché) : $token_file"
if [[ "$platform" == "Linux" ]]; then
  printf '%s\n' "Fermez la session Ubuntu, reconnectez-vous, puis relancez IntelliJ."
else
  printf '%s\n' "Quittez complètement IntelliJ puis relancez-le."
fi
printf '%s\n' "Ajoutez un appareil avec : codex-bridge dashboard, puis la touche [a] et le QR code"
printf '%s\n' "Les conversations Codex déjà ouvertes continuent sans interruption, mais devront être relancées plus tard pour charger les nouveaux hooks."
printf '%s\n' "Consultez README.md pour la configuration initiale de l’appareil."
