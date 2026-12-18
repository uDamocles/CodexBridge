# Configuration et publication des sources

Le code fonctionne sans compte Firebase. L’application ouverte utilise le
flux direct du Bridge pour les conversations, les réponses, les autorisations
et les notifications locales. Firebase est réservé aux alertes en arrière-plan.
Fermer l’application ou la mettre en arrière-plan suspend le tunnel : sans
Firebase, aucune alerte n’est alors garantie.

## Construire avec ses propres paramètres

```bash
cp config/example.json config/local.json
# Renseigner les quatre paramètres du client Android, ou les laisser vides.
./scripts/build-android.sh --release
```

`config/local.json` est ignoré par Git. `CODEX_BRIDGE_BUILD_CONFIG` permet de
choisir un autre fichier JSON. Les quatre variables d’environnement
`CODEX_BRIDGE_FIREBASE_*` peuvent aussi être utilisées ensemble et ont priorité.
Pour construire explicitement sans Firebase, même si le fichier local existe :

```bash
CODEX_BRIDGE_WITHOUT_FIREBASE=true ./scripts/build-android.sh --release
```

Les paramètres Firebase du client sont inclus dans l’APK et ne sont pas un
secret serveur. La clé privée du compte de service reste exclusivement sur
l’hôte, sous `$CODEX_BRIDGE_CONFIG_DIR/firebase-service-account.json` ou
`~/.config/codex-bridge/firebase-service-account.json`. Le chemin peut aussi
être défini par `CODEX_BRIDGE_FIREBASE_CREDENTIALS`. Le backend démarre sans
ce fichier. Ne copiez jamais sa clé privée dans une configuration Flutter.

La configuration de la connexion (URL, jeton, endpoint et clés WireGuard)
reste modifiable dans les préférences et importable par QR code. Elle est
conservée dans le stockage sécurisé de l’appareil. Les adresses `10.14.0.x`
sont le réseau privé du protocole de tunnel, pas des adresses personnelles.

## Exporter le code public

```bash
python3 scripts/export-source.py /tmp/codex-bridge-source.tar.gz
```

L’export ne reprend que les sources et exemples publics. Il exclut les
configurations locales, historiques, archives existantes, APK, builds, caches,
réglages IDE et fichiers de signature. Il refuse les clés privées, clés API
Google et chemins personnels détectés dans les fichiers retenus. Les noms et
propriétaires de l’archive sont normalisés. Vérifiez le contenu avant de le
publier : ce contrôle automatisé ne peut pas identifier toute donnée privée.

Ne publiez pas le dossier de travail brut, qui peut encore contenir d’anciens
builds, sauvegardes et paramètres locaux ignorés. Si un futur dépôt Git contient
déjà des secrets dans son historique, `.gitignore` ne les retire pas.

La synchronisation des APK est désactivée par défaut. Pour l’activer :
`CODEX_BRIDGE_SYNC_KDRIVE=true CODEX_BRIDGE_KDRIVE_DIR=/destination`.

## Identité graphique et licences

Le modèle de thème sémantique et la palette proviennent de `cake_pbx` et sont
copiés dans `frontend/lib/design/` : aucun chemin vers ce projet voisin n’est
nécessaire pour construire. Les peintures unies et dégradées restent prises en
charge. Nunito Sans est fourni localement sous SIL OFL 1.1, sans téléchargement
de police à l’exécution. L’icône et le logo Codex Bridge sont propres au projet ; les sources et
le procédé de création sont décrits dans [docs/BRANDING.md](docs/BRANDING.md).

Le code est distribué sous GNU GPL version 3 uniquement (`GPL-3.0-only`).
Le texte complet figure dans [LICENSE](LICENSE). Les composants tiers
conservent leurs licences respectives.

## Examiner l’interface

`./scripts/preview.sh` construit un aperçu Flutter isolé, sans connexion au
Bridge ni à Firebase, et l’ouvre à l’adresse
`http://127.0.0.1:8799/preview.html`. Les contrôles Bureau, Tablette et Mobile
changent la largeur réelle de l’application intégrée. Les conversations sont
fictives ; l’application Android de production conserve son point d’entrée
`lib/main.dart`. Le thème Connectiva est visible en mode clair et sombre
dans cet aperçu.

Sur desktop, le Bridge et les conversations restent dans la colonne de gauche,
avec la conversation sélectionnée à droite. Sur tablette, la liste s’ouvre
depuis le bouton de menu. Sur mobile, une conversation s’ouvre en plein écran.
Les brouillons sont conservés pendant la navigation et les changements de
taille de fenêtre au cours de la session.
