# Pack de distribution Codex Bridge

Ce dossier est autonome : transmettez-le en entier à la personne qui doit
installer Codex Bridge. Il ne contient ni jeton, ni clé privée, ni configuration
d’appareil provenant de la machine qui l’a construit.

[English setup guide](README.md) · [Installation en français](README.fr.md)

## Licence

Le code est distribué sous GNU GPL version 3 uniquement (`GPL-3.0-only`).
Le texte complet figure dans `LICENSE`. Toute redistribution des binaires
doit respecter les modalités de mise à disposition des sources correspondantes.
Les composants tiers conservent leurs licences, détaillées dans
`THIRD_PARTY_NOTICES.md`.

## Contenu

Consultez `SHA256SUMS` pour identifier les fichiers présents et vérifier leurs empreintes. Le manifeste `manifest.json` précise le numéro de compilation et les applications disponibles dans un export public.

| Composant | Fichier |
| --- | --- |
| Hôte Mac Apple Silicon ou Intel | `codex-bridge-@VERSION@-backend-macos-arm64.tar.gz` ou `codex-bridge-@VERSION@-backend-macos-intel.tar.gz` |
| Hôte Ubuntu Intel/AMD ou ARM 64 bits | `codex-bridge-@VERSION@-backend-ubuntu-amd64.tar.gz` ou `codex-bridge-@VERSION@-backend-ubuntu-arm64.tar.gz` |
| Hôte Windows x64 expérimental | `codex-bridge-@VERSION@-backend-windows-amd64-unsigned.zip` |
| Application Android | `codex-bridge-@VERSION@-android.apk` |
| Application macOS, si fournie | `codex-bridge-@VERSION@-macos-universal-unsigned.zip` |
| Application Ubuntu, si fournie | `codex-bridge-@VERSION@-ubuntu-amd64.deb` |
| Sources correspondantes | `codex-bridge-@VERSION@-source.tar.gz` |

Le [guide complet](docs/OPERATIONS.fr.md) détaille la configuration et le dépannage. Les instructions pour [compiler le client Windows](README.fr.md#compiler-en-local) sont disponibles dans le README. Il n’existe pas encore de client iOS.

## Installation rapide

**Windows x64.** Suivez le [guide PowerShell](README.fr.md#windows-natif) pour installer le service natif ou le [guide WSL 2](README.fr.md#windows-avec-wsl-2) pour une session Codex sous Ubuntu.

**macOS et Ubuntu.** L’hôte doit disposer de Codex CLI configuré, de Bash, curl, lsof et OpenSSL.
Vérifiez que `codex app-server --help` fonctionne.

1. Vérifiez les fichiers depuis ce dossier :

   ```bash
   # macOS
   shasum -a 256 -c SHA256SUMS

   # Ubuntu
   sha256sum -c SHA256SUMS
   ```

2. Choisissez l’archive correspondant à la machine, extrayez-la, puis lancez :

   ```bash
   cd codex-bridge-@VERSION@
   chmod +x codex-bridge
   ./codex-bridge install
   ```

3. Redémarrez complètement IntelliJ lorsque l’installateur le demande.
4. Dans un nouveau terminal, lancez `codex-bridge dashboard`.

**Client Mac.** Le ZIP universel fonctionne sur Apple Silicon et Intel à partir de macOS 12. Vérifiez sa provenance et son empreinte avant de le décompresser, puis déplacez `CodexBridge.app` dans Applications. Le paquet `unsigned` ne possède pas de certificat d’éditeur. Suivez le [guide de connexion](README.fr.md#2-associer-un-appareil) pour autoriser son ouverture et configurer le service.

**Android.** Installez l’APK. Dans le tableau de bord, appuyez sur `a`, nommez
l’appareil puis scannez le QR code dans les préférences de connexion.

**Ubuntu 24.04 x64.** Si le paquet est fourni, lancez
`sudo apt install ./codex-bridge-@VERSION@-ubuntu-amd64.deb` depuis le dossier
de téléchargement, puis `codex-bridge-app`. Utilisez l’adresse
`http://127.0.0.1:8786` pour un service local et le jeton du tableau de bord.
Pour une machine distante, suivez le [guide de connexion](README.fr.md).

Pour recevoir les alertes lorsque l’application est fermée, l’APK doit avoir
été construite avec la configuration Firebase du projet et la machine hôte doit
recevoir séparément, par un canal sûr, le fichier privé
`firebase-service-account.json`. Placez-le en mode `600` dans
`~/.config/codex-bridge/`, redémarrez le backend puis ouvrez une fois
l’application afin d’enregistrer l’appareil. Ce secret n’est volontairement
pas inclus dans le pack de distribution. Le fonctionnement au premier plan et
le tunnel WireGuard n’en dépendent pas.

Consultez `GUIDE_COMPLET.md` avant d’ouvrir le service vers Internet. Il décrit
notamment la redirection UDP `51820`, les pare-feu, les VPN avec *kill switch*,
les conditions de démarrage et la procédure complète pour macOS et Ubuntu.

## Important

- N’envoyez jamais vos fichiers `bridge.token`, `wireguard.json` ou les clés
  privées de vos appareils dans ce pack. La clé de compte de service Firebase
  doit uniquement être transférée à l’administrateur de la machine par un
  canal secret distinct.
- Le destinataire n’a besoin ni des sources, ni de Go, ni de Flutter, ni d’une
  installation WireGuard séparée.
- La préparation publique utilise `scripts/prepare-public-release.sh`, une clé
  de publication persistante et aucune configuration Firebase personnelle.
  Les builds de développement conservent leur ancienne clé et doivent être
  distingués des paquets publics. Le paquet public est vérifié avec `apksigner`.
