# Preparing public releases

The default README is English; `README.fr.md` is the French translation.
No repository, account or public download URL is assumed. The workflow below
prepares actual assets and fails when required signing material is missing.

## Local Android and host Bridge bundle

Install Flutter, Android SDK/JDK, Go and Python 3, then resolve the locked Flutter
dependencies with `cd frontend && flutter pub get --enforce-lockfile`.

```bash
# Generates a persistent publication key outside the checkout, if absent.
python3 scripts/create-android-signing.py

# Builds a signed APK with Firebase disabled, five host Bridge archives,
# matching source code, checksums and a manifest of the actual files.
./scripts/prepare-public-release.sh
```

The Windows x64 host is cross-compiled with Go and packaged as an unsigned ZIP.
The release workflow requires a Windows runner to test ConPTY, local sockets,
pairing and access control and to start and stop the packaged host before
creating a draft. These tests use a simulated Codex transport. Before publishing,
follow the [native Windows guide](../README.md#native-windows) with a signed-in
CLI and confirm that a session opened from PowerShell appears in the client,
accepts a message and responds to `/status` in the terminal.

The default output is `dist/public/v1.0.0/`, derived from `pubspec.yaml`.
Set `CODEX_BRIDGE_GO_BIN`, `CODEX_BRIDGE_FLUTTER_BIN` or
`CODEX_BRIDGE_PUBLIC_OUTPUT` when needed. For a previously built public APK,
set `CODEX_BRIDGE_BUILD_APK=false` and `CODEX_BRIDGE_APK_PATH`.

Build all clients from the same source revision. Increment the build number in
`frontend/pubspec.yaml` before rebuilding. Android uses it as the version code,
macOS as the bundle version and Ubuntu as the Debian revision.

To include the Mac and Ubuntu clients, copy their tested packages to
`dist/desktop/` on the packaging machine and run the following from the root.

```bash
version=$(python3 scripts/release-version.py)
export CODEX_BRIDGE_MACOS_ZIP="$PWD/dist/desktop/codex-bridge-$version-macos-universal-unsigned.zip"
export CODEX_BRIDGE_UBUNTU_DEB="$PWD/dist/desktop/codex-bridge-$version-ubuntu-amd64.deb"
./scripts/prepare-public-release.sh
```

Omit either variable to skip that client. The verifier checks the version and
build number of all three packages. Check `manifest.json` and `SHA256SUMS`
before sharing the version directory. Never upload local backups or signing files.

Public Android builds run from a sanitized temporary source copy under `/tmp`,
so generated plugin registration paths do not expose the developer’s home path.
Use `CODEX_BRIDGE_PUB_OFFLINE=true` when dependencies are already cached.

The private publication files are stored in
`~/.config/codex-bridge/release/` with restricted permissions. Keep an encrypted
backup of **both** the keystore and its properties file. Never commit or attach
them to a release. New certificates use the product name only.
Keep the existing signing key for updates, even if its certificate uses older branding.

An APK signed with the publication key cannot update an older APK signed with
the development key in place. Do not uninstall a user's app automatically;
plan that transition and preserve any connection settings first.

## Desktop clients

Build each graphical client on its target operating system. The generated runners and package
scripts use the same interface, icon and light/dark theme.

```bash
# Ubuntu 24.04 build host
sudo apt-get install clang cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev libjsoncpp-dev
cd frontend && flutter pub get --enforce-lockfile && cd ..
./scripts/build-desktop.sh linux

# macOS build host, with a complete Xcode installation
./scripts/build-desktop.sh macos
```

For a single ZIP covering both Mac architectures, use the following commands
after `flutter pub get --enforce-lockfile` in `frontend/`.

```bash
flutter build macos --release --no-pub
cd ..
python3 scripts/package-desktop.py macos --universal
```

The packager strips debug symbols from the staged executable, verifies both
architectures in the app and frameworks, then signs the bundle. After unzipping,
run `codesign --verify --deep --strict CodexBridge.app` before testing it.

Local macOS builds use ad-hoc signing and do not require a developer team.
The app uses the login Keychain for saved connections, with
`MacOsOptions(usesDataProtectionKeychain: false)`. It does not enable Keychain
Sharing or require a provisioning profile. Keep this option consistent across
all storage consumers; adding `keychain-access-groups` would require Apple
development signing again. See the [storage plugin's macOS guidance](https://pub.dev/packages/flutter_secure_storage).

On macOS, debug builds launched with a desktop connection profile store only
language and theme in the app's Application Support directory. Each ad-hoc
rebuild changes the code identity. Reading the old preferences from the login
Keychain would request access again. These builds start with French and light
mode until the first local preference change. Other builds keep their existing
preference storage.

On Windows, install Flutter, Visual Studio's Desktop development with C++
workload, the Windows SDK and Inno Setup 6. Run:

```powershell
cd frontend
flutter pub get --enforce-lockfile
flutter build windows --release --no-pub
cd ..
./scripts/package-windows.ps1
```

The Windows installer includes the application-local Visual C++ runtime copied
by CMake. Preserve Microsoft's redistributable terms and the installer engine's
copyright notices. The package script checks for the required runtime DLLs.

Mac packages default to ZIP archives with ad-hoc code signatures. They require no Apple account. For an optional notarized DMG, ensure both
`CODEX_BRIDGE_MAC_SIGN_IDENTITY` and `CODEX_BRIDGE_MAC_NOTARY_PROFILE` are set.
With those configured, packaging signs nested code, creates a DMG, submits it to
Apple notarization and staples the result. For a custom notary keychain, set
`CODEX_BRIDGE_MAC_KEYCHAIN`.

Windows installers are named `unsigned` unless `CODEX_BRIDGE_WINDOWS_PFX` and
`CODEX_BRIDGE_WINDOWS_PFX_PASSWORD` are provided. Signed builds sign the app and
the installer, then verify the installer signature. Use a certificate issued
to the actual publisher.

The CI scripts have been prepared here but cannot be executed against a GitHub
repository before one is assigned. Native desktop artifacts must be built and
tested on their target OS before being advertised as available. Local builds
are not silently substituted with sample executables.

## GitHub setup, when the repository is assigned

1. Import the **sanitized source export**, not the entire private working
   directory. It excludes local configuration, history, credentials and builds.
2. Configure README links without uploading anything:

   ```bash
   python3 scripts/set-release-repository.py OWNER/REPOSITORY
   ```

3. Enable Actions and create an environment named `release`. Protect it with
   the repository's normal release-review rules.
4. Store the existing Android key in the environment's encrypted secrets:
   `ANDROID_KEYSTORE_BASE64`, `ANDROID_STORE_PASSWORD`, `ANDROID_KEY_ALIAS` and
   `ANDROID_KEY_PASSWORD`. Values come from the private publication files.
   CI refuses to generate a replacement signing key.
5. Optional Apple signing/notarization secrets: `MAC_CERTIFICATE_BASE64`,
   `MAC_CERTIFICATE_PASSWORD`, `MAC_DEVELOPER_ID`, `MAC_APPLE_ID`,
   `MAC_APP_PASSWORD` and `MAC_TEAM_ID`. Use a Developer ID organization
   certificate. The temporary CI keychain is removed after packaging.
6. Optional Windows Authenticode secrets: `WINDOWS_PFX_BASE64` and
   `WINDOWS_PFX_PASSWORD`.
7. Increment the app version and Android build number for each new release.
   Retain the publication key for updates. Create a version tag matching `frontend/pubspec.yaml` (for example `v1.0.0`).
   Run **Build release candidates** for that tag. It verifies the tag, runs
   Flutter and Go tests, and builds on native Linux/macOS/Windows runners.
8. Review the Actions artifacts and test installation on each target OS.
   `create_draft` is false by default. When enabled it creates a **draft** only,
   with corresponding sources and SHA256 checksums. Desktop builds without
   publisher certificates are included with the `unsigned` suffix. The Android
   signing key is still mandatory. Publishing the draft is a separate action.

Action revisions and MIT license texts are preserved in
`.github/actions.lock.json` and `.github/licenses/`. Toolchain versions are
pinned in the workflow; existing application dependency versions remain locked.
