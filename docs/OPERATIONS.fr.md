> Configuration portable et préparation open source : voir [OPEN_SOURCE.md](../OPEN_SOURCE.md).
> Les paramètres locaux sont dans `config/local.json`, exclu du code public.

# Codex Bridge — Guide d’exploitation

Codex Bridge affiche sur ordinateur, tablette ou appareil Android les conversations **Codex**
ouvertes dans AI Assistant sur IntelliJ ainsi que les conversations lancées
avec la commande `codex` dans un terminal. Il permet de suivre plusieurs
conversations et plusieurs projets. Les conversations IntelliJ et les consoles
connectées au serveur partagé Codex sont pilotables depuis l’appareil :
instructions, images, guidage en cours de travail, interruption, autorisations
et réponses aux questions. Codex Bridge ne donne pas
accès aux autres modèles propres à JetBrains AI Assistant.

Une seule connexion suffit pour tous les projets ouverts dans IntelliJ. Lorsqu’une conversation signale une action requise, un appui sur sa tuile ouvre directement la demande la plus ancienne. Dans une conversation, le volet repliable **Plan en cours** reprend les étapes et leur avancement en direct. Chaque carte **Codex** possède un bouton permettant de copier son message complet dans le presse-papiers. Le trombone du champ de saisie permet de joindre une image (JPEG, PNG, GIF ou WebP, 8 Mo maximum) au prompt, comme dans IntelliJ. Le menu d’actions permet de renommer la conversation sur tous les appareils ou de la fermer sans fermer IntelliJ ni interrompre le travail sur la machine hôte. Une notification de tâche terminée est automatiquement retirée dès que cette conversation est ouverte ou qu’un nouveau tour y commence.

Sur Android, quand l’application est au premier plan, les conversations sont synchronisées
en direct dans le tunnel privé. Dès qu’elle passe en arrière-plan, Codex Bridge
ferme le flux SSE et le tunnel Android afin de ne pas maintenir un service
permanent. Si le client et le serveur ont été configurés pour le push, Firebase Cloud Messaging ne réveille alors l’application que pour
une demande d’autorisation, une tâche terminée ou un changement d’étape du
plan. Le détail du raisonnement, les commandes et les sorties d’outils ne sont
jamais envoyés dans une notification push.

WireGuard est intégré aux deux extrémités : il ne faut installer l’application
WireGuard ni sur l’appareil ni sur la machine hôte. Seul le trafic de
l’application Android vers `10.14.0.1` passe dans ce tunnel. Le backend utilise
une pile réseau privée en mémoire, sans interface ni route VPN système : macOS
ou Ubuntu peut donc utiliser simultanément un autre WireGuard pour une base de
données ou un réseau d’entreprise.

Par défaut, la machine hôte ne se met pas en veille tant que le backend est
actif. L’écran peut toujours s’éteindre. Ce comportement se désactive ou se
réactive depuis **Configurer le Bridge → Empêcher la veille de la machine**.

## Sommaire

- [Vue d’ensemble de l’installation](#vue-densemble-de-linstallation)
- [Installer sans compiler](#installer-sans-compiler)
- [1. Prérequis](#1-prérequis)
- [2. Tunnel WireGuard intégré au backend](#2-tunnel-wireguard-intégré-au-backend)
- [3. Installer le backend et l’intégration IntelliJ](#3-installer-le-backend-et-lintégration-intellij)
- [4. Installer et configurer l’appareil Android](#4-installer-et-configurer-lappareil-android)
- [5. Vérifier l’installation](#5-vérifier-linstallation)
- [Exploitation quotidienne](#exploitation-quotidienne)
- [Installation manuelle](#installation-manuelle)
- [Fonctionnement et sécurité](#fonctionnement-et-sécurité)
- [Dépannage](#dépannage)
- [Limites connues](#limites-connues)

## Vue d’ensemble de l’installation

Installez le service dans l’environnement qui exécute Codex. L’hôte prend en charge macOS et Ubuntu. Les options Windows natif et WSL 2 sont expérimentales.

1. Installez Codex CLI sur l’hôte et connectez-vous.
2. Installez le service et vérifiez ses autorisations avec `codex-bridge doctor`. L’intégration IntelliJ est facultative.
3. Installez le client de votre choix sur le même ordinateur ou sur un autre appareil.
4. Configurez la connexion locale ou distante et vérifiez que les conversations apparaissent. Sur Android, générez un QR code par appareil pour utiliser le tunnel intégré.

Les commandes sont à exécuter depuis la racine du dépôt ou de l’archive backend extraite, sauf indication contraire.

## Installer sans compiler

Le pack de publication comprend les cinq archives du service, les clients
indiqués dans `SHA256SUMS`, les sources correspondantes, les notices et ce guide.
Pour installer le client sur ordinateur, consultez le [démarrage rapide](../README.fr.md).
Les sections dédiées au tunnel intégré et au QR code concernent Android.

Pour Windows x64, suivez la [procédure native](../README.fr.md#windows-natif). Pour Codex dans Ubuntu sous WSL 2, utilisez la [procédure WSL](../README.fr.md#windows-avec-wsl-2).

Sur macOS ou Ubuntu, choisissez l’archive backend avec `uname -m` :

| Machine du destinataire | Archive |
| --- | --- |
| Mac Apple Silicon (`arm64`) | `codex-bridge-1.0.0-backend-macos-arm64.tar.gz` |
| Mac Intel (`x86_64`) | `codex-bridge-1.0.0-backend-macos-intel.tar.gz` |
| Ubuntu Intel/AMD (`x86_64`) | `codex-bridge-1.0.0-backend-ubuntu-amd64.tar.gz` |
| Ubuntu ARM (`aarch64`) | `codex-bridge-1.0.0-backend-ubuntu-arm64.tar.gz` |

Chaque archive contient le guide complet, l’installateur, les commandes de
gestion et le binaire backend précompilé. Après extraction :

```bash
tar -xzf codex-bridge-1.0.0-backend-PLATEFORME.tar.gz
cd codex-bridge-1.0.0
chmod +x codex-bridge
./codex-bridge install
```

Go, Flutter, le SDK Android, WireGuard système et les sources ne sont alors pas
nécessaires. Le destinataire suit ensuite les étapes Android de ce guide avec
l’APK reçue séparément.

Ne transmettez jamais votre `bridge.token`, votre `wireguard.json` ni une clé
privée d’appareil avec la distribution. L’installation du destinataire génère
ses propres secrets et sa propre identité WireGuard.

Pour préparer les archives publiques à partir des sources, exécutez
`./scripts/prepare-public-release.sh`. Le résultat figure dans
`dist/public/v1.0.0/`. Cette commande désactive Firebase, utilise la clé de
publication externe et produit les empreintes des fichiers. Les instructions
suivantes concernent uniquement une compilation privée.

Pour activer les notifications en arrière-plan dans l’APK produite, créez une
application Android Firebase dont l’identifiant est
`dev.codexbridge.codex_bridge`, puis fournissez ensemble les quatre valeurs de
sa configuration lors du packaging :

```bash
export CODEX_BRIDGE_FIREBASE_API_KEY='...'
export CODEX_BRIDGE_FIREBASE_APP_ID='...'
export CODEX_BRIDGE_FIREBASE_SENDER_ID='...'
export CODEX_BRIDGE_FIREBASE_PROJECT_ID='...'
./scripts/package-release.sh
```

Ces identifiants configurent le client Android et ne sont pas la clé privée du
backend. Le script refuse une configuration partielle et avertit explicitement
s’il construit une APK sans push. Consultez la
[configuration FlutterFire](https://firebase.google.com/docs/flutter/setup)
pour retrouver ces quatre valeurs.

## 1. Prérequis

### Prérequis communs

- Codex CLI configuré et connecté. IntelliJ avec AI Assistant est facultatif.
- `bash`, `curl`, `lsof` et OpenSSL ;
- un appareil compatible pour utiliser le client Android.
- pour les notifications en arrière-plan : Google Play Services sur l’appareil et un accès HTTPS sortant vers Firebase depuis la machine hôte.

Go **1.26 ou ultérieur** n’est nécessaire que pour installer depuis les
sources ou reconstruire les archives backend. Flutter, le SDK Android et ADB
ne sont nécessaires que pour reconstruire l’APK ou l’installer automatiquement
par USB. Les fichiers précompilés de `dist/` permettent de s’en passer.

Vérifiez au minimum :

```bash
curl --version
```

### macOS

`curl`, `lsof` et OpenSSL sont normalement déjà présents sur macOS. Vérifiez-les :

```bash
curl --version
lsof -v
openssl version
```

Homebrew n’est donc requis que pour installer un outil éventuellement absent.

Pour construire le backend depuis les sources, installez aussi `go`. Pour la
construction et l’installation Android automatisées, installez Flutter et le
SDK Android, puis vérifiez :

```bash
flutter doctor
adb devices
```

### Ubuntu

Installez les paquets système :

```bash
sudo apt update
sudo apt install -y bash curl lsof openssl
```

Installez Go 1.26 ou ultérieur depuis la distribution officielle seulement si
vous construisez le backend depuis les sources. Pour la construction et
l’installation Android automatisées, installez Flutter, le SDK Android et ADB ;
le paquet ADB est disponible ainsi :

```bash
sudo apt install -y adb
flutter doctor
adb devices
```

Sur Ubuntu, `systemd --user` doit être disponible, ce qui est le cas d’une session graphique Ubuntu standard :

```bash
systemctl --user show-environment >/dev/null
```

## 2. Tunnel WireGuard intégré au backend

Au premier démarrage, le backend génère automatiquement sa clé serveur et crée
`~/.config/codex-bridge/wireguard.json` avec des permissions privées. Si
`XDG_CONFIG_HOME` est défini, le dossier devient
`$XDG_CONFIG_HOME/codex-bridge`. Le backend écoute en UDP sur `51820` et porte
`10.14.0.1` uniquement dans sa pile réseau interne. Il ne crée aucune interface
`utun`/`wg-codex`, ne modifie aucune route et ne requiert ni `sudo` ni le paquet
`wireguard-tools`.

La clé privée ne doit jamais être communiquée. Pour afficher seulement les
informations publiques et le nombre d’appareils autorisés :

```bash
codex-bridge phone server
```

### Utiliser parallèlement un autre VPN

Le tunnel Codex Bridge est cloisonné dans le processus du backend. Un client
WireGuard, OpenVPN ou VPN d’entreprise peut donc créer ses propres interfaces et
routes sur macOS ou Ubuntu sans conflit avec `10.14.0.0/24`.

Le second VPN doit toutefois laisser les datagrammes UDP `51820` atteindre la
machine. Un *kill switch* qui bloque tout trafic extérieur à ce VPN peut encore
empêcher les appareils de joindre Codex Bridge ; activez alors l’option
**autoriser le réseau local**, **split tunneling** ou une exception UDP `51820`
dans ce client. Si l’autre service écoute lui aussi sur UDP `51820`, changez le
port de l’un des deux.

### Pare-feu de la machine hôte

Sur macOS, si le coupe-feu est actif et demande quoi faire au premier lancement,
autorisez les connexions entrantes pour
`~/.local/share/codex-bridge/bin/codex-mobile-bridge`. Ce binaire n’expose que
le port UDP WireGuard ; l’API mobile reste inaccessible hors du tunnel.

Sur Ubuntu, si UFW est actif, seul le port UDP public doit être autorisé. TCP
`8787` ne doit jamais être ouvert sur la carte réseau de la machine :

```bash
sudo ufw allow 51820/udp
sudo ufw status
```

### Configurer le routeur pour l’accès extérieur

1. réservez une adresse DHCP stable à la machine hôte ;
2. redirigez **UDP 51820** vers cette adresse, sur le port interne `51820` ;
3. relevez l’adresse IP publique du routeur ou configurez un nom DNS dynamique ;
4. ne redirigez jamais TCP `8787` : l’API HTTP doit rester à l’intérieur de WireGuard.

Une adresse d’endpoint en `192.168.x.x`, `10.x.x.x` ou `172.16.x.x` ne fonctionne pas depuis l’extérieur. Si l’adresse WAN du routeur est privée ou dans `100.64.0.0/10`, la connexion est derrière un CGNAT : demandez une IPv4 publique à l’opérateur ou utilisez un relais WireGuard public.

Certains routeurs ne savent pas reboucler leur propre adresse publique depuis le
Wi-Fi local (*NAT loopback*). Dans ce cas, un endpoint public peut échouer en
Wi-Fi tout en fonctionnant correctement en 4G/5G. Le test extérieur reste donc
la validation de référence.

## 3. Installer le backend et l’intégration IntelliJ

### Installation recommandée avec l’APK déjà fourni

Une commande unique permet d’installer le backend, puis de le gérer sur macOS
comme sur Ubuntu :

```bash
chmod +x ./codex-bridge
./codex-bridge install
```

L’installation crée `~/.local/bin/codex-bridge` et ajoute automatiquement ce
dossier au `PATH` persistant du shell courant : `~/.zshrc` pour zsh,
`~/.bashrc` pour bash, ou `~/.profile` pour un autre shell. Les commandes
suivantes fonctionnent donc depuis n’importe quel nouveau terminal :

```bash
codex-bridge start
codex-bridge status
codex-bridge restart
codex-bridge stop

# Gestion des appareils autorisés
codex-bridge phone server
codex-bridge phone list
codex-bridge phone add --name "Nouvel appareil" --public-key "CLE_PUBLIQUE"
codex-bridge phone remove --name "Ancien appareil"
codex-bridge phone reset-endpoint
```

Le terminal qui a lancé l’installation conserve son ancien environnement.
Ouvrez-en un nouveau ou rechargez le fichier indiqué à la fin de
l’installation, par exemple sous zsh :

```bash
source "$HOME/.zshrc"
```

Le bloc `CODEX BRIDGE PATH` est géré de façon idempotente : une mise à jour le
remplace sans dupliquer le chemin et laisse intact le reste du fichier.

L’installateur :

1. détecte le vrai binaire Codex utilisé par `codex-acp` ;
2. conserve le jeton Bridge existant ou en génère un sans l’afficher ;
3. installe le backend précompilé de l’archive, ou teste et construit les sources Go ;
4. installe les commandes dans `~/.local/share/codex-bridge/bin/` et rend
   `codex-bridge` disponible durablement dans le `PATH` du shell ;
5. configure l’environnement graphique d’IntelliJ ;
6. installe un LaunchAgent qui configure seulement l’environnement IntelliJ sur macOS, ou un fichier `environment.d` et un service utilisateur `systemd` sur Ubuntu ;
7. génère ou importe la configuration du tunnel WireGuard privé et démarre le broker.

Le script est idempotent : une nouvelle exécution conserve le jeton et la configuration mobile existants.

### Activer l’envoi des notifications Firebase sur le backend

L’APK et le backend doivent utiliser le même projet Firebase. Dans la console
Firebase/Google Cloud, créez un compte de service autorisé à envoyer des
messages FCM et téléchargez sa clé JSON. Installez-la séparément sur chaque
machine hôte :

```bash
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/codex-bridge"
mkdir -p "$config_dir"
chmod 700 "$config_dir"
install -m 600 /chemin/prive/compte-service.json \
  "$config_dir/firebase-service-account.json"
codex-bridge restart
```

Le chemin peut aussi être défini avec
`CODEX_BRIDGE_FIREBASE_CREDENTIALS=/chemin/prive/compte-service.json` dans
l’environnement du service. La clé de compte de service est un secret : elle
n’est jamais incluse dans `release/`, dans l’APK ou dans un QR code. Pour un
nouvel Ubuntu, le dossier de release suffit à installer le programme, mais
cette clé doit être transférée séparément par un canal sûr pour activer le push.
Sans elle, l’application reste pleinement utilisable au premier plan.

Pour une mise à jour ultérieure, extrayez la nouvelle archive et relancez
simplement `./codex-bridge install` ; `bridge.token`, `wireguard.json`, les noms
de conversations et les préférences sont conservés.

Si le binaire Codex n’est pas détecté, localisez celui de `codex-acp`, puis indiquez-le explicitement :

```bash
./codex-bridge install --codex-bin /chemin/vers/le/vrai/codex
```

Emplacements habituellement détectés :

- macOS : `~/Library/Caches/JetBrains/.../acp-agents/codex-acp/.../node_modules/.bin/codex` ;
- Ubuntu : `~/.cache/JetBrains/.../acp-agents/codex-acp/.../node_modules/.bin/codex`.

### Mettre à niveau une ancienne installation avec `wg-codex`

Cette procédure conserve la clé serveur, les adresses et les clés publiques des
appareils existants. Ne supprimez pas l’ancienne configuration avant la fin du
test.

1. Installez le nouveau backend sans le démarrer :

   ```bash
   ./codex-bridge install --no-start
   ```

2. Sur macOS, le backend importe la clé définie directement dans
   `~/.config/wireguard/wg-codex.conf`, ou celle du fichier
   `~/.config/wireguard/codex-host.private`. Matérialisez la migration sans
   ouvrir le port :

   ```bash
   codex-bridge phone list
   codex-bridge phone server
   ```

   Vérifiez que la clé serveur affichée correspond à celle déjà enregistrée
   dans les appareils et que `phone list` contient tous les appareils attendus.

3. Sur Ubuntu uniquement, `/etc/wireguard/wg-codex.conf` est généralement illisible par un
   service utilisateur. Copiez-le temporairement avec des permissions privées,
   puis indiquez explicitement ce fichier lors de la migration :

   ```bash
   config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/codex-bridge"
   legacy_config="$config_dir/legacy-wg-codex.conf"
   mkdir -p "$config_dir"
   chmod 700 "$config_dir"
   sudo install -m 600 -o "$USER" /etc/wireguard/wg-codex.conf "$legacy_config"
   CODEX_BRIDGE_LEGACY_WIREGUARD_CONFIG="$legacy_config" codex-bridge phone list
   codex-bridge phone server
   ```

   Après avoir vérifié la présence de tous les appareils dans `phone list`, le
   fichier temporaire peut être supprimé. La configuration migrée réside alors
   dans `$config_dir/wireguard.json`.

   ```bash
   rm -f "${XDG_CONFIG_HOME:-$HOME/.config}/codex-bridge/legacy-wg-codex.conf"
   ```

4. Arrêtez l’ancien backend, puis désactivez uniquement l’ancien tunnel Codex
   Bridge afin de libérer UDP `51820` :

   ```bash
   codex-bridge stop

   # macOS avec l’application WireGuard
   scutil --nc stop "wg-codex"

   # macOS avec wg-quick
   sudo wg-quick down "$HOME/.config/wireguard/wg-codex.conf"

   # Ubuntu
   sudo systemctl disable --now wg-quick@wg-codex
   ```

   Avec l’application WireGuard pour macOS, vous pouvez aussi désactiver le
   bouton du profil **wg-codex**. Les autres profils VPN ne doivent pas être
   arrêtés.

5. Lancez et contrôlez le nouveau tunnel intégré :

   ```bash
   codex-bridge start
   codex-bridge status
   codex-bridge phone list
   ```

Les anciens fichiers ne sont plus relus une fois `wireguard.json` créé.
Conservez-les jusqu’à ce que chaque appareil affiche **Connecté au bridge**.
Si `phone list` est vide ou si la clé serveur ne correspond pas, n’arrêtez pas
l’ancien tunnel. Arrêtez le backend, déplacez sans le supprimer le
`wireguard.json` incorrect, corrigez le chemin d’import puis relancez
`phone list`. Par exemple :

```bash
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/codex-bridge"
codex-bridge stop
mv "$config_dir/wireguard.json" "$config_dir/wireguard.json.non-migre"
CODEX_BRIDGE_LEGACY_WIREGUARD_CONFIG="/chemin/lisible/wg-codex.conf" \
  codex-bridge phone list
```

### Construction et installation Android par USB

Après avoir activé le débogage USB et accepté l’empreinte de la machine sur l’appareil :

```bash
./scripts/install.sh
```

S’il y a plusieurs appareils :

```bash
adb devices
./scripts/install.sh --device IDENTIFIANT_ADB
```

Autres options utiles :

```bash
./codex-bridge install \
  --go-bin /chemin/vers/go \
  --codex-bin /chemin/vers/le/vrai/codex

./codex-bridge install --backend-bin /chemin/vers/codex-mobile-bridge

./codex-bridge install --copy-token
./codex-bridge help

# Pour reconstruire et installer également l’application Android :
./scripts/install.sh
./scripts/install.sh --help
```

Sur Ubuntu, `--copy-token` utilise `wl-copy` ou `xclip`. Installez au besoin `wl-clipboard` ou `xclip`.

### Appliquer l’intégration IntelliJ

- **macOS** : quittez complètement IntelliJ avec `⌘Q`, puis relancez-le ;
- **Ubuntu** : fermez votre session utilisateur et reconnectez-vous, puis relancez IntelliJ. Cette reconnexion est nécessaire pour que l’application graphique lise `~/.config/environment.d/90-codex-bridge.conf`.

Ouvrez ensuite une **nouvelle** conversation Codex. Les conversations déjà ouvertes avant l’installation ne peuvent pas être rattachées à chaud.

### Suivre les conversations lancées dans un terminal

L’installateur ajoute aussi des hooks Codex globaux pour `SessionStart`,
`UserPromptSubmit`, `Stop`, `Interrupt` et `SessionEnd`. Ils transmettent au
broker local l’identifiant de la conversation, son dossier, les prompts et les
réponses finales. Le backend ignore ces hooks lorsqu’il relaie déjà une
conversation IntelliJ, afin de ne jamais créer de doublon.

Dans une nouvelle conversation console, ouvrez `/hooks` et approuvez une fois
**Synchronisation console Codex Bridge** si Codex le demande. Les processus
Codex déjà actifs au moment de l’installation continuent sans interruption,
mais doivent être fermés puis relancés ultérieurement pour charger ces hooks.

Une conversation console raccordée au serveur partagé apparaît avec le libellé
**Console prête**. Les messages, les outils, le raisonnement et le plan sont
suivis en direct. Les instructions, images, interruptions, autorisations et
questions se traitent depuis l’appareil comme pour IntelliJ. Les hooks restent
un suivi de secours pour les consoles isolées ou les anciennes versions ; voir
[Pilotage des consoles](#pilotage-des-consoles).

## 4. Installer et configurer l’appareil Android

### Installer l’APK

Dans le dépôt et dans le pack transmissible, l’APK se trouve dans
`release/codex-bridge-1.0.0-android.apk`. Avec une distribution sans sources,
utilisez l’APK reçue dans ce dossier. Elle est signée avec la clé de
développement du projet et n’est pas destinée au Play Store.

Vérifiez son intégrité :

```bash
# macOS
cd release && shasum -a 256 -c SHA256SUMS

# Ubuntu
cd release && sha256sum -c SHA256SUMS
```

Transférez l’APK par USB, partage de proximité ou stockage privé, puis :

1. ouvrez-le depuis **Fichiers** ou **Téléchargements** ;
2. autorisez temporairement cette source à installer des applications inconnues ;
3. installez **Codex Bridge**, puis retirez cette autorisation ;
4. ouvrez l’application et autorisez les notifications.

Si Android refuse une mise à jour à cause d’une signature différente, désinstallez l’ancienne application avant de réessayer. Cette opération efface sa configuration locale.

### Enrôler l’appareil avec le QR code

Ouvrez le tableau de bord interactif sur macOS ou Ubuntu :

```bash
codex-bridge dashboard
```

Appuyez sur `[a] Ajouter un appareil`, puis saisissez uniquement son nom. Le
dashboard ne demande jamais l’endpoint : il réutilise celui que le backend a
déjà mémorisé. Sur une ancienne installation où cette valeur manque, le backend
détecte automatiquement l’adresse IPv4 publique avec l’API HTTPS d’ipify,
ajoute son port WireGuard et enregistre le résultat dans `wireguard.json`.

Cette détection n’a lieu qu’une fois et n’ajoute aucune dépendance. Si la machine
est alors reliée à un autre VPN en tunnel complet, définissez auparavant
`CODEX_BRIDGE_WIREGUARD_ENDPOINT=<DNS-ou-IP-de-la-Livebox>:51820` afin que
l’adresse de sortie de cet autre VPN ne soit pas mémorisée par erreur.

Pour redétecter ultérieurement l’adresse publique sans modifier la clé serveur,
le jeton ou les appareils autorisés :

```bash
codex-bridge phone reset-endpoint
```

La commande conserve l’ancienne valeur si la détection échoue. Les appareils
déjà enrôlés gardent cependant leur endpoint actuel dans leur stockage local :
après un changement d’adresse publique sans DNS dynamique, il faut les
réenrôler. La même action est disponible dans `codex-bridge dashboard`, écran
**Configurations des appareils**, avec la touche `[e]`.

Le backend effectue alors lui-même toutes les opérations sensibles :

1. il attribue la prochaine adresse libre `10.14.0.x/32` ;
2. il génère une nouvelle paire de clés WireGuard propre à cet appareil ;
3. il autorise sa clé publique et recharge immédiatement le tunnel WireGuard à
   chaud, avant même d’afficher le QR code. Le broker et les conversations
   IntelliJ restent actifs pendant cette opération ;
4. il affiche un QR code compact contenant le nom, le jeton partagé, l’endpoint,
   l’adresse, la clé privée de l’appareil et la clé publique du serveur. L’app
   connaît déjà l’URL interne du Bridge et redérive localement la clé publique
   de l’appareil, ce qui allège nettement le QR sans perdre d’information.

Sur un poste graphique, le dashboard ouvre automatiquement une image PNG carrée
du QR code dans **Aperçu** sur macOS ou dans la visionneuse d’images par défaut
sur Ubuntu. Dans ce cas, aucun second QR code n’encombre le terminal. Le rendu
dans le terminal n’apparaît qu’en solution de secours si la visionneuse
graphique ne peut pas être ouverte. Le fichier temporaire est protégé en lecture
et supprimé dès que vous validez ou annulez l’enrôlement.

Sur Android, ouvrez **Configurer le Bridge → Configuration par QR code →
Scanner la configuration**, autorisez l’accès à la caméra, puis visez le QR code
affiché dans la visionneuse. Un QR valide remplace et enregistre immédiatement
la configuration de cette connexion, puis relance son tunnel : aucun bouton
**Enregistrer** supplémentaire n’est nécessaire. Android demande ensuite
l’autorisation de créer la connexion VPN ; acceptez-la.

L’appareil peut établir le tunnel dès la fin du scan : il n’attend aucune
validation supplémentaire du terminal. Revenez au dashboard et appuyez sur
**Entrée** après avoir obtenu **Connecté au bridge** afin de masquer et supprimer
le QR temporaire. La touche **Échap** annule au contraire l’enrôlement, révoque
l’identité créée et recharge immédiatement le tunnel pour retirer ce pair, sans
redémarrer les conversations IntelliJ.

L’ajout et la révocation d’un appareil conservent désormais l’instance du
broker et son registre de conversations. Les conversations déjà visibles dans
l’application restent donc présentes et les nouvelles connexions les voient
immédiatement. Après une mise à niveau depuis une version qui redémarrait encore
le broker, les conversations perdues avant la mise à niveau ne peuvent pas être
reconstituées rétroactivement : relancez une fois leurs agents Codex ou IntelliJ.
Les ajouts d’appareils suivants ne nécessitent plus cette opération.

Le QR code contient le jeton partagé et la clé privée de l’appareil : ne le
photographiez pas et ne le partagez pas. La clé privée n’est jamais enregistrée
par le backend ; elle existe ensuite uniquement dans le stockage sécurisé du
appareil. Un QR code terminé ne peut donc pas être réaffiché. En cas de perte
ou de réinitialisation de l’appareil, révoquez son ancienne identité et créez-en
une nouvelle.

Une icône VPN apparaît dans la barre d’état et l’en-tête doit finir par indiquer **Connecté au bridge**.

### Ajouter, lister ou révoquer d’autres appareils

Répétez l’action `[a] Ajouter un appareil` et scannez un nouveau QR code sur
chaque appareil. Codex Bridge attribue automatiquement `.3/32`, `.4/32`, etc.
Tous les appareils autorisés peuvent être connectés simultanément.

Pour révoquer un appareil depuis le dashboard, ouvrez `[p] Configurations des
appareils`, appuyez sur `[x] Supprimer un appareil`, sélectionnez son numéro
et confirmez. Le dashboard relance le backend afin que la révocation prenne
effet immédiatement.

```bash
codex-bridge phone list

codex-bridge phone remove --name "Ancien appareil"
# Sélecteurs plus précis également acceptés : --address ou --public-key
```

Une révocation recharge elle aussi le tunnel. L’adresse libérée pourra être
réutilisée par un futur appareil, mais aucune clé privée n’est jamais partagée
entre appareils.

### Notifications et batterie Android

Codex Bridge ne maintient plus de notification permanente, de scrutation HTTP
ni de tunnel VPN lorsque l’application n’est pas visible. Firebase remet des
messages de données courts et l’application affiche uniquement :

- les demandes d’autorisation, sans commande ni motif détaillé ;
- les tâches terminées ;
- l’étape actuellement `in_progress` du plan, sans raisonnement ni sortie
  d’outil. Cette notification est silencieuse et remplace la précédente.

- laissez le canal **Alertes Codex** autorisé ;
- laissez également le canal silencieux **Progression Codex** autorisé si vous
  voulez suivre l’étape du plan ;
- vérifiez que Google Play Services est actif. Sur certains constructeurs, une
  restriction extrême de batterie peut encore retarder la réception FCM.

L’appareil s’inscrit automatiquement auprès du backend à chaque ouverture.
La désactivation ou la suppression d’une connexion révoque son jeton push sur
ce backend. Le bouton **Éteindre l’application** le révoque aussi jusqu’à la
prochaine ouverture.

Android n’autorise qu’un seul service VPN actif par profil. Le tunnel intégré ne peut donc pas fonctionner en même temps qu’un autre VPN, Tailscale ou un bloqueur utilisant l’API VPN. Cette limite n’affecte pas la connexion Internet normale des autres applications lorsque le tunnel Codex Bridge est seul actif.

## 5. Vérifier l’installation

### Vérifier la machine hôte

L’installateur lance le diagnostic avec les droits du compte courant. Vous pouvez le relancer après avoir accepté une demande ou changé de session.

```bash
codex-bridge doctor
~/.local/share/codex-bridge/bin/codex-bridge-status
codex-bridge phone list
```

Sous Windows natif, exécutez `.\codex-bridge.exe doctor` dans le dossier du programme. Avec `--skip-service`, les contrôles ne nécessitent pas le démarrage du service. L’installateur utilise cette option avec `--no-start`.

- **FAIL** indique un échec obligatoire. Vérifiez le propriétaire des dossiers du bridge et de Codex, la confidentialité du jeton, la configuration WireGuard et l’accès à l’API locale. Relancez l’installation avec le compte habituel. Gardez le jeton et les clés pour préserver les appairages.
- **WARN** indique une fonction à vérifier. Par exemple, `codex login status` permet de vérifier le compte et `/hooks` d’examiner les intégrations dans Codex. L’hôte Windows laisse les hooks facultatifs.
- **USER** indique une autorisation à valider ou un test à effectuer sur l’appareil concerné. Sur macOS, vérifiez **Réglages Système → Confidentialité et sécurité → Réseau local** pour l’application demandeuse si elle apparaît. Le client graphique, le service Codex et le terminal peuvent avoir des accès différents.
- **SKIP** indique un contrôle différé. Pour tester Git depuis un dépôt de confiance, lancez `codex-bridge doctor --git` dans le terminal puis dans la session où Git échoue. Cette option interroge uniquement la référence `HEAD` de `origin` avec Git. Si la connexion échoue, vérifiez d’abord le réseau, le VPN et le port du serveur. En cas d’échec d’authentification, vérifiez le gestionnaire d’identifiants. Le test ne publie rien et ne vérifie pas les droits de fusion.

Sur Ubuntu, vérifiez aussi le service utilisateur :

```bash
systemctl --user status codex-bridge
```

### Tester l’appareil sur le réseau local

1. ouvrez une nouvelle conversation Codex dans IntelliJ ;
2. ouvrez Codex Bridge et actualisez ;
3. vérifiez que la conversation apparaît ;
4. placez l’application en arrière-plan, provoquez une demande d’autorisation
   et vérifiez la notification ;
5. rouvrez-la et vérifiez la tuile ainsi que l’écran de décision.

Pour vérifier le pilotage console, lancez une commande `codex` connectée au
serveur partagé local et envoyez un prompt. Ouvrez sa tuile **Console prête**,
envoyez une instruction depuis l’appareil et vérifiez sa réception dans le
terminal. Pendant un tour, testez aussi le guidage, l’interruption et une demande
de réponse. Les consoles isolées restent suivies par les hooks.

### Tester depuis l’extérieur

1. vérifiez d’abord le fonctionnement en Wi-Fi ;
2. désactivez le Wi-Fi et utilisez la 4G/5G d’un téléphone doté d’une SIM ;
3. attendez une dizaine de secondes et touchez **Actualiser** ;
4. vérifiez **Connecté au bridge** et le chargement des conversations.

En cas d’échec, contrôlez dans cet ordre :

1. `codex-bridge status` indique que le backend et le tunnel intégré sont actifs ;
2. `codex-bridge phone list` contient la clé publique et l’adresse de cet appareil ;
3. le routeur redirige UDP `51820` vers la bonne machine ;
4. l’endpoint public ou DNS n’a pas changé ;
5. aucun autre programme que `codex-mobile-bridge` n’occupe UDP `51820` ;
6. un éventuel VPN parallèle ne bloque pas UDP `51820` avec son *kill switch*.

## Exploitation quotidienne

### Quand le backend démarre-t-il ?

L’installation démarre immédiatement le backend, sauf si elle est exécutée avec
`--no-start`. Ensuite, son cycle de vie diffère légèrement selon le système :

| Situation | macOS | Ubuntu |
| --- | --- | --- |
| Fin de l’installation | démarrage automatique, sauf avec `--no-start` | identique |
| Ouverture d’IntelliJ sans conversation Codex | ne démarre pas un backend arrêté | le service est normalement déjà lancé avec la session utilisateur |
| Ouverture d’une conversation Codex | le proxy contrôle le backend et le démarre s’il est absent | même mécanisme de secours si le service n’est pas disponible |
| Après un redémarrage de la machine | démarrage lors de la première conversation Codex | démarrage avec `systemd --user` à l’ouverture de session |
| Après un crash du backend | une nouvelle conversation Codex peut le relancer ; sinon utilisez `codex-bridge start` | `systemd` le relance automatiquement après deux secondes |
| Fermeture d’IntelliJ | le backend déjà lancé continue de fonctionner | le service continue de fonctionner |

Sur macOS, le LaunchAgent installé ne lance pas le backend : il remet en place
les variables nécessaires à IntelliJ. Ouvrir IntelliJ seul ne suffit donc pas ;
le démarrage automatique intervient lorsque IntelliJ crée un processus Codex
pour une conversation. Si le backend est arrêté ou tombe pendant que seules des
conversations déjà ouvertes subsistent, leur présence ne garantit pas une
relance immédiate. Ouvrez une nouvelle conversation Codex ou utilisez la
commande `start`.

Sur Ubuntu, l’installateur active
`~/.config/systemd/user/codex-bridge.service`. Il démarre avec la session
utilisateur graphique et utilise `Restart=on-failure`. Si `systemd --user`
n’était pas disponible pendant l’installation, celle-ci affiche un avertissement ;
une conversation Codex peut encore lancer le backend directement, mais il faut
activer le service après reconnexion pour obtenir le démarrage à la session.

Dans tous les cas, le démarrage automatique nécessite :

- une installation terminée et un binaire backend exécutable ;
- un jeton et une configuration lisibles dans le dossier Codex Bridge ;
- un redémarrage complet d’IntelliJ après l’installation, afin qu’il reçoive
  `CODEX_PATH`, `CODEX_REAL_BIN` et les autres variables du Bridge ;
- une conversation utilisant Codex, et non un autre modèle d’AI Assistant ;
- les ports `127.0.0.1:8786` et UDP `51820` disponibles.

L’appareil ne peut pas démarrer une machine éteinte ou un backend totalement
arrêté. Le bouton **Relancer le backend** fonctionne uniquement tant que le
backend répond encore à la requête signée.

### Mise à jour du serveur Codex

Dans **Préférences → Maintenance**, vérifiez les versions de la CLI et du serveur ainsi que le résultat du dernier contrôle. Le service vérifie les versions au démarrage puis recherche une version stable toutes les 24 h. Vous pouvez désactiver la recherche automatique ou lancer **Mettre à jour maintenant**. Le Bridge attend la fin des tâches et la résolution des demandes. Il ferme ses propres terminaux, lance la mise à jour puis les rouvre sur les mêmes conversations, même si la mise à jour échoue. Le texte non envoyé dans le terminal peut être perdu. Le service vérifie de nouveau l’inactivité après la fermeture. Si une tâche a démarré, il rouvre les terminaux et reporte la mise à jour. Les terminaux externes restent ouverts.

En cas d’échec, vérifiez depuis le compte de l’hôte que `codex app-server daemon version` fonctionne. Mettez la CLI à jour séparément si nécessaire. Relancez le contrôle depuis les préférences et vérifiez la version du serveur après reconnexion.

### Commandes de gestion

La commande principale est identique sur macOS et Ubuntu :

```bash
codex-bridge start
codex-bridge status
codex-bridge dashboard
codex-bridge restart
codex-bridge stop
```

Le tableau de bord terminal présente en temps réel l’état du backend et du
tunnel intégré, les conversations, les demandes d’attention, la prévention de
veille, le mode silencieux, l’état Firebase, le nombre d’appareils inscrits
aux notifications et les dernières lignes du journal :

```bash
# Dans le terminal actuel
codex-bridge dashboard

# Dans une fenêtre de terminal séparée et minimisable
codex-bridge dashboard --window

# Instantané texte utilisable dans un script ou par SSH
codex-bridge dashboard --once
```

La fenêtre séparée utilise Terminal sur macOS et le terminal graphique
disponible sur Ubuntu (`x-terminal-emulator`, GNOME Terminal ou Konsole). Elle
se réduit normalement dans le Dock ou la barre des tâches. Aucun agent de zone
de notification supplémentaire n’est installé.

Dans le tableau de bord interactif :

| Touche | Action |
| --- | --- |
| `r` | actualiser immédiatement |
| `d` | démarrer le backend |
| `x` | arrêter le backend après confirmation ; dans l’écran des appareils, supprimer l’appareil sélectionné |
| `b` | relancer le backend après confirmation |
| `s` | activer ou désactiver le mode silencieux |
| `n` | activer ou désactiver les notifications du Bridge, en conservant les alertes Eilik |
| `v` | activer ou désactiver la prévention de veille |
| `a` | générer l’identité complète d’un appareil et afficher son QR code d’enrôlement |
| `p` | afficher la configuration connue de chaque appareil |
| `e` | redétecter l’endpoint public utilisé dans les prochains QR codes, sans changer les clés ni les appareils autorisés |
| `t` | révéler, après confirmation, la configuration sensible du tunnel et le jeton partagé |
| `c` | cacher immédiatement l’écran sensible et revenir au tableau de bord |
| `m` | revenir au tableau de bord depuis un écran secondaire |
| `q` | fermer seulement le tableau de bord |

Le statut est volontairement libellé **Veille empêchée** : `oui` signifie que
le système ne peut pas mettre la machine en veille tant
que le backend tourne. `non (veille autorisée)` signifie au contraire que la
machine suit ses réglages de veille habituels. Si la préférence est activée
mais que le processus système n’est pas opérationnel, le tableau de bord
affiche `demandée mais inactive` et un avertissement.

L’ajout interactif d’un appareil demande uniquement son nom, génère sa paire
de clés, attribue automatiquement la prochaine adresse `10.14.0.x/32`, puis
affiche un QR code que l’application Android importe intégralement. Le backend
conserve seulement la clé publique et relance le tunnel une fois le scan
confirmé dans le terminal.
L’écran **Configurations des appareils** affiche le nom, l’adresse, la clé
publique et la date d’autorisation de chaque appareil, ainsi que tous les
paramètres communs à saisir dans l’application. La clé privée d’un appareil
reste exclusivement sur cet appareil : le backend ne peut ni l’afficher ni la
récupérer après une réinitialisation.

Fermer ou minimiser le tableau de bord ne perturbe ni le backend ni IntelliJ.
Les commandes interactives utilisent uniquement l’API locale
`127.0.0.1:8786`, protégée par le jeton du Bridge. Les secrets sont masqués par
défaut et ne figurent jamais dans `dashboard --once`. La touche `t` exige une
confirmation explicite avant d’afficher la clé privée du serveur WireGuard et
le jeton partagé. Utilisez `c` pour les cacher à nouveau et évitez toute capture
d’écran ou partage du terminal pendant leur affichage.

Depuis le dépôt, utilisez `./codex-bridge COMMANDE`. Les scripts
`start-backend.sh`, `status-backend.sh` et `stop-backend.sh` restent disponibles
comme composants internes et pour la compatibilité.

Arrêter le broker coupe seulement le lien avec l’appareil. Les conversations continuent dans IntelliJ. `stop` vérifie précisément le PID et n’envoie jamais `SIGKILL`.

### Sauvegarder ou restaurer la configuration

Pour conserver l’accès des appareils lors d’une réinstallation de la même
machine, sauvegardez ensemble les fichiers privés `bridge.token` et
`wireguard.json`, ainsi que `conversation-names.json` si vous souhaitez garder
les libellés. Restaurez-les dans le dossier de configuration avant de démarrer
le backend, avec un dossier en mode `700` et des fichiers en mode `600`.

Ne transmettez pas cette sauvegarde à un autre utilisateur. Supprimer ou
remplacer `wireguard.json` change l’identité du serveur et oblige à mettre à
jour sa clé publique sur tous les appareils.

Le bouton **Configurer le Bridge → Relancer le backend** effectue le même
redémarrage à distance. La requête est signée, les conversations IntelliJ
restent ouvertes et l’application attend la nouvelle instance ainsi que la
réinscription des conversations avant de confirmer la reconnexion. Évitez cette
action lorsqu’une demande d’autorisation attend une réponse.

### Empêcher la mise en veille de la machine

Le réglage **Empêcher la veille de la machine** est activé par défaut. Il suit
le cycle de vie du backend :

- sur macOS, le backend maintient les assertions système `caffeinate -is` liées à son PID ; l’écran peut s’éteindre normalement sans endormir le Mac ni couper le bridge, et le backend relance automatiquement ce processus auxiliaire s’il s’arrête inopinément ;
- sur Ubuntu, il maintient un verrou `systemd-inhibit` de type `idle:sleep` ;
- un arrêt normal ou forcé du backend libère automatiquement l’inhibition ;
- la préférence est persistée dans `settings.json` et restaurée au démarrage.

La commande suivante indique aussi si l’inhibition demandée est réellement
active :

```bash
codex-bridge status
```

Pour un diagnostic système plus détaillé :

```bash
# macOS
pmset -g assertions | grep -A5 -i caffeinate

# Ubuntu
systemd-inhibit --list | grep -i "Codex Bridge"
```

### Notifications du Bridge

Le réglage **Préférences → Notifications et activité → Notifications du Bridge**
active ou coupe les notifications de fin de tâche, de demande d’attention et
de progression du plan pour tous les appareils inscrits à ce Bridge. La touche
`n` du dashboard contrôle le même réglage. Les alertes du robot Eilik et les
demandes affichées dans l’application continuent de fonctionner.

Les notifications sont activées par défaut. Le choix est enregistré dans
`settings.json` (`phoneNotifications`) et restauré au redémarrage. Il s’applique
aux prochains envois, y compris aux alertes encore en file d’attente ; une
notification déjà transmise à l’appareil peut encore arriver. Les messages
qui retirent une alerte résolue continuent d’être envoyés lorsque les
notifications sont coupées. La réactivation ne renvoie pas les alertes manquées.

### Mode silencieux sur la machine

Le réglage **Préférences → Notifications et activité → Mode silencieux**
coupe les signaux sonores émis par Codex sur la machine hôte. Il ne désactive ni
les notifications du Bridge, ni les demandes d’autorisation, ni la surveillance
du Bridge. Le choix est enregistré dans le même fichier `settings.json` et
s’applique au prochain son, y compris lorsqu’il est basculé pendant une tâche en
cours. Un son dont la lecture a déjà commencé n’est pas interrompu.

L’installateur configure deux protections globales dans le dossier Codex
(`$CODEX_HOME`, ou `~/.codex` par défaut) :

- un bloc géré dans `AGENTS.md`, également ajouté à un éventuel
  `AGENTS.override.md` déjà actif, demande à toutes les conversations de relire
  `settings.json` juste avant chaque son ;
- un hook global `PreToolUse` dans `hooks.json` relit lui-même ce fichier et
  remplace les commandes `afplay`, `paplay`, `aplay` ou
  `canberra-gtk-play` par une commande sans effet lorsque le mode est actif.

Les réglages et hooks Codex sont chargés au démarrage d’une exécution. Après une
première installation ou une mise à jour de Codex Bridge, redémarrez donc les
conversations Codex qui étaient déjà ouvertes. Ensuite, le toggle agit à chaud
pendant ces conversations, car le fichier de réglages est relu à chaque commande
sonore. Codex peut demander une validation unique du hook : ouvrez `/hooks` et
approuvez **Application du mode silencieux Codex Bridge**. Les instructions et
hooks globaux sont le mécanisme recommandé par la
[documentation officielle de Codex](https://developers.openai.com/codex/agent-configuration/agents-md),
et le comportement du garde-fou suit le contrat
[`PreToolUse`](https://developers.openai.com/codex/hooks).

### Éteindre complètement l’application Android

Dans **Configurer le Bridge → Maintenance**, utilisez **Éteindre
l’application** pour arrêter l’interface, fermer le tunnel WireGuard intégré,
annuler les notifications visibles et révoquer le jeton push de cet appareil
sur les backends configurés. La tâche est également retirée des applications
récentes.

Ouvrir volontairement Codex Bridge depuis son icône réactive le tunnel au
premier plan et réinscrit l’appareil aux notifications push. Cette action ne
coupe pas le backend sur le Mac ou Ubuntu et ne ferme aucune conversation
IntelliJ.

### Emplacements des fichiers et journaux

| Élément | macOS | Ubuntu |
| --- | --- | --- |
| Binaire et commandes | `~/.local/share/codex-bridge/bin/` | identique |
| Configuration | `~/.config/codex-bridge/install.conf` | identique, ou sous `$XDG_CONFIG_HOME` |
| Jeton partagé | `~/.config/codex-bridge/bridge.token` | identique, ou sous `$XDG_CONFIG_HOME` |
| Tunnel intégré et appareils | `~/.config/codex-bridge/wireguard.json` | identique, ou sous `$XDG_CONFIG_HOME` |
| Réglages du backend | `~/.config/codex-bridge/settings.json` | identique, ou sous `$XDG_CONFIG_HOME` |
| Noms des conversations | `~/.config/codex-bridge/conversation-names.json` | identique, ou sous `$XDG_CONFIG_HOME` |
| Compte de service Firebase (secret, optionnel) | `~/.config/codex-bridge/firebase-service-account.json` | identique, ou sous `$XDG_CONFIG_HOME` |
| Jetons FCM enregistrés (privés) | `~/.config/codex-bridge/push-devices.json` | identique, ou sous `$XDG_CONFIG_HOME` |
| PID | `~/Library/Application Support/Codex Bridge/broker.pid` | `~/.local/state/codex-bridge/broker.pid` |
| Journal direct | `~/Library/Logs/CodexBridge/broker.log` | `~/.local/state/codex-bridge/broker.log` |
| Environnement IntelliJ | `~/Library/LaunchAgents/dev.codexbridge.environment.plist` | `~/.config/environment.d/90-codex-bridge.conf` |
| Démarrage backend | première conversation Codex ou commande manuelle | `~/.config/systemd/user/codex-bridge.service` |

Sur Ubuntu, le journal du service est prioritairement disponible avec :

```bash
journalctl --user -u codex-bridge -f
```

## Installation manuelle

Cette section concerne uniquement le dépôt source. Pour construire les deux composants :

```bash
cd backend
go test -race ./test
go build -o codex-mobile-bridge .

cd ../frontend
flutter pub get
flutter analyze
flutter test test
flutter build apk --debug
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

Les tests sont regroupés par composant :

- `backend/test/` contient l’ensemble des tests Go du backend ; ses liens
  relatifs vers les sources permettent de tester les fonctions internes sans
  dupliquer le code ;
- `frontend/test/` contient l’ensemble des tests Flutter de l’application.

Les liens utilisés par les tests backend sont compatibles avec macOS et Ubuntu.
Conservez-les lors d’une copie du dépôt (préférez `cp -a`, `rsync -a` ou une
archive `tar` à une copie qui déréférence ou ignore les liens symboliques).

Les variables requises par IntelliJ sont :

```text
CODEX_REAL_BIN=/chemin/vers/le/vrai/codex
CODEX_PATH=/chemin/vers/codex-mobile-bridge
CODEX_BRIDGE_TOKEN=jeton-d’au-moins-32-caractères
CODEX_BRIDGE_CONFIG_DIR=/chemin/du/dossier-de-configuration
CODEX_BRIDGE_BROKER_ADDR=10.14.0.1:8787
CODEX_BRIDGE_CONTROL_ADDR=127.0.0.1:8786
```

Sur macOS, définissez-les avec `launchctl setenv`. Sur Ubuntu, placez-les dans `~/.config/environment.d/90-codex-bridge.conf`, fermez la session puis reconnectez-vous. Le script `scripts/configure-intellij.sh` réalise ces opérations de façon sûre.

Ne définissez pas globalement `CODEX_BRIDGE_CONFIG` pour une utilisation multi-projet. La détection dynamique utilise le répertoire transmis par `thread/start` ou `thread/resume`.

## Pilotage des consoles

Avec une version de Codex disposant du serveur partagé local, le broker rejoint
les conversations interactives déjà chargées via le socket
`$CODEX_HOME/app-server-control/app-server-control.sock` (par défaut sous
`~/.codex`). Aucun second agent n’est lancé. L’appareil et le terminal
partagent le même fil, les mêmes outils et les mêmes demandes en attente.
Une conversation initialement créée dans l’IDE conserve son origine Codex
lorsqu’elle est reprise dans une console ; elle est également prise en charge.

Le champ de saisie envoie un nouveau tour lorsque Codex est disponible ou guide
le tour actif. Le trombone joint une image ; le bouton d’arrêt interrompt le tour.
Les autorisations et questions utilisent les mêmes écrans que pour IntelliJ,
avec la vérification biométrique habituelle. Une réponse dans le terminal
retire aussi la demande de l’appareil. Fermer la conversation sur l’appareil
ne ferme ni le terminal ni le serveur et n’interrompt pas son travail.

Le raccordement préserve le modèle, les instructions et les permissions de la
conversation. Il récupère les vingt derniers tours puis suit le flux complet
en direct, sans rejouer de notifications de fin ou de salut pour l’historique.
Après une rupture de connexion, les commandes sont désactivées puis rétablies
automatiquement une fois le raccordement au serveur rétabli.

Si le contrôle reste indisponible, vérifiez la version de Codex et reprenez la
conversation avec `codex --remote unix:// resume ID_CONVERSATION`. N’utilisez
pas `--no-daemon` pour une console que vous souhaitez piloter depuis l’appareil.
Un socket local personnalisé peut être indiqué au broker via
`CODEX_BRIDGE_CONSOLE_SOCKET`. Aucun port supplémentaire n’est exposé.
Voir le [protocole officiel Codex App Server](https://learn.chatgpt.com/docs/app-server).

## Fonctionnement et sécurité

```text
AI Assistant / codex-acp
          │ JSONL sur stdin/stdout
          ▼
  proxy de conversation ───► vrai codex app-server
          │ enregistrement local automatique
          ▼
 broker multi-conversations ── HTTP + SSE ──► WireGuard ──► app au premier plan
          │
          ├── HTTPS sortant ──► Firebase ──► événements filtrés en arrière-plan
          └── contrôle local 127.0.0.1:8786
```

Le broker écoute sur `10.14.0.1:8787` uniquement dans sa pile WireGuard en
mémoire et sur `127.0.0.1:8786` pour l’enregistrement local. Le système hôte ne
possède donc aucune route vers `10.14.0.0/24`. Il refuse par défaut une écoute
générale sur `0.0.0.0` ou `::`.

- WireGuard chiffre le trafic et le limite à l’application et à `10.14.0.1/32` ;
- le jeton partagé contient au moins 32 caractères et est stocké avec des permissions privées ;
- les écritures utilisent HMAC-SHA-256, un horodatage et un nonce anti-rejeu ;
- les autorisations exigent la biométrie ou le verrouillage système de l’appareil ;
- HTTP est acceptable uniquement à l’intérieur du tunnel WireGuard.
- les jetons FCM sont stockés dans un fichier privé en mode `600` ;
- les push ne contiennent que le type d’alerte, le nom de la conversation et
  l’étape courante du plan. Le contenu d’une demande, les commandes et le
  raisonnement restent dans le tunnel WireGuard et ne transitent pas par FCM.

Le nom du dossier sert de nom de projet. Un fichier facultatif `.codex-bridge.json` à la racine peut le personnaliser :

```json
{
  "projectId": "cake-pbx",
  "projectName": "Cake PBX"
}
```

Il peut aussi être placé sous `~/.config/codex-bridge/<nom-du-dossier>.json`. Ne stockez jamais de jeton dans ce fichier.

## Dépannage

- **`bind: address already in use` sur UDP `51820`** : arrêtez uniquement l’ancienne interface `wg-codex` ou le programme qui occupe ce port. Pour changer le port intégré, arrêtez le backend, modifiez `listenPort` dans le fichier privé `wireguard.json`, mettez à jour la redirection du routeur ainsi que l’endpoint de chaque appareil, puis redémarrez le backend.
- **`SocketException` ou connexion abandonnée** : vérifiez d’abord le handshake WireGuard, l’adresse `AllowedIPs`, l’endpoint public et la redirection UDP ; le jeton n’agit qu’une fois le transport établi.
- **`unauthorized`** : le jeton de l’application diffère de `bridge.token`.
- **Aucun appareil ADB** : activez le débogage USB, acceptez l’empreinte de la machine et vérifiez `adb devices`.
- **`address already in use`** : utilisez `codex-bridge-status`, puis arrêtez proprement l’ancien broker.
- **Aucune conversation** : appliquez la reconnexion de session requise, relancez IntelliJ et ouvrez une nouvelle conversation.
- **Conversation console absente** : seules les nouvelles exécutions chargent
  les hooks. Relancez plus tard cette conversation, ouvrez `/hooks`, puis
  approuvez **Synchronisation console Codex Bridge**.
- **Aucune notification en arrière-plan** : vérifiez que l’APK a été construite
  avec les quatre variables `CODEX_BRIDGE_FIREBASE_*`, que
  `codex-bridge status` indique `"push":{"enabled":true,"devices":1}` (ou
  davantage), que `firebase-service-account.json` correspond au même projet,
  puis contrôlez les canaux Android, Google Play Services et le journal du
  backend.
- **Horodatage hors fenêtre** : activez la date et l’heure automatiques sur la machine et l’appareil.
- **Ubuntu, service en échec** : consultez `journalctl --user -u codex-bridge -n 50`.
- **Inhibition demandée mais inactive** : vérifiez `caffeinate` sur macOS ou `systemd-inhibit` sur Ubuntu avec les commandes ci-dessus ; le détail de l’erreur apparaît aussi sous l’interrupteur mobile.

## Limites connues

- le broker conserve les 4 000 derniers événements en mémoire et ne les persiste pas ;
- les conversations interactives déjà chargées dans le serveur partagé Codex
  sont détectées automatiquement ; les conversations archivées ne sont pas chargées ;
- les consoles isolées (`--no-daemon`), les anciennes versions sans serveur
  partagé et les serveurs distants restent suivis par les hooks ; reconnectez
  ces consoles au serveur local pour activer leur contrôle ;
- Android est actuellement la seule cible mobile prise en charge ;
- les notifications en arrière-plan nécessitent Firebase Cloud Messaging,
  Google Play Services et une connexion Internet ; l’interface au premier plan
  continue de fonctionner sans Firebase ;
- Codex App Server évolue : après une mise à jour, relancez les tests du backend et du frontend.

## Intégration Eilik facultative

Le Bridge fonctionne sans robot. Sur un hôte équipé du serveur local Eilik,
la configuration se trouve dans `~/.config/codex-bridge/eilik.json`. Le serveur
doit déjà être actif sur la boucle locale. Il reçoit des noms d’actions,
sans texte de conversation ni chemin de projet.

```json
{
  "enabled": true,
  "url": "http://127.0.0.1:8765",
  "respect_silent_mode": true
}
```

Le Bridge signale une nouvelle instruction, une question ou autorisation
effectivement en attente et la réussite d’une tâche. Le mode nuit du robot
est prioritaire. Pour désactiver cette intégration, passez `enabled` à
`false` et relancez le service avec `codex-bridge restart`.
