# Utiliser Codex Bridge

[Retour au README](../README.fr.md) · [English](USAGE.md)

[Projets](#projets-et-historique) · [Favoris](#favoris-et-alertes) · [Archives](#archives) · [Mode Plan](#mode-plan) · [Terminal](#terminal-codex) · [Images](#messages-et-images) · [Suivi](#suivi-en-direct) · [Autorisations](#questions-et-autorisations) · [Fichiers](#commandes-et-fichiers) · [Préférences](#notifications-et-préférences)

## Projets et historique

Cliquez sur **+** dans le bandeau du Bridge ou près de **Conversations actives**. Dans la fenêtre
**Nouvelle conversation**, choisissez un projet ou saisissez le chemin
absolu de son dossier sur la machine. Le menu **Conversation** apparaît si le
Bridge connaît des conversations non archivées pour ce dossier. Sélectionnez-en
une puis cliquez sur **Ouvrir la conversation** pour retrouver son historique.

Par défaut, **Nouvelle conversation** reste sélectionnée. Vous pouvez lui donner
un nom avant de la créer. Le Bridge utilise le serveur Codex partagé, le démarre
au besoin et crée la conversation sans instruction initiale.
La configuration Codex du projet reste celle qui détermine modèle et permissions.

<img src="screenshots/fr/mobile-new-conversation.png" alt="Création d’une conversation : dossier du projet et nom facultatif" width="320">

Dans **Nouvelle conversation**, recherchez par nom ou chemin puis sélectionnez un projet.
Le bouton **Parcourir** du champ **Dossier du projet** explore les dossiers de la machine du Bridge, y compris depuis un téléphone. Le chemin reste modifiable.

Dans **Préférences → Général → Dossiers de projets**, les chemins sont enregistrés par machine dans `project-roots.json`. Par défaut, le Bridge propose `~/projects` si ce dossier existe. **Projet existant** affiche uniquement les sous-dossiers directs visibles, sans suivre les liens symboliques. Le bouton **Parcourir** permet de descendre plus loin. Une liste vide désactive les suggestions et la découverte des fils enregistrés.

La recherche de conversations inclut aussi les dossiers imbriqués. Le backend interroge l’index de Codex au démarrage, après modification des dossiers ou lors d’une actualisation manuelle. Seules les métadonnées sont mises en cache en mémoire. Dans les favoris comme dans le reste de la liste, les conversations actives précèdent les inactives, classées par dernière activité. Sélectionner une conversation inactive la reprend sur le serveur Codex partagé sans ouvrir de terminal. **Afficher les messages précédents** charge l’historique par pages, sur demande.

Le bandeau compte séparément les conversations actives, inactives et archivées. La recherche ne modifie pas les totaux. Une conversation est active si elle est connectée ou si un tour en cours peut être interrompu.

Recherchez une conversation par titre, projet ou dossier
dans la barre sous le bandeau du Bridge. Cliquez sur l’icône à droite du
champ pour afficher les archives en conservant votre recherche.
Cliquez à nouveau pour revenir à la liste habituelle.

Dans le fil ouvert, **⋮ → Actualiser** récupère les derniers messages. **Renommer** enregistre un titre de 80 caractères maximum sur le Bridge. Il reste visible au redémarrage. Un changement de nom dans Codex peut le remplacer.

**Fermer** retire le fil du Bridge et efface son nom personnalisé. L’historique reste sur l’hôte et le fil peut réapparaître après redémarrage du service. Pour le retrouver plus tard avec son classement, préférez **Archiver**.

## Favoris et alertes

Cliquez sur l’icône à gauche du titre pour ajouter ou retirer un favori.
Au survol, l’étoile montre le résultat du clic. Le menu **⋮** propose les
mêmes actions.
Les favoris portent une étoile jaune et restent en tête sur tous les appareils du Bridge,
même hors ligne. Dans chaque groupe actif, une question, une demande
d’autorisation, un résultat ou une nouvelle étape du plan fait remonter la
conversation en tête, même si les notifications sont coupées. La lire ou y
répondre ne change pas sa position. Seule une alerte plus récente dans une
autre conversation du groupe la fait reculer. Cet ordre est conservé pendant
la session de l’application. Les autres conversations sont classées par
connexion puis par dossier. **Retirer des favoris** rétablit
le classement habituel.

La pastille de la carte distingue une question, une autorisation, un plan à valider, une étape en cours et le résultat de la tâche. **Actions requises** compte les demandes en attente des conversations non archivées. Plusieurs demandes peuvent concerner le même fil.

## Archives

Ouvrez le menu **⋮** en haut à droite de la carte ou de la conversation,
puis choisissez **Archiver** ou **Désarchiver**.
Le classement est partagé entre les appareils de ce Bridge et persiste
sur l’hôte dans `conversation-catalog.json`, sans jeton ni transcription.
Une archive du Bridge laisse les travaux en cours continuer sur la machine.

Envoyer un nouveau message depuis l’application ou le terminal désarchive la
conversation. La consulter, se reconnecter ou recevoir une réponse de Codex
la laisse archivée. Un désarchivage manuel relance le délai configuré.

**Préférences → Général → Archivage des conversations** s’applique aux conversations suivies par le Bridge et à l’historique Codex indexé sur cette machine. Choisissez un délai de 1 à 3 650 jours, puis enregistrez.

- **Automatique** vérifie chaque heure, avec un délai de 14 jours par défaut.
- **Manuel** applique les mêmes règles quand vous choisissez **Archiver maintenant**.
- **Jamais** conserve uniquement l’archivage individuel depuis le menu de la conversation.

Le classement du Bridge laisse les fichiers Codex en place. Changer de mode conserve les archives existantes.

Le service vérifie les conversations une minute après son démarrage, puis toutes
les heures, même si l’application est fermée. Il consulte les historiques locaux
de Codex pour corriger les dates faussées par les reconnexions ou les changements
de réglages. Par défaut, après **plus de 14 jours**
sans activité, il les archive, sauf si elles sont en favoris, si une tâche est
en cours ou si une demande attend une réponse. Archiver un favori dans
l’application exige une confirmation et retire son étoile.
Si vous archivez un favori depuis le terminal, le Bridge retire son étoile au
désarchivage. Une étoile ajoutée depuis les archives reste en place.

## Mode Plan

Par exemple, envoyez `/plan Ajouter une recherche par projet et prévoir les tests`. Avec `/plan` seul, vous changez de mode sans envoyer de demande.

Sur les sessions Codex partagées compatibles, passez d’**Exécution** à **Plan** près du champ de saisie ou tapez `/plan` suivi de votre demande. Répondez aux questions dans la conversation. Quand Codex termine sa proposition, la carte indique **Plan à valider**. Vous pouvez copier le plan ou choisir **Affiner le plan** pour le préciser. **Implémenter le plan** lance le travail en mode Exécution à partir de la dernière proposition complète. Les précédentes restent consultables.

Le changement de mode nécessite une conversation non archivée sur un serveur partagé compatible. Attendez la fin de la tâche et traitez les demandes en attente. Pendant l’exécution, dépliez le panneau des étapes pour distinguer ce qui est terminé, en cours ou à faire.

## Terminal Codex

Dans une conversation active non archivée, ouvrez **⋮ → Commandes / · Terminal Codex**. Sur tablette et ordinateur, le raccourci près d’**Envoyer** conserve votre brouillon.

Tapez `/` dans le terminal pour afficher les commandes de votre installation. Essayez `/status` pour voir la session, `/model` pour le modèle ou `/permissions` pour les autorisations. Selon la version, vous trouverez aussi `/compact`, `/review`, `/diff`, `/fork` et `/resume`. Les fichiers et le compte utilisés sont ceux de l’hôte.

En saisissant `/status` directement dans le champ de message, vous ouvrez le terminal avec la commande en attente. Cliquez sur **Exécuter /status** pour la lancer. Les commandes en `/` suivent ce parcours, sauf `/plan` sur les sessions compatibles.

Sur ordinateur, utilisez le clavier physique pour les raccourcis du terminal. Sur les petits écrans tactiles, une barre de raccourcis apparaît sous le terminal.

Le bouton palette du terminal mémorise un thème sur cet appareil. Connectiva suit le thème de l’application. Vous pouvez aussi choisir Dracula, Nord, Monokai, Solarized Dark, Solarized Light ou GitHub Light.

Le terminal exige un CLI compatible avec `codex resume --remote`. Sur macOS et Ubuntu, installez Python 3. L’hôte Windows natif utilise ConPTY. Dans WSL, suivez la procédure Ubuntu. Vous pouvez définir `CODEX_BRIDGE_TERMINAL_CODEX_BIN` pour choisir l’exécutable.
Les anciens proxys IDE isolés conservent leur vue classique. Les conversations
créées dans l’application utilisent le serveur partagé. Fermer le terminal ou
exécuter `/quit` détache ce client sans arrêter le serveur. Les flux terminal
restent en mémoire, avec un tampon limité et une expiration après dix minutes
sans connexion. Le Bridge ne conserve pas de transcription du terminal sur disque.

[Consulter la référence des commandes interactives de Codex](https://developers.openai.com/codex/cli/slash-commands/).

## Messages et images

Les réponses affichent les titres, le gras, l’italique, les listes, le code, les citations et les tableaux Markdown. Le bouton de copie de la réponse conserve le Markdown original. Cliquez sur **Copier le code** en haut à droite d’un bloc pour copier uniquement son contenu, indentation comprise. Cliquez sur un lien pour l’ouvrir. Le bouton voisin affiche « Copier l'url » suivi de l’adresse au survol et copie uniquement cette adresse au clic. Les images externes restent des liens jusqu’à leur ouverture.

Sur macOS et Android, sélectionnez plusieurs images avec le trombone. Si votre système le permet, collez une capture à la fois avec **Cmd+V**, **Ctrl+V** ou **Coller**. Retirez les miniatures inutiles avant l’envoi. Un message accepte huit images au maximum, avec ou sans texte, pour un total de 8 Mio. **Entrée** envoie et **Maj+Entrée** ajoute une ligne.

Survolez une miniature d’image consultée par Codex ou faites un appui long pour
afficher son chemin. Touchez-la pour l’agrandir. Si l’original est indisponible,
la visionneuse conserve la miniature. Les commandes de zoom permettent aussi d’ajuster l’image à la fenêtre.

## Suivi en direct

L’en-tête de détail identifie le projet et le modèle/niveau de raisonnement
rapportés par Codex. Pendant un tour, un bandeau suit les résumés de raisonnement,
les outils et la vérification automatique des autorisations. Le temps écoulé
apparaît lorsque le début du tour est connu.
Un changement via `/model` dans la console actualise aussi ces métadonnées sans
redémarrer le tour.

Le bandeau au-dessus de la saisie signale aussi le compactage du contexte. Si la session le permet, envoyez une précision avec **Guider Codex** pendant la tâche. Pour arrêter le tour, utilisez le bouton d’arrêt ou **⋮ → Interrompre**.

Remontez le fil pour lire sans être déplacé par les nouvelles réponses. Pour reprendre le suivi automatique, cliquez sur **↓**, envoyez un message ou lancez l’implémentation du plan.

## Questions et autorisations

Ouvrez la demande dans le fil. Pour chaque question, choisissez une option ou saisissez une **Réponse personnalisée**, puis cliquez sur **Envoyer les réponses**.

Vérifiez la commande, les fichiers et les droits demandés. Selon la demande, accordez l’accès pour ce tour ou pour la session, ou refusez-le. Confirmez votre réponse avec l’authentification de l’appareil. Sur Linux, utilisez le terminal Codex ou la session d’origine.

## Commandes et fichiers

Une commande se déplie par défaut uniquement en dernière position du fil. Dès qu’une autre tuile arrive, la commande se replie et reste consultable au clic. Dépliez les commandes précédentes pour retrouver une exécution. Dans **Voir la commande et la sortie**, copiez séparément la commande ou son résultat.

Les fichiers modifiés présentent un court diff, les numéros de ligne et les
compteurs d’ajouts et suppressions. Utilisez **Voir le diff complet** pour examiner la modification ou **Fichier complet** pour lire la version actuelle
dans une modale en lecture seule. Le fichier est chargé à la demande depuis le
projet de la conversation sur la machine.
La lecture concerne les fichiers texte UTF-8 jusqu’à 2 Mio situés dans le dossier
du projet. Les liens proviennent des modifications, y compris celles conservées
en cache avant une reconnexion.

![Fichier complet ouvert depuis un aperçu compact des modifications](screenshots/fr/desktop-file-modal.png)

## Notifications et préférences

Sur mobile, choisissez une rubrique dans le menu. Sur tablette, le panneau des conversations se masque pour agrandir le fil. Sur ordinateur, la liste et la conversation restent côte à côte.

- **Général** enregistre automatiquement le thème clair ou sombre et la langue de cet appareil. Le français, l’anglais, l’allemand, l’espagnol, l’italien et le néerlandais sont disponibles. Les dossiers de projets et les règles d’archivage concernent l’hôte.
- **Réserve hebdomadaire** dans **Général** définit le pourcentage minimum à conserver. Avec une réserve de 20 %, le Bridge suspend les nouveaux envois dès que Codex indique 20 % restants ou moins, ou si le quota ne peut pas être vérifié. Le seuil est partagé par les appareils de cet hôte. Videz le champ ou saisissez 0 pour désactiver la protection. Les tours déjà lancés et les commandes du terminal peuvent encore consommer du quota. Sur ordinateur et tablette, la jauge affiche le pourcentage hebdomadaire restant communiqué par Codex. Survolez-la ou touchez-la pour voir la date et l’heure locales de réinitialisation.
- **Connexion** permet de [configurer l’accès](../README.fr.md#2-associer-un-appareil) par URL et jeton ou de scanner le QR sur Android. Enregistrez les modifications manuelles. Les champs en cours d’édition restent en place lors d’un changement d’onglet.
- **Notifications et activité** regroupe les notifications du Bridge, le mode silencieux de l’hôte et le blocage de la veille sur les systèmes compatibles. Couper les sons de Codex laisse les notifications actives. Les alertes du robot Eilik sont indépendantes.
- **Maintenance** permet de redémarrer le service, d’arrêter l’application ou de supprimer la connexion de cet appareil après confirmation. Consultez ici les versions de la CLI et du serveur. L’hôte recherche par défaut une version stable du serveur Codex toutes les 24 h. Sélectionnez **Mettre à jour maintenant** pour lancer le contrôle manuellement. Le Bridge attend la fin des tâches et la résolution des demandes. Il ferme ses propres terminaux, lance la mise à jour puis les rouvre sur les mêmes conversations, même si la mise à jour échoue. Le texte non envoyé dans le terminal peut être perdu. La CLI se met à jour séparément.
- **Documentation** reste accessible hors ligne, même avant l’association. Recherchez des mots dans les chapitres, copiez une commande ou ouvrez les licences des dépendances.

Le réglage **Notifications du Bridge** est partagé entre les appareils compatibles. Les cartes restent à jour même si les notifications sont coupées. Autorisez les notifications système sur macOS ou Android. Sur Mac, elles fonctionnent aussi fenêtre réduite, tant que l’application tourne. Sur Android, le direct fonctionne au premier plan sans Firebase. Les alertes en arrière-plan nécessitent [Firebase côté application et hôte](#configuration).

<details>
<summary>Voir les préférences sur tablette et la documentation sur desktop</summary>

![Préférences sur tablette : langue et mode clair ou sombre](screenshots/fr/tablet-preferences.png)

![Documentation sur desktop : navigation, recherche et guide intégré](screenshots/fr/desktop-documentation.png)

</details>

Le contrôle d’une conversation dépend des capacités exposées par la session
Codex connectée. Codex Bridge ne donne pas accès aux autres modèles de
JetBrains AI Assistant.

## Lancer sur macOS

La cible Flutter macOS reprend le même tableau de bord en deux volets. Avec
Flutter et Xcode entièrement installés, lancez depuis la racine du dépôt :

```bash
scripts/run-macos.sh
```

Le script utilise le backend local et son jeton privé existant, transmis au
lancement, sans l’intégrer au binaire. L’API locale reste limitée à la boucle
locale et exige la même authentification et les mêmes signatures que l’API
distante. Le tunnel WireGuard intégré reste propre à Android.

Une configuration de développement différente peut être fournie à l’exécution
par `CODEX_BRIDGE_DESKTOP_CONFIG_JSON` ou par un fichier JSON désigné avec
`CODEX_BRIDGE_DESKTOP_CONFIG`, contenant un objet de connexion ou une liste de
ces objets. Gardez ces fichiers privés et hors du dépôt.

Pour une **installation locale optimisée**, lancez
`python3 scripts/install-macos-local.py --release --launch`. Le script compile
le client macOS, installe `CodexBridge.app` dans Applications (ou votre dossier
Applications personnel) et conserve la copie précédente. Les installations
suivantes gardent le mode choisi. Utilisez `--debug` pour retrouver le client
de débogage préalablement compilé.
Le lanceur lit le profil privé du Bridge à l’ouverture. Les identifiants restent
hors du paquet. Le fichier privé optionnel
`~/.config/codex-bridge/desktop.json` remplace la connexion locale par défaut.
Ajoutez `--launch` pour ouvrir l’application et vérifier la version en cours.
Tant que le lanceur local est actif, il détecte les mises à jour et transmet
en mémoire la conversation sélectionnée et les brouillons à la nouvelle version.
Seul le mode débogage réutilise les plugins natifs existants. Recompilez le client de débogage après une modification native. Pour une publication, utilisez la procédure de distribution.

## Configuration

Les exemples publics ne contiennent aucun identifiant de déploiement.
Les paramètres de connexion de l’appareil sont modifiables dans l’application
et conservés dans son stockage sécurisé. L’hôte conserve sa configuration
dans son répertoire de configuration utilisateur, configurable avec
`CODEX_BRIDGE_CONFIG_DIR`.

### Configuration Firebase optionnelle

Pour une construction sans Firebase, aucun fichier supplémentaire n’est requis.
Pour l’activer, copiez l’exemple puis renseignez les quatre paramètres du
client Android de votre propre projet Firebase :

```bash
cp config/example.json config/local.json
# Modifier config/local.json avec votre configuration client Android.
./scripts/build-android.sh --release
```

Le fichier `config/local.json` est ignoré par Git. Vous pouvez choisir un autre
fichier avec `CODEX_BRIDGE_BUILD_CONFIG=/chemin/config.json`. Les variables
suivantes, fournies ensemble, ont priorité sur le fichier :

| Variable | Paramètre Firebase |
| --- | --- |
| `CODEX_BRIDGE_FIREBASE_API_KEY` | Clé API du client Android |
| `CODEX_BRIDGE_FIREBASE_APP_ID` | Identifiant de l’application Android |
| `CODEX_BRIDGE_FIREBASE_SENDER_ID` | Identifiant de l’expéditeur FCM |
| `CODEX_BRIDGE_FIREBASE_PROJECT_ID` | Identifiant du projet Firebase |

Pour construire explicitement sans Firebase, même si une configuration locale
existe :

```bash
CODEX_BRIDGE_WITHOUT_FIREBASE=true ./scripts/build-android.sh --release
```

Les paramètres du client sont inclus dans l’APK. La **clé privée du compte de
service** reste exclusivement sur l’hôte, dans
`~/.config/codex-bridge/firebase-service-account.json`, ou à l’emplacement
défini par `CODEX_BRIDGE_FIREBASE_CREDENTIALS`. Le backend accepte l’absence
de ce fichier. Ne placez jamais cette clé privée dans une configuration Flutter.

Les réseaux `10.14.0.x` présents dans le code sont les adresses privées du
tunnel intégré. Ils ne désignent pas une machine personnelle.
