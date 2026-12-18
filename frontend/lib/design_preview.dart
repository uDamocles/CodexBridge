// Isolated visual preview. This entry point uses synthetic conversations and
// never opens a Bridge connection or initializes Firebase.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'conversation_editor.dart';
import 'bridge_controller.dart';
import 'bridge_api.dart';
import 'dev_relaunch.dart';
import 'terminal_connection.dart';
import 'terminal_page.dart';
import 'models.dart';
import 'project_store.dart';
import 'preferences/preferences_workspace.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final navigator = GlobalKey<NavigatorState>();
  final controller = PreviewController(
    includeArchive: true,
    showAlerts: Uri.base.queryParameters['screen'] == 'alerts',
  )..runtime('preview::one')!.favorite = true;
  if (Uri.base.queryParameters['screen'] == 'plan') {
    controller.showPlanPreview();
    // Open the proposal directly even when the phone layout starts on the list.
    DevRelaunch.selected = 'preview::one';
  }
  if (Uri.base.queryParameters['screen'] == 'image') {
    controller.runtime('preview::one')!.canOpenTerminal = true;
    final bytes = await controller.readViewedImage('preview::one', 'demo');
    controller
        .runtime('preview::one')!
        .events
        .add(
          BridgeEvent(
            sequence: 9,
            at: DateTime.now(),
            kind: 'item',
            method: 'item/completed',
            text: '',
            data: {
              'item': {
                'type': 'imageView',
                'id': 'sample-image',
                'path': '/workspace/app/assets/codex_bridge_icon.png',
                'imageRef': 'demo',
                'thumbnail': base64Encode(bytes),
              },
            },
          ),
        );
  }
  if (Uri.base.queryParameters['screen'] == 'history') {
    // ignore: invalid_use_of_visible_for_testing_member
    controller.applyHistoryForTesting(PreviewController.connection, [
      StoredThread(
        'design',
        'Maquettes du tableau de bord',
        '/workspace/design',
        'design',
        DateTime.now().subtract(const Duration(days: 2)),
      ),
      StoredThread(
        'cache',
        'Cache de la documentation',
        '/workspace/app/docs',
        'Documentation',
        DateTime.now().subtract(const Duration(days: 5)),
      ),
      for (final (index, title) in [
        'Recherche par projet',
        'Raccourcis du terminal',
        'Notifications de bureau',
        'Traduction du guide',
        'Tests sur tablette',
        'Préférences de connexion',
        'Préparation de la version',
      ].indexed)
        StoredThread(
          'history-$index',
          title,
          '/workspace/app',
          'app',
          DateTime.now().subtract(Duration(days: index + 6)),
        ),
    ]);
  }
  runApp(
    CodexBridgeApp(
      navigatorKey: navigator,
      controller: controller,
      initialDarkMode: Uri.base.queryParameters['theme'] == 'dark',
      initialLanguage: Uri.base.queryParameters['lang'] ?? 'fr',
      initialPreferencesTab: switch (Uri.base.queryParameters['screen']) {
        'documentation' => PreferenceTab.documentation,
        'preferences' => PreferenceTab.general,
        'notifications' => PreferenceTab.activity,
        'connection' => PreferenceTab.connection,
        'maintenance' => PreferenceTab.maintenance,
        _ => null,
      },
    ),
  );
  if (Uri.base.queryParameters['screen'] == 'projects') {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      showDialog<String>(
        context: navigator.currentState!.overlay!.context,
        builder: (_) => ConversationEditor(
          controller: controller,
          connectionId: PreviewController.connection.id,
        ),
      );
    });
  }
  if (Uri.base.queryParameters['screen'] == 'terminal') {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      navigator.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => CodexTerminalPage(
            controller: controller,
            projectId: 'preview::two',
          ),
        ),
      );
    });
  }
}

class PreviewController extends BridgeController {
  CodexUpdateStatus _updates = const CodexUpdateStatus(
    automatic: true,
    cli: '1.2.0',
    server: '1.2.0',
    state: 'current',
  );

  @override
  CodexUpdateStatus? codexUpdate(String id) => _updates;

  @override
  Future<void> updateCodex(String id, {bool? automatic}) async {
    _updates = CodexUpdateStatus(
      automatic: automatic ?? _updates.automatic,
      cli: _updates.cli,
      server: _updates.server,
      state: automatic == null ? 'waiting' : 'current',
    );
    notifyListeners();
  }

  int? _previewReserve;
  @override
  int? weeklyReserve(String id) => _previewReserve ?? super.weeklyReserve(id);
  @override
  Future<void> saveWeeklyReserve(String id, int percent) async {
    _previewReserve = percent;
    notifyListeners();
  }

  PreviewController({
    bool includeArchive = false,
    bool showAlerts = false,
    int? weeklyRemaining = 73,
  }) : super(ProjectStore()) {
    loaded = true;
    final at = DateTime.now().toUtc();
    // ignore: invalid_use_of_visible_for_testing_member
    applySnapshotForTesting(
      connection,
      BrokerSnapshot.fromJson({
        'lastSequence': 9,
        'weeklyReserve': 0,
        if (weeklyRemaining != null)
          'weeklyLimit': {
            'remainingPercent': weeklyRemaining,
            'resetsAt': at.add(const Duration(days: 3)).toIso8601String(),
          },
        'canCreateConversations': true,
        'settings': {'phoneNotifications': true},
        'push': {'enabled': false, 'devices': 0},
        'sessions': [
          {
            'sessionId': 'one',
            'model': 'example-model',
            'reasoningEffort': 'high',
            'turnStartedAt': at
                .subtract(const Duration(minutes: 2))
                .toIso8601String(),
            'projectName': 'Application mobile',
            'projectDirectory': '/workspace/app',
            'displayName': 'Nouvelle interface Connectiva',
            'connected': true,
            'turnInProgress': true,
            'lastActivity': at.toIso8601String(),
          },
          {
            'sessionId': 'two',
            if (showAlerts)
              'approvals': [
                {
                  'id': 'demo-question',
                  'method': 'item/tool/requestUserInput',
                  'questions': [
                    {
                      'id': 'mode',
                      'question': 'Quel mode de notification préférez-vous ?',
                    },
                  ],
                },
              ],
            'projectName': 'API du Bridge',
            'projectDirectory': '/workspace/api',
            'displayName': 'Notifications en direct',
            'connected': true,
            'source': 'console',
            'canOpenTerminal': true,
            'lastActivity': at.toIso8601String(),
          },
          {
            'sessionId': 'three',
            'projectName': 'Documentation',
            'displayName': 'Préparer la version publique',
            'connected': true,
            'lastActivity': at.toIso8601String(),
          },
          if (showAlerts)
            {
              'sessionId': 'permission',
              'projectName': 'Interface',
              'displayName': 'Mettre à jour les icônes',
              'connected': true,
              'turnInProgress': true,
              'lastActivity': at.toIso8601String(),
              'approvals': [
                {
                  'id': 'demo-permission',
                  'method': 'item/fileChange/requestApproval',
                  'reason': 'Autoriser la modification des fichiers ?',
                },
              ],
            },
          if (includeArchive)
            {
              'sessionId': 'archived',
              'source': 'console',
              'projectName': 'Documentation',
              'displayName': 'Guide PDF',
              'archived': true,
              'connected': false,
              'lastActivity': at
                  .subtract(const Duration(days: 1))
                  .toIso8601String(),
            },
        ],
        'events': [
          {
            'sequence': 9,
            'sessionId': 'one',
            'method': 'thread/tokenUsage/updated',
            'at': at.toIso8601String(),
            'data': {
              'tokenUsage': {
                'last': {'totalTokens': 107520},
                'modelContextWindow': 256000,
              },
            },
          },
          {
            'sequence': 7,
            'sessionId': 'one',
            'itemId': 'preview-file-change',
            'kind': 'item',
            'method': 'item/completed',
            'at': at.toIso8601String(),
            'data': {
              'item': {
                'id': 'preview-file-change',
                'type': 'fileChange',
                'status': 'completed',
                'changes': [
                  {
                    'path': 'lib/bridge_status.dart',
                    'kind': {'type': 'update'},
                    'diff': '@@ -12,3 +12,4 @@\n class BridgeStatus {\n-  final bool ready = false;\n+  final bool ready = true;\n+  final bool liveUpdates = true;\n }',
                  },
                ],
              },
            },
          },
          {
            'sequence': 1,
            'sessionId': 'one',
            'itemId': 'preview-user',
            'kind': 'item',
            'method': 'item/completed',
            'at': at.toIso8601String(),
            'data': {
              'item': {
                'id': 'preview-user',
                'type': 'userMessage',
                'content': [
                  {
                    'type': 'text',
                    'text': Uri.base.queryParameters['lang'] == 'en'
                        ? 'Update the conversation layout.'
                        : 'Adapte la présentation des conversations.',
                  },
                ],
              },
            },
          },
          {
            'sequence': 2,
            'sessionId': 'one',
            'kind': 'message_delta',
            'text': 'J’harmonise les composants avec le thème Cake : typographie Nunito, palette Connectiva et surfaces plus lisibles.',
            'at': at.toIso8601String(),
          },
          {
            'sequence': 8,
            'sessionId': 'one',
            'itemId': 'preview-command',
            'kind': 'item',
            'method': 'item/completed',
            'at': at.toIso8601String(),
            'data': {
              'item': {
                'id': 'preview-command',
                'type': 'commandExecution',
                'command': 'flutter test test/widget_test.dart',
                'aggregatedOutput': 'All tests passed!',
                'status': 'completed',
                'exitCode': 0,
                'durationMs': 2130,
                'cwd': '/workspace/app',
              },
            },
          },
          {
            'sequence': 3,
            'sessionId': 'one',
            'kind': 'event',
            'method': 'turn/plan/updated',
            'at': at.toIso8601String(),
            'data': {
              'plan': [
                {
                  'step': 'Reprendre les composants Cake',
                  'status': 'completed',
                },
                {
                  'step': 'Vérifier les différentes tailles d’écran',
                  'status': 'in_progress',
                },
                {
                  'step': 'Construire l’application Android',
                  'status': 'pending',
                },
              ],
            },
          },
          {
            'sequence': 4,
            'sessionId': 'two',
            'kind': 'message_delta',
            'text': 'Le flux direct reste disponible **sans configuration Firebase**. Les réponses et les autorisations sont synchronisées.\n\n[Documentation du projet](https://example.org/codex-bridge)',
            'at': at.toIso8601String(),
          },
          {
            'sequence': 5,
            'sessionId': 'three',
            'kind': 'message_delta',
            'text': 'La configuration locale est séparée des sources. L’export public est prêt à être vérifié.',
            'at': at.toIso8601String(),
          },
          {
            'sequence': 6,
            'sessionId': 'three',
            'kind': 'turn_completed',
            'method': 'turn/completed',
            'data': {
              'turn': {'status': 'completed'},
            },

            'at': at.toIso8601String(),
          },
        ],
      }),
    );
  }

  ArchivePolicy _policy = (mode: ArchiveMode.automatic, days: 14, count: 0);
  @override
  Future<ArchivePolicy> archivePolicy(
    String id, {
    ArchiveMode? mode,
    int? days,
    bool run = false,
  }) async => _policy = (
    mode: mode ?? _policy.mode,
    days: days ?? _policy.days,
    count: 0,
  );

  @override
  Future<String> reopen(ProjectRuntime item) async {
    if (item.indexedOnly) {
      item
        ..connected = true
        ..indexedOnly = false
        ..canPrompt = true;
      notifyListeners();
    }
    return item.runtimeId;
  }

  @override
  Future<EarlierTurns> earlierTurns(String id, String cursor) async =>
      (events: <BridgeEvent>[], cursor: '');
  List<String> _roots = ['/workspace', '/personal'];
  @override
  Future<List<String>> projectRoots(String id, [List<String>? roots]) async {
    if (roots != null) _roots = List.of(roots);
    return List.of(_roots);
  }

  static const _folders = {
    '': [
      HostFolder('/workspace', 'workspace'),
      HostFolder('/personal', 'personal'),
      HostFolder('/home', 'home'),
    ],
    '/workspace': [
      HostFolder('/workspace/app', 'app'),
      HostFolder('/workspace/api', 'api'),
      HostFolder('/workspace/design', 'design'),
    ],
    '/personal': [HostFolder('/personal/archive', 'archive')],
    '/home': [HostFolder('/home/sandbox', 'sandbox')],
  };
  @override
  Future<ProjectScan> scanProjects(String id) async => (
    projects: [for (final root in _roots) ...?_folders[root]],
    partial: false,
  );
  @override
  Future<FolderListing> browseFolders(String id, String path) async => (
    folders: _folders[path] ?? const [],
    parent: path.lastIndexOf('/') <= 0
        ? ''
        : path.substring(0, path.lastIndexOf('/')),
  );

  static const connection = ProjectConfig(
    id: 'preview',
    name: 'Mon espace de travail',
    baseUrl: 'http://127.0.0.1:8787',
    token: '',
    enabled: true,
  );

  @override
  BridgeTerminalConnection terminalConnection(String id) =>
      PreviewTerminalConnection();

  @override
  Future<void> refresh(String id) async {}
  @override
  Future<void> markConversationViewed(String id) async {}
  @override
  Future<void> saveProject(ProjectConfig project) async {}
  @override
  Future<Uint8List> readViewedImage(String id, String reference) async =>
      (await rootBundle.load('assets/branding/codex_bridge_icon.png')).buffer
          .asUint8List();

  @override
  Future<String> readChangedFile(String id, String itemId, String path) async =>
      'class BridgeStatus {\n  final bool ready = true;\n  final bool liveUpdates = true;\n}\n';

  void showPlanPreview() {
    final item = runtime('preview::one')!;
    item
      ..canOpenTerminal = true
      ..favorite = true
      ..turnInProgress = false
      ..collaborationMode = 'plan'
      ..turnId = 'design'
      ..planId = 'proposal';
    item.events.clear();
    item.events.add(
      BridgeEvent(
        sequence: 10,
        sessionId: 'one',
        turnId: item.turnId,
        itemId: item.planId,
        at: DateTime.now(),
        kind: 'item',
        method: 'item/completed',
        text: '',
        data: const {
          'item': {
            'type': 'plan',
            'id': 'proposal',
            'text':
                '## Recherche dans les conversations\n\nRetrouver un échange par **projet** ou par titre.\n\n'
                '1. Indexer les titres et les noms de dossiers.\n2. Filtrer la liste pendant la saisie.\n3. Conserver la conversation ouverte.\n\n'
                '### Vérification\n\nTester les accents, les archives et une recherche sans résultat.',
          },
        },
      ),
    );
  }

  @override
  Future<void> setPlanMode(String id, bool enabled) async {
    runtime(id)!.collaborationMode = enabled ? 'plan' : 'default';
    notifyListeners();
  }

  @override
  Future<void> implementPlan(
    String id,
    String planId,
    String instruction,
  ) async {
    final item = runtime(id)!;
    item
      ..collaborationMode = 'default'
      ..planId = ''
      ..turnInProgress = true
      ..turnId = 'implementation'
      ..implementationTurn = 'implementation';
    await sendPrompt(id, instruction);
  }

  @override
  Future<void> sendPrompt(
    String id,
    String text, {
    List<PromptImage> images = const [],
  }) async {
    final item = runtime(id);
    if (item == null) return;
    if (item.archived) {
      item.archived = false;
      item.connected = true;
      item.canPrompt = true;
    }
    item.planId = '';
    item.events.add(
      BridgeEvent(
        sequence: item.events.length + 100,
        at: DateTime.now(),
        kind: 'message_delta',
        method: 'item/agentMessage/delta',
        text: 'Aperçu visuel · aucun message envoyé.',
      ),
    );
    notifyListeners();
  }

  @override
  Future<void> interrupt(String id) async {}

  @override
  Future<void> restartBackend(String connectionId) async {}
  @override
  Future<void> removeProject(String id) async {}
  @override
  Future<void> renameConversation(String id, String name) async {
    runtime(id)?.customName = name;
    notifyListeners();
  }

  int _created = 0;
  @override
  Future<String> createConversation(
    String connectionId,
    String directory, {
    String name = '',
  }) async {
    final sessionId = 'created-${++_created}';
    final id = 'preview::$sessionId';
    final sessions = [
      for (final item in conversations)
        {
          'sessionId': item.sessionId,
          'projectName': item.projectName,
          'projectDirectory': item.projectDirectory,
          'displayName': item.customName,
          'connected': item.connected,
          'turnInProgress': item.turnInProgress,
          'archived': item.archived,
          'favorite': item.favorite,
          'source': item.source,
          'canOpenTerminal': item.canOpenTerminal,
          'lastActivity': item.lastActivity.toIso8601String(),
        },
      {
        'sessionId': sessionId,
        'projectName': directory.split('/').last,
        'projectDirectory': directory,
        'displayName': name,
        'connected': true,
        'source': 'console',
        'canOpenTerminal': true,
        'lastActivity': DateTime.now().toIso8601String(),
      },
    ];
    // ignore: invalid_use_of_visible_for_testing_member
    applySnapshotForTesting(
      connection,
      BrokerSnapshot.fromJson({
        'lastSequence': 100 + _created,
        'canCreateConversations': true,
        'sessions': sessions,
        'events': [],
      }),
    );
    notifyListeners();
    return id;
  }

  @override
  Future<void> setConversationFavorite(String id, bool favorite) async {
    runtime(id)?.favorite = favorite;
    notifyListeners();
  }

  @override
  Future<void> setConversationArchived(
    String id,
    bool archived, {
    bool removeFavorite = false,
  }) async {
    if (archived && removeFavorite) runtime(id)?.favorite = false;
    runtime(id)?.archived = archived;
    notifyListeners();
  }

  @override
  Future<void> closeConversation(String id) async {}
  @override
  Future<BrokerSleepSettings> setPreventSleep(
    String connectionId,
    bool enabled,
  ) async => BrokerSleepSettings.fromJson({'preventSleep': enabled});
  @override
  Future<BrokerSleepSettings> setSilentMode(
    String connectionId,
    bool enabled,
  ) async => BrokerSleepSettings.fromJson({'silentMode': enabled});
  @override
  Future<BrokerSleepSettings> setPhoneNotifications(
    String connectionId,
    bool enabled,
  ) async => BrokerSleepSettings.fromJson({'phoneNotifications': enabled});
}

// Demo transport for the viewer. It opens no process and performs no network I/O.
class PreviewTerminalConnection extends BridgeTerminalConnection {
  PreviewTerminalConnection()
    : super(BridgeApi(PreviewController.connection), 'two');
  final frames = StreamController<Map<String, Object?>>();
  final sent = <String>[];
  int sequence = 0;
  @override
  Stream<Map<String, Object?>> get output => frames.stream;
  void emit(String value) => frames.add({
    'sequence': ++sequence,
    'data': base64Encode(utf8.encode(value)),
  });
  @override
  Future<void> start(int cols, int rows) async {
    ready = true;
    emit(
      '\x1b[2J\x1b[H\x1b[1;34mCodex\x1b[0m · aperçu du terminal\r\n\r\nDonnées de démonstration · aucune commande exécutée.\r\n\r\n'
      '\x1b[48;2;248;248;248m› Vérifie les notifications.\x1b[0m\r\n\r\n'
      '\x1b[38;2;145;160;170m  3 commandes terminées\x1b[0m\r\n'
      '\x1b[32m✓\x1b[0m Les vérifications sont terminées.\r\n\r\n'
      '\x1b[1;38;2;255;0;60mNotifications actives\x1b[0m\r\n'
      '\x1b[38;5;214mRésultat\x1b[0m · Tous les tests passent.\r\n\r\n'
      'Tapez / pour ouvrir les commandes Codex.\r\n',
    );
    notifyListeners();
  }

  @override
  void send(String data) {
    sent.add(data);
    if (data == '/') {
      emit(
        '\r\n/model       Modèle et raisonnement\r\n/permissions Permissions\r\n/status      État de la session\r\n/compact     Compacter le contexte\r\n/review      Revue du code\r\n/fork        Dupliquer la conversation\r\n',
      );
    }
  }

  @override
  void resize(int cols, int rows) {}
  @override
  Future<void> pause() async {}
  @override
  void resume() {}
  @override
  Future<void> reconnect() => start(80, 24);
  @override
  Future<void> close() async {
    if (!frames.isClosed) await frames.close();
  }
}
