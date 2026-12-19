# Codex Bridge by Connectiva

[English](README.md) · [Fonctionnalités](#fonctionnalités) · [Installation](#première-connexion) · [Guide utilisateur](docs/USAGE.fr.md) · [Paquets disponibles](docs/DOWNLOADS.md) · [GPL v3](LICENSE)

Suivez une tâche Codex depuis un autre appareil, examinez les modifications et répondez à une question sans retourner à votre poste. Le **Bridge** fonctionne sur la machine qui exécute Codex sous macOS, Ubuntu ou Windows x64 (expérimental). L’**application** réunit vos conversations du terminal et de JetBrains.

![Sur ordinateur, la liste des conversations, le plan en cours et les modifications de fichiers](docs/screenshots/fr/desktop-conversation.png)

## Fonctionnalités

| Action | Où la trouver |
| --- | --- |
| [Créer ou reprendre une conversation](docs/USAGE.fr.md#projets-et-historique) | Cliquez sur **+**, parcourez les dossiers de l’hôte et choisissez un fil ou nommez-en un nouveau. Recherchez un titre, un projet ou un chemin. Chargez les anciens messages à la demande. Ouvrez **⋮** dans le fil pour le renommer ou le fermer. |
| [Gérer les favoris](docs/USAGE.fr.md#favoris-et-alertes) | Cliquez sur l’icône du titre pour ajouter ou retirer l’étoile. Les favoris restent en tête sur tous vos appareils, les actifs puis les inactifs. Une alerte fait remonter le fil dans son groupe. Le lire conserve sa position. |
| [Retrouver les archives](docs/USAGE.fr.md#archives) | Utilisez **⋮** pour archiver ou désarchiver et l’icône près de la recherche pour changer de liste. Écrire dans une archive la réactive. **Général** propose les modes automatique, manuel ou jamais. Par défaut, le Bridge archive les fils après 14 jours d’inactivité et protège les favoris. |
| [Préparer un plan](docs/USAGE.fr.md#mode-plan) | Dans une session compatible, choisissez **Plan** ou envoyez `/plan` suivi de votre demande. Répondez aux questions, copiez ou affinez la proposition, puis cliquez sur **Implémenter le plan** quand elle vous convient. |
| [Ouvrir le terminal Codex](docs/USAGE.fr.md#terminal-codex) | Choisissez **⋮ → Commandes / · Terminal Codex**. Tapez `/` pour voir les commandes de l’hôte, dont `/model`, `/status` et `/review`. La palette change uniquement le thème du terminal. |
| [Envoyer du texte et des images](docs/USAGE.fr.md#messages-et-images) | **Entrée** envoie et **Maj+Entrée** ajoute une ligne. Joignez ou collez jusqu’à huit images, agrandissez les miniatures et copiez les réponses, les blocs de code ou l’adresse des liens. |
| [Suivre une tâche](docs/USAGE.fr.md#suivi-en-direct) | Consultez le modèle, l’activité, le temps écoulé et les étapes du plan. Guidez Codex ou interrompez-le. Remontez le fil pour suspendre le défilement automatique et cliquez sur **↓** pour le reprendre. |
| [Examiner les commandes et les fichiers](docs/USAGE.fr.md#commandes-et-fichiers) | Dépliez les commandes regroupées, copiez une commande ou sa sortie, examinez les différences ligne par ligne et ouvrez le fichier actuel en lecture seule. |
| [Répondre aux demandes](docs/USAGE.fr.md#questions-et-autorisations) | **Actions requises** compte les demandes en attente. Choisissez une réponse ou rédigez la vôtre. Vérifiez les permissions avant de les accorder ou de les refuser. Sur Linux, répondez dans Codex. |
| [Régler les alertes et gérer l’hôte](docs/USAGE.fr.md#notifications-et-préférences) | Associez vos appareils, réglez les notifications, coupez les sons de l’hôte, empêchez la veille si le système le permet ou relancez le Bridge. Le direct fonctionne sans Firebase. |

**Préférences → Documentation** donne accès à un guide hors ligne avec recherche et commandes à copier. Dans **Général**, choisissez le mode clair ou sombre et la langue de l’interface et du guide parmi le français, l’anglais, l’allemand, l’espagnol, l’italien et le néerlandais. Les conversations conservent leur langue d’origine.

## Choisir les fichiers à télécharger

<!-- RELEASE_LINK -->
[Consulter la disponibilité des paquets et leur mode d’installation](docs/DOWNLOADS.md)
<!-- /RELEASE_LINK -->

Il vous faut **un hôte et une application**. Les deux peuvent fonctionner sur le même ordinateur. L’archive de l’hôte contient le service et son installateur. L’application graphique s’installe séparément.

| Composant | Plateforme | Fin du nom du fichier |
| --- | --- | --- |
| Hôte | Mac Apple Silicon ou Intel | `backend-macos-arm64.tar.gz` ou `backend-macos-intel.tar.gz` |
| Hôte | Ubuntu Intel/AMD ou ARM | `backend-ubuntu-amd64.tar.gz` ou `backend-ubuntu-arm64.tar.gz` |
| Hôte | [Windows natif x64](#windows-natif) · expérimental | `backend-windows-amd64-unsigned.zip` |
| Hôte | [Windows avec WSL 2](#windows-avec-wsl-2) · expérimental | Archive Ubuntu correspondant à l’architecture de WSL |
| Application | Android | `android.apk` avec WireGuard intégré |
| Application | macOS 12 ou ultérieur, Apple Silicon et Intel | `macos-universal-unsigned.zip` ou un ZIP adapté au processeur |
| Application | Ubuntu 24.04 sur Intel/AMD | `ubuntu-amd64.deb` |
| Application | Windows 10/11 x64 | `windows-amd64-unsigned-setup.exe` après compilation sous Windows |
| Application | iPhone | Aucune version iOS disponible |

Consultez le fichier `SHA256SUMS` de la version pour connaître les fichiers distribués. La mention `unsigned` indique l’absence de certificat d’éditeur. Les fichiers d’une version signée peuvent aussi être proposés. Si vous avez les sources, consultez la section [Compiler en local](#compiler-en-local).

## Première connexion

### 1. Installer le Bridge sur la machine hôte

Sur Windows, choisissez [Windows natif](#windows-natif) pour les sessions PowerShell ou [WSL 2](#windows-avec-wsl-2) pour celles ouvertes dans Ubuntu.

Sur votre poste de travail, connectez-vous à Codex CLI et vérifiez que `codex app-server --help` fonctionne. Utilisez votre compte habituel. Sur Ubuntu, installez Bash, curl, lsof et OpenSSL. La vue terminal nécessite aussi Python 3.

Dans le dossier de téléchargement, vérifiez les empreintes avec `shasum -a 256 -c SHA256SUMS` sur macOS ou `sha256sum -c SHA256SUMS` sur Ubuntu. Pour un téléchargement partiel, comparez l’empreinte de chaque fichier avec la ligne correspondante.

Voici les commandes pour un Mac Apple Silicon avec la version 1.0.0. Adaptez le nom de l’archive à votre machine.

```bash
tar -xzf codex-bridge-1.0.0-backend-macos-arm64.tar.gz
cd codex-bridge-1.0.0
./codex-bridge install
./codex-bridge status
./codex-bridge dashboard
```

L’installateur crée un jeton privé, installe les hooks Codex et met à jour le profil de votre shell. Il configure aussi IntelliJ, sauf si vous passez l’option `--skip-intellij`. Relancez l’IDE et ouvrez une nouvelle session Codex pour charger les hooks. Examinez-les avec `/hooks` si Codex le demande. Depuis un nouveau terminal, `codex-bridge dashboard` fonctionne dans tous les dossiers.

**Vérifier les autorisations.** L’installation lance `codex-bridge doctor` (sous Windows, `.\codex-bridge.exe doctor`). L’échec d’un contrôle obligatoire interrompt l’installation. Les avertissements indiquent les fonctions facultatives ou les actions à effectuer, comme se connecter à Codex et approuver les hooks. Avec `--no-start`, relancez le contrôle après le démarrage de l’hôte. Sur le client, autorisez la caméra, le VPN et les notifications au moment de les utiliser.

**Mises à jour du serveur Codex.** Dans **Préférences → Maintenance**, consultez les versions de la CLI et du serveur, la date et le résultat du dernier contrôle. Par défaut, l’hôte lit les versions au démarrage et recherche une version stable du serveur toutes les 24 h, même si l’application est fermée. Sélectionnez **Mettre à jour maintenant** pour un contrôle manuel. Le Bridge attend la fin des tâches et la résolution des demandes. Il ferme ses propres terminaux, lance la mise à jour puis les rouvre sur les mêmes conversations, même si la mise à jour échoue. Le texte non envoyé dans le terminal peut être perdu. Désactivez les contrôles automatiques pour passer en mode manuel dans le Bridge. Le [mécanisme intégré à Codex](https://github.com/openai/codex/blob/main/codex-rs/app-server-daemon/README.md) reste indépendant. La CLI se met à jour séparément.

Pour [diagnostiquer Git](docs/OPERATIONS.fr.md#vérifier-la-machine-hôte), lancez `codex-bridge doctor --git` depuis un dépôt de confiance dans la session concernée. Seule cette option contacte `origin`. Elle vérifie la lecture. Les droits de publication et de fusion dépendent du dépôt et des règles de branche.

### 2. Associer un appareil

**Android.** Installez l’APK signé. Dans le tableau de bord de l’hôte, appuyez sur **a** et nommez votre appareil. Ouvrez **Préférences → Connexion → Scanner la configuration**, scannez le QR code et acceptez la demande VPN. Générez un QR code par appareil. Il contient des identifiants d’accès. Gardez-le privé et masquez-le après utilisation.

**Mac.** Décompressez le ZIP universel ou celui adapté à votre processeur et déplacez `CodexBridge.app` dans Applications. Si macOS signale un développeur non identifié, vérifiez l’origine et l’empreinte du fichier avant de suivre les [instructions d’Apple](https://support.apple.com/fr-fr/guide/mac-help/mh40616/mac).

**Windows.** Le ZIP de l’hôte contient uniquement le service en ligne de commande. Si l’installateur est absent de `SHA256SUMS`, [compilez le client sous Windows](#compiler-en-local) ou utilisez un autre appareil. Vérifiez l’installateur avec `Get-FileHash .\codex-bridge-1.0.0-windows-amd64-unsigned-setup.exe -Algorithm SHA256` dans PowerShell. Comparez le résultat avec la ligne correspondante de `SHA256SUMS`, puis ouvrez l’installateur. [Smart App Control](https://support.microsoft.com/en-us/windows/smart-app-control-frequently-asked-questions-285ea03d-fa88-4d56-882e-6698afdb7003) ou votre organisation peuvent bloquer le lancement. Gardez les protections du système actives.

**Ubuntu.** Lancez `sudo apt install ./codex-bridge-1.0.0-ubuntu-amd64.deb` depuis le dossier de téléchargement, puis `codex-bridge-app`.

**Connexion sur ordinateur.** Dans **Préférences → Connexion**, indiquez `http://127.0.0.1:8786` si le Bridge tourne sur ce poste. Entrez le jeton partagé du tableau de bord (**t** pour le révéler, **c** pour le masquer), activez la connexion et enregistrez.

Sur un autre ordinateur, vous pouvez ouvrir un tunnel SSH vers l’hôte. Remplacez `user@host` par votre destination SSH, laissez la commande active et utilisez la même URL locale dans l’application.

```bash
ssh -N -o ExitOnForwardFailure=yes -L 127.0.0.1:8786:127.0.0.1:8786 user@host
```

Gardez le port 8786 sur la boucle locale. Pour un accès Android à distance, le point d’accès WireGuard doit être joignable en UDP, sur le port 51820 par défaut. Consultez le [guide réseau et dépannage](docs/OPERATIONS.fr.md).

### 3. Vérifier le fonctionnement

Le statut du Bridge doit indiquer **Disponible**. Cliquez sur **+**, choisissez un projet et ouvrez une conversation existante ou créez-en une. Si la liste est vide, vérifiez **Préférences → Général → Dossiers de projets** ou parcourez les dossiers de l’hôte. Un Bridge connecté peut n’avoir aucune conversation active.

**Firebase est facultatif.** L’APK public reçoit les mises à jour en direct quand l’application est ouverte. Les notifications Android en arrière-plan nécessitent une compilation avec votre configuration Firebase et un compte de service sur l’hôte. [Configurer les notifications](docs/USAGE.fr.md#configuration).

### Windows natif

Pour les sessions Codex lancées sur **Windows 10 (1809 ou ultérieur) ou 11 x64**, utilisez l’hôte Windows expérimental. Connectez-vous à Codex CLI sous Windows. Dans le dossier de téléchargement, ouvrez PowerShell sans droits administrateur. Vérifiez que la commande du service Codex est disponible et calculez l’empreinte du ZIP.

```powershell
codex app-server daemon --help
Get-FileHash .\codex-bridge-1.0.0-backend-windows-amd64-unsigned.zip -Algorithm SHA256
```

Comparez le résultat à la ligne correspondante dans `SHA256SUMS`. Le ZIP ne porte pas de signature d’éditeur. Continuez uniquement si les empreintes correspondent et si vous faites confiance à la source. Conservez le dossier extrait à cet emplacement.

```powershell
Expand-Archive .\codex-bridge-1.0.0-backend-windows-amd64-unsigned.zip -DestinationPath "$env:LOCALAPPDATA\CodexBridgeHost"
cd "$env:LOCALAPPDATA\CodexBridgeHost\codex-bridge"
.\codex-bridge.exe install
.\codex-bridge.exe status
.\codex-bridge.exe dashboard
```

Si l’installateur ne trouve pas Codex, affectez le chemin complet de `codex.exe` à `$env:CODEX_REAL_BIN` avant l’installation ou le démarrage. L’installation lance le service Codex et le Bridge sous votre compte. Depuis votre dossier de projet, ouvrez une session sur ce service avec `codex --remote unix://`. [Associez ensuite l’application](#2-associer-un-appareil).

- Après une nouvelle ouverture de session Windows, lancez `.\codex-bridge.exe start` depuis le dossier extrait. Le démarrage est manuel.
- Utilisez `.\codex-bridge.exe restart` pour redémarrer l’hôte. Avant une mise à jour, lancez `.\codex-bridge.exe stop`, remplacez le dossier extrait et relancez `install`. Les associations restent dans `$HOME\.config\codex-bridge`. En cas d’échec au démarrage, consultez `broker.log` dans ce dossier.
- L’installation conserve vos réglages d’IDE et vos hooks. La commande facultative `.\codex-bridge.exe configure-codex` modifie les instructions et les hooks de Codex. Le blocage de la mise en veille est indisponible sur Windows.
- Pour les sessions dans WSL, arrêtez d’abord l’hôte Windows pour éviter un conflit de ports, puis suivez la procédure Linux ci-dessous.

### Windows avec WSL 2

La procédure utilise l’hôte Linux. Codex et le Bridge doivent tourner dans **la même distribution Ubuntu**. Les sessions ouvertes dans PowerShell avec Codex pour Windows restent séparées.

Dans PowerShell, vérifiez les distributions avec `wsl -l -v`. Si nécessaire, [installez WSL 2](https://learn.microsoft.com/fr-fr/windows/wsl/install) avec `wsl --install -d Ubuntu-24.04` en tant qu’administrateur. Redémarrez si demandé et créez votre utilisateur Ubuntu.

Dans Ubuntu, installez la version Linux de Codex CLI et connectez-vous. Placez l’archive Ubuntu vérifiée dans votre dossier personnel Linux (`~`). Utilisez `amd64` pour `x86_64` ou `arm64` pour `aarch64`.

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

Gardez Ubuntu ouvert. Après un arrêt de WSL, ouvrez Ubuntu et lancez `~/.local/bin/codex-bridge start` si nécessaire. Depuis PowerShell, vérifiez le port avec `Test-NetConnection 127.0.0.1 -Port 8786`. Connectez ensuite [l’application Windows](#2-associer-un-appareil) à `http://127.0.0.1:8786` avec le jeton du tableau de bord. En cas d’échec, vérifiez [le réseau WSL](https://learn.microsoft.com/fr-fr/windows/wsl/networking). Ne publiez pas ce port sur le réseau. Ce parcours expérimental couvre la connexion locale au PC. L’accès Android distant via WireGuard nécessite une configuration UDP distincte.

## Utiliser l’application

| Tablette · conversation ouverte | Tablette · panneau des conversations |
| --- | --- |
| <img src="docs/screenshots/fr/tablet-conversation.png" width="350" alt="Conversation en plein écran sur tablette"> | <img src="docs/screenshots/fr/tablet-conversations-panel.png" width="350" alt="Panneau des conversations ouvert sur tablette"> |

| Mobile · liste | Mobile · mode sombre | Mobile · nouvelle conversation |
| --- | --- | --- |
| <img src="docs/screenshots/fr/mobile-conversations.png" width="240" alt="Liste des conversations"> | <img src="docs/screenshots/fr/mobile-conversation-dark.png" width="240" alt="Conversation en mode sombre"> | <img src="docs/screenshots/fr/mobile-new-conversation.png" width="240" alt="Choix du projet et de la conversation"> |

Les captures utilisent des conversations fictives. Le [guide illustré](docs/USAGE.fr.md) présente aussi le fichier complet, les préférences et la documentation hors ligne.

## Compiler en local

L’hôte nécessite Go 1.26 ou plus récent. Le client utilise Flutter 3.47.1 et les versions de dépendances verrouillées dans le projet. Installez les outils natifs de la plateforme ciblée. Pour Android, prévoyez le JDK 17 et le SDK Android 37. Depuis le dossier des sources, exécutez les commandes suivantes.

```bash
go -C backend test ./...
./codex-bridge install
cd frontend
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
cd ..
```

Sous Windows, remplacez les deux premières commandes par `go -C backend test .` puis `go -C backend build -tags purego -trimpath -o codex-bridge.exe .`. Lancez les [commandes d’installation](#windows-natif) depuis `backend`, sans extraire de ZIP. Ignorez les commandes de l’hôte si vous en avez déjà un. Choisissez ensuite la compilation correspondant à votre plateforme.

| Plateforme | Commande depuis la racine des sources |
| --- | --- |
| APK Android de développement | `./scripts/build-android.sh --debug --no-pub` |
| macOS avec Xcode | `./scripts/build-desktop.sh macos` |
| Ubuntu 24.04 | `./scripts/build-desktop.sh linux` |
| Windows avec Visual Studio C++ et Inno Setup | Dans PowerShell, exécutez `cd frontend`, puis `flutter build windows --release --no-pub`, `cd ..` et `./scripts/package-windows.ps1` |

[Compilation et signature](docs/RELEASING.md) · [Exporter des sources propres](OPEN_SOURCE.md) · [Distribution](DISTRIBUTION.md)

Pour régénérer les captures, lancez `flutter test tool/capture_readme.dart` dans `frontend`. Puis lancez `./scripts/preview-readme.sh` à la racine pour consulter le rendu Markdown en local.

## Licence

Copyright © 2026 L’auteur de Codex Bridge. Code distribué sous [GNU General Public License, version 3 uniquement](LICENSE) (`GPL-3.0-only`). Consultez les [mentions tierces](frontend/THIRD_PARTY_NOTICES.md) pour les bibliothèques, polices et autres ressources.
