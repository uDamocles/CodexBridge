# Codex Bridge by Connectiva

[Français](README.fr.md) · [Features](#what-you-can-do) · [Setup](#first-connection) · [User guide](docs/USAGE.md) · [Packages](docs/DOWNLOADS.md) · [GPL v3](LICENSE)

Follow a Codex task from another device, review the files it changed and answer a question without returning to your workstation. The **Bridge** runs alongside Codex on macOS, Ubuntu or Windows x64 (experimental). The **client** shows your terminal and JetBrains sessions in one place.

![Desktop view showing the conversation list, a task plan and a file diff](docs/screenshots/en/desktop-conversation.png)

## What you can do

| Task | Where to start |
| --- | --- |
| [Create or resume a conversation](docs/USAGE.md#projects-and-history) | Select **+** and browse folders on the host. Pick a thread or give a new one a name. Search by title, project or path. Load older messages on demand. Open **⋮** in a thread to rename or close it. |
| [Keep favorites in sight](docs/USAGE.md#favorites-and-alerts) | Click the icon beside a title to toggle its star. Favorites stay at the top across devices, active first and then inactive. A new alert moves a thread to the top of its group. Reading it keeps it there. |
| [Manage archives](docs/USAGE.md#archives) | Use **⋮** to archive or restore. The archive icon beside search switches lists. Sending a message restores a thread. Choose automatic, manual or never in **General**. The default is 14 days of inactivity, with favorites protected. |
| [Plan before making changes](docs/USAGE.md#plan-mode) | In a compatible session, select **Plan** or send `/plan` with a request. Answer questions, copy or refine the proposal, then select **Implement plan** when ready. |
| [Use the Codex terminal](docs/USAGE.md#codex-terminal) | Open **⋮ → Slash commands · Codex terminal**. Type `/` to see the host’s commands, such as `/model`, `/status` and `/review`. The palette sets a separate terminal theme. |
| [Send text and images](docs/USAGE.md#messages-and-images) | **Enter** sends and **Shift+Enter** adds a line. Attach or paste up to eight images, open thumbnails to zoom, and copy formatted replies, individual code blocks or link addresses. |
| [Follow work in progress](docs/USAGE.md#live-activity) | Check the model, activity, timer and plan steps. Guide or interrupt the task. Scroll up to pause automatic scrolling, then use **↓** to catch up. |
| [Review commands and files](docs/USAGE.md#commands-and-files) | Expand grouped commands, copy a command or its output, inspect a line-by-line diff and open the current file read-only. |
| [Answer requests](docs/USAGE.md#questions-and-approvals) | **Actions required** counts pending requests. Choose an answer or write your own. Review permissions before granting or declining them. On Linux, respond in Codex. |
| [Configure alerts and the host](docs/USAGE.md#notifications-and-preferences) | Pair devices, control notifications, mute host sounds, prevent sleep where supported or restart the Bridge. Live updates work without Firebase. |

**Preferences → Documentation** includes an offline, searchable guide with copyable commands. Choose light or dark mode and English, French, German, Spanish, Italian or Dutch in **General**. Conversation content stays in its original language.

## Choose a package

<!-- RELEASE_LINK -->
[Check package availability and installation instructions](docs/DOWNLOADS.md)
<!-- /RELEASE_LINK -->

You need **one host and one client**. They can run on the same computer. A host archive contains the service and installer. It does not install a graphical app.

| What you need | Platform | File to look for |
| --- | --- | --- |
| Host | Mac with Apple silicon or Intel | `backend-macos-arm64.tar.gz` or `backend-macos-intel.tar.gz` |
| Host | Ubuntu on Intel/AMD or ARM | `backend-ubuntu-amd64.tar.gz` or `backend-ubuntu-arm64.tar.gz` |
| Host | [Native Windows x64](#native-windows) · experimental | `backend-windows-amd64-unsigned.zip` |
| Host | [Windows with WSL 2](#windows-with-wsl-2) · experimental | Ubuntu archive matching the WSL architecture |
| Client | Android | `android.apk` with built-in WireGuard |
| Client | macOS 12+ on Apple silicon or Intel | `macos-universal-unsigned.zip` or a ZIP for your processor |
| Client | Ubuntu 24.04 on Intel/AMD | `ubuntu-amd64.deb` |
| Client | Windows 10/11 x64 | `windows-amd64-unsigned-setup.exe` when built on Windows |
| Client | iPhone | No iOS build available |

Names above are suffixes. Use the files listed in the version’s `SHA256SUMS`. Files marked `unsigned` have no verified publisher certificate. Signed packages may also be available. For a source checkout, [build locally](#build-locally).

## First connection

### 1. Install the host

On Windows, choose [native Windows](#native-windows) for PowerShell sessions or [WSL 2](#windows-with-wsl-2) for Ubuntu sessions.

On the computer where you work, sign in to Codex CLI and check that `codex app-server --help` works. Use your normal user account. On Ubuntu, install Bash, curl, lsof and OpenSSL. The terminal view also uses Python 3.

From the directory containing the release files, verify the checksums. On macOS run `shasum -a 256 -c SHA256SUMS`. On Ubuntu run `sha256sum -c SHA256SUMS`. If you only downloaded one archive, compare its individual digest with the matching line.

For example, on an Apple silicon Mac with version 1.0.0, run the following. Substitute the host archive you chose above.

```bash
tar -xzf codex-bridge-1.0.0-backend-macos-arm64.tar.gz
cd codex-bridge-1.0.0
./codex-bridge install
./codex-bridge status
./codex-bridge dashboard
```

The installer creates a private token, sets up Codex hooks and updates your shell profile. It also configures IntelliJ unless you pass `--skip-intellij`. Restart the IDE and open a new Codex session to load the hooks. Review them with `/hooks` if requested. In a new shell use `codex-bridge dashboard` from any directory.

**Check permissions.** Installation runs `codex-bridge doctor` (Windows uses `.\codex-bridge.exe doctor`). A failed required check stops installation. Warnings identify optional features or actions such as signing in and approving hooks. With `--no-start`, repeat the check after starting the host. Approve camera, VPN and notification requests on the client when needed.

**Codex server updates.** Under **Preferences → Maintenance**, view the CLI and server versions, the last check and its result. By default the host reads local versions on startup and checks for a stable server update every 24 hours, even with the client closed. Select **Update now** for a manual check. Bridge waits for tasks to finish and pending requests to be resolved. It closes its own terminals, runs the update and reopens them on the same conversations, even if the update fails. Unsent terminal input may be lost. Disable automatic checks here to use only manual checks through Bridge. The [built-in Codex updater](https://github.com/openai/codex/blob/main/codex-rs/app-server-daemon/README.md) runs independently. Update your CLI separately.

To diagnose Git, run `codex-bridge doctor --git` from a trusted checkout in the session that has trouble. Only this option contacts `origin`. It checks read access. Push and merge permissions depend on your repository and branch rules.

### 2. Connect the client

**Android.** Install the signed APK. In the host dashboard press **a** and name the device. Open **Preferences → Connection → Scan configuration**, scan the QR code and accept the VPN prompt. Use a separate QR code for every device. The QR contains credentials. Keep it private and close it after scanning.

**Mac.** Extract the universal ZIP or the ZIP for your processor and move `CodexBridge.app` to Applications. If macOS warns about an unidentified developer, check the download source and checksum before following [Apple’s instructions](https://support.apple.com/guide/mac-help/mh40616/mac).

**Windows.** The host ZIP contains only the command-line service. If the installer is missing from `SHA256SUMS`, [build the client on Windows](#build-locally) or connect from another device. To verify the installer in PowerShell, run `Get-FileHash .\codex-bridge-1.0.0-windows-amd64-unsigned-setup.exe -Algorithm SHA256`. Compare the result with the matching line in `SHA256SUMS` before opening the installer. [Smart App Control](https://support.microsoft.com/en-us/windows/smart-app-control-frequently-asked-questions-285ea03d-fa88-4d56-882e-6698afdb7003) or your organization may block it. Keep system protections enabled.

**Ubuntu.** Run `sudo apt install ./codex-bridge-1.0.0-ubuntu-amd64.deb` from the download directory, then run `codex-bridge-app`.

**Desktop connection.** Under **Preferences → Connection**, enter `http://127.0.0.1:8786` for a local host, enter the shared token from the dashboard (**t** to reveal, **c** to hide), enable the connection and save.

For a separate desktop computer, keep an SSH tunnel to your host open. Replace `user@host` with your own SSH destination and use the same local URL in the client.

```bash
ssh -N -o ExitOnForwardFailure=yes -L 127.0.0.1:8786:127.0.0.1:8786 user@host
```

Keep port 8786 on loopback. For remote Android access the WireGuard endpoint must be reachable over UDP, normally port 51820. [Network and host troubleshooting](docs/OPERATIONS.fr.md) is available in French.

### 3. Check that it works

The status should read **Available**. Click **+**, choose a project and open an existing thread or start a new one. If the list is empty, check **Preferences → General → Project folders** or browse to the project on the host. A missing conversation does not always mean a lost connection.

**Firebase is optional.** The public APK uses live updates while open. Android background alerts require a separate build with your Firebase configuration and a service account on the host. [Configure notifications](docs/USAGE.md#configuration).

### Native Windows

For Codex sessions started on **Windows 10 (1809 or later) or 11 x64**, use the experimental Windows host. Sign in to the native Codex CLI. Open PowerShell as your regular user in the download folder. Check that the CLI supports its daemon and verify the ZIP before running it.

```powershell
codex app-server daemon --help
Get-FileHash .\codex-bridge-1.0.0-backend-windows-amd64-unsigned.zip -Algorithm SHA256
```

Compare the hash with the matching line in `SHA256SUMS`. The ZIP has no publisher signature. Only continue if the hash matches and you trust the source. Keep the extracted folder in place.

```powershell
Expand-Archive .\codex-bridge-1.0.0-backend-windows-amd64-unsigned.zip -DestinationPath "$env:LOCALAPPDATA\CodexBridgeHost"
cd "$env:LOCALAPPDATA\CodexBridgeHost\codex-bridge"
.\codex-bridge.exe install
.\codex-bridge.exe status
.\codex-bridge.exe dashboard
```

If the installer cannot locate Codex, set `$env:CODEX_REAL_BIN` to the full path of `codex.exe` before installing or starting. The installer starts the Codex daemon and the Bridge under your account. From your project folder, run `codex --remote unix://` to open a session on that daemon. [Connect the client](#2-connect-the-client) separately.

- After signing back in, run `.\codex-bridge.exe start` from the extracted folder. There is no automatic startup task.
- Use `.\codex-bridge.exe restart` to restart the host. Run `.\codex-bridge.exe stop` before replacing the folder during an upgrade. Run `install` again to reuse the private pairing data in `$HOME\.config\codex-bridge`. Check `broker.log` there if startup fails.
- Installation leaves your IDE and hooks unchanged. The optional `.\codex-bridge.exe configure-codex` command modifies your Codex instructions and hooks. Sleep prevention is unavailable on Windows.
- For sessions inside WSL, stop the Windows host first to avoid port conflicts and use the Linux procedure below.

### Windows with WSL 2

This setup uses the Linux host. Run Codex and Bridge in **the same Ubuntu distribution**. Native Windows Codex sessions started in PowerShell remain separate.

In PowerShell, check installed distributions with `wsl -l -v`. If needed, [install WSL 2](https://learn.microsoft.com/windows/wsl/install) with `wsl --install -d Ubuntu-24.04` as administrator. Restart if prompted and create a Linux user.

Inside Ubuntu, install the Linux Codex CLI and sign in. Copy the verified Ubuntu archive to your Linux home directory (`~`). Use `amd64` for `x86_64` or `arm64` for `aarch64`.

```bash
cd ~
sudo apt update
sudo apt install curl lsof openssl python3 procps
codex app-server --help
arch=$(dpkg --print-architecture)
tar -xzf "codex-bridge-1.0.0-backend-ubuntu-$arch.tar.gz"
cd codex-bridge-1.0.0
./codex-bridge install --skip-intellij
./codex-bridge status
./codex-bridge dashboard
```

Keep Ubuntu open. After a WSL shutdown, open Ubuntu and run `~/.local/bin/codex-bridge start` if needed. From PowerShell, check `Test-NetConnection 127.0.0.1 -Port 8786`. Connect the [Windows client](#2-connect-the-client) to `http://127.0.0.1:8786` using the dashboard token. If the test fails, check [WSL networking](https://learn.microsoft.com/windows/wsl/networking). Keep this port off the public network. This experimental setup covers local desktop access. Remote Android access via WireGuard needs separate UDP routing.

## Using the app

| Tablet · open conversation | Tablet · conversation panel |
| --- | --- |
| <img src="docs/screenshots/en/tablet-conversation.png" width="350" alt="Full tablet conversation"> | <img src="docs/screenshots/en/tablet-conversations-panel.png" width="350" alt="Tablet conversation panel"> |

| Mobile · inbox | Mobile · dark mode | Mobile · new conversation |
| --- | --- | --- |
| <img src="docs/screenshots/en/mobile-conversations.png" width="240" alt="Conversation list"> | <img src="docs/screenshots/en/mobile-conversation-dark.png" width="240" alt="Conversation in dark mode"> | <img src="docs/screenshots/en/mobile-new-conversation.png" width="240" alt="Project and conversation selection"> |

The screenshots use sample conversations. The [illustrated guide](docs/USAGE.md) also shows the full-file viewer, preferences and offline documentation.

## Build locally

Use Go 1.26 or later for the host. The client uses Flutter 3.47.1 with the committed lockfile. Install the native toolchain for your target. Android builds use JDK 17 and Android SDK 37. Run from the source directory.

```bash
go -C backend test ./...
./codex-bridge install
cd frontend
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
cd ..
```

On Windows, replace the first two commands with `go -C backend test .` and `go -C backend build -tags purego -trimpath -o codex-bridge.exe .`. Run the [native installation commands](#native-windows) from `backend`, skipping ZIP extraction. Skip host commands if you have a host already. Choose one client build on the corresponding platform.

| Platform | Command from the source directory |
| --- | --- |
| Android development APK | `./scripts/build-android.sh --debug --no-pub` |
| macOS with Xcode | `./scripts/build-desktop.sh macos` |
| Ubuntu 24.04 | `./scripts/build-desktop.sh linux` |
| Windows with Visual Studio C++ and Inno Setup | `cd frontend`, then `flutter build windows --release --no-pub`, then `cd ..` and `./scripts/package-windows.ps1` in PowerShell |

[Build and sign releases](docs/RELEASING.md) · [Prepare a clean source archive](OPEN_SOURCE.md) · [Distribution guide](DISTRIBUTION.md)

To regenerate the screenshots, run `flutter test tool/capture_readme.dart` inside `frontend`. Run `./scripts/preview-readme.sh` from the project root for the local Markdown viewer.

## License

Copyright © 2026 The author of Codex Bridge. Distributed under the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`). See [third-party notices](frontend/THIRD_PARTY_NOTICES.md) for libraries, fonts and other resources.
