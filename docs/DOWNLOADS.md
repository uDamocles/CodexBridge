# Choose your download

[English installation guide](../README.md#first-connection) · [Installation en français](../README.fr.md)

The local release is prepared for distribution. No public download page has been assigned yet.
Use the files named in `SHA256SUMS` for your version. Install one host and at least one client.
You can install both on the same computer.

| Component | Platform | File suffix | Availability |
| --- | --- | --- | --- |
| Host service | macOS Apple silicon or Intel | `backend-macos-arm64.tar.gz` or `backend-macos-intel.tar.gz` | Included |
| Host service | Ubuntu x64 or ARM64 | `backend-ubuntu-amd64.tar.gz` or `backend-ubuntu-arm64.tar.gz` | Included |
| Host service | [Native Windows x64](../README.md#native-windows) | `backend-windows-amd64-unsigned.zip` | Included, experimental |
| Host service | [Windows with Ubuntu in WSL 2](../README.md#windows-with-wsl-2) | Ubuntu host archive | Experimental, WSL sessions only |
| Client | Android | `android.apk` | Signed APK included |
| Client | Ubuntu 24.04 x64 | `ubuntu-amd64.deb` | Install with APT if listed in the manifest |
| Client | macOS 12+ | `macos-universal-unsigned.zip` for Apple silicon and Intel | Alternatively, use the matching `arm64` or `intel` ZIP if listed |
| Client | Windows 10/11 x64 | `windows-amd64-unsigned-setup.exe` | Requires a separate Windows build. Check `SHA256SUMS` before downloading |
| Client | iPhone | — | No iOS target in this version |
| Source | All platforms | `source.tar.gz` | Included |

On Ubuntu, install the package with `sudo apt install ./codex-bridge-1.0.0-ubuntu-amd64.deb`.
Run `codex-bridge-app` in a graphical session with an unlocked Secret Service keyring.
The separate `codex-bridge` command controls the host.

**En français.** La liste des fichiers effectivement fournis figure dans `SHA256SUMS`.
Installez le service sur la machine qui exécute Codex. Sur Mac, le ZIP universel contient l’application pour Apple Silicon et Intel.
Le paquet Ubuntu `.deb` installe l’interface. Lancez-la avec `codex-bridge-app` dans une session graphique avec un trousseau déverrouillé.
Les archives `backend` installent le service. Les clients Windows et macOS peuvent être fournis sans certificat d’éditeur. Pour héberger le Bridge sous Windows, choisissez [Windows natif](../README.fr.md#windows-natif) ou la [procédure WSL 2](../README.fr.md#windows-avec-wsl-2). Il n’existe pas encore de version iPhone.

The Windows host ZIP contains the command-line service. Install the separate
desktop client to use the graphical interface, or connect an existing client.
Choose the host that runs in the same environment as Codex.

Linux does not provide the app's local-authentication plugin. Approval responses
are handled in the native Codex terminal or the original session; the app never
silently substitutes a successful biometric check. Built-in WireGuard and
Firebase background notifications remain Android-specific. Other desktop
connections need a local Bridge, an external VPN, or an authenticated SSH tunnel.
Do not expose the unencrypted local API directly to the Internet.

Public Android packages contain no personal Firebase configuration. Live
updates work while the app is open. They use a publication key kept outside the
checkout; development APKs retain their existing key.

Every publication bundle includes its corresponding source archive, GPL v3,
third-party notices and SHA256 checksums. Desktop packages without a verified publisher are marked
`unsigned`. They can be attached to a draft after installation checks. If an
optional signing identity is configured, look for a macOS `.dmg` or Windows
`windows-amd64-setup.exe`. Check the package origin and checksum before opening.
See the [desktop instructions](../README.md#2-connect-the-client) for OS warnings.

See [the release guide](RELEASING.md) to prepare assets locally and activate the
native build workflow once a repository has been assigned.
