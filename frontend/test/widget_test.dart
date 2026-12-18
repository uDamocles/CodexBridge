import 'dart:convert';

import 'package:codex_bridge/app.dart';
import 'package:codex_bridge/push_notifications.dart';
import 'package:codex_bridge/bridge_controller.dart';
import 'package:codex_bridge/models.dart';
import 'package:codex_bridge/project_page.dart';
import 'package:codex_bridge/project_store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryProjectStore extends ProjectStore {
  MemoryProjectStore([this.projects = const []]);

  List<ProjectConfig> projects;

  @override
  Future<List<ProjectConfig>> load() async => projects;

  @override
  Future<void> save(List<ProjectConfig> projects) async {
    this.projects = projects;
  }
}

class DashboardTestController extends BridgeController {
  DashboardTestController({
    required this.testConnections,
    this.testConversations = const [],
    this.online = true,
    this.loading = false,
    this.error,
    this.testSleepSettings,
  }) : super(MemoryProjectStore()) {
    loaded = true;
  }

  final List<ProjectConfig> testConnections;
  final List<ProjectRuntime> testConversations;
  final bool online;
  final bool loading;
  final String? error;
  BrokerSleepSettings? testSleepSettings;
  bool closeCalled = false;
  bool? preventSleepUpdate;
  bool? silentModeUpdate;
  bool? phoneNotificationsUpdate;
  bool restartCalled = false;
  String? renamedConversation;
  String? viewedConversation;
  String? sentPrompt;
  bool interruptCalled = false;

  @override
  Future<void> sendPrompt(
    String id,
    String text, {
    List<PromptImage> images = const [],
  }) async {
    sentPrompt = text;
  }

  @override
  Future<void> interrupt(String id) async {
    interruptCalled = true;
  }

  @override
  List<ProjectConfig> get connections => testConnections;

  @override
  List<ProjectRuntime> get conversations => testConversations;

  @override
  List<ProjectRuntime> get projects => testConversations;

  @override
  ProjectRuntime? runtime(String id) {
    for (final runtime in testConversations) {
      if (runtime.runtimeId == id) return runtime;
    }
    return null;
  }

  @override
  bool connectionOnline(String id) => online;

  @override
  bool connectionLoading(String id) => loading;

  @override
  String? connectionError(String id) => error;

  @override
  BrokerSleepSettings? sleepSettings(String id) => testSleepSettings;

  @override
  Future<BrokerSleepSettings> setPreventSleep(
    String connectionId,
    bool enabled,
  ) async {
    preventSleepUpdate = enabled;
    final updated = BrokerSleepSettings(
      preventSleep: enabled,
      active: enabled,
      supported: true,
    );
    testSleepSettings = updated;
    return updated;
  }

  @override
  Future<BrokerSleepSettings> setSilentMode(
    String connectionId,
    bool enabled,
  ) async {
    silentModeUpdate = enabled;
    final current = testSleepSettings;
    final updated = BrokerSleepSettings(
      preventSleep: current?.preventSleep ?? true,
      active: current?.active ?? true,
      supported: current?.supported ?? true,
      silentMode: enabled,
    );
    testSleepSettings = updated;
    return updated;
  }

  @override
  Future<BrokerSleepSettings> setPhoneNotifications(
    String connectionId,
    bool enabled,
  ) async {
    phoneNotificationsUpdate = enabled;
    final current = testSleepSettings!;
    return testSleepSettings = BrokerSleepSettings(
      preventSleep: current.preventSleep,
      active: current.active,
      supported: current.supported,
      silentMode: current.silentMode,
      phoneNotifications: enabled,
    );
  }

  @override
  Future<void> restartBackend(String connectionId) async {
    restartCalled = true;
  }

  @override
  Future<void> refresh(String id) async {}

  @override
  Future<void> closeConversation(String id) async {
    closeCalled = true;
  }

  @override
  Future<void> renameConversation(String id, String name) async {
    renamedConversation = name.trim();
    runtime(id)?.customName = name.trim();
    notifyListeners();
  }

  @override
  Future<void> markConversationViewed(String id) async {
    viewedConversation = id;
  }
}

const testConnection = ProjectConfig(
  id: 'bridge',
  name: 'Bridge du Mac',
  baseUrl: 'http://10.14.0.1:8787',
  token: 'not-a-real-token-not-a-real-token',
);

Future<void> pumpMobileBridge(
  WidgetTester tester,
  BridgeController controller,
) async {
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(CodexBridgeApp(controller: controller));
}

void main() {
  test('uses a stable notification id for each completed conversation', () {
    final first = completionNotificationId('bridge', 'session-1');
    expect(first, completionNotificationId('bridge', 'session-1'));
    expect(first, isNot(completionNotificationId('bridge', 'session-2')));
    expect(first, inInclusiveRange(0, 0x7fffffff));
  });

  test('reads a shared conversation name from the broker snapshot', () {
    final session = SessionSummary.fromJson(const {
      'sessionId': 'session-renamed',
      'projectName': 'Projet',
      'displayName': 'Incident client',
    });

    expect(session.displayName, 'Incident client');
    expect(session.notificationName, 'Incident client');
    expect(
      stableNotificationId('plan', 'session-renamed'),
      stableNotificationId('plan', 'session-renamed'),
    );
  });

  test('falls back to the project name for an unlabeled notification', () {
    final session = SessionSummary.fromJson(const {
      'sessionId': 'session-default',
      'projectName': 'Cake PBX',
      'displayName': '   ',
    });

    expect(session.notificationName, 'Cake PBX');
    expect(
      stableNotificationId('plan', 'session-default'),
      isNot(stableNotificationId('completion', 'session-default')),
    );
  });

  test('reads console capabilities from the broker snapshot', () {
    final session = SessionSummary.fromJson(const {
      'sessionId': 'console-session',
      'projectName': 'Projet console',
      'source': 'console',
      'canPrompt': false,
      'canInterrupt': false,
      'canApprove': false,
      'connected': true,
    });

    expect(session.source, 'console');
    expect(session.canPrompt, isFalse);
    expect(session.canInterrupt, isFalse);
    expect(session.canApprove, isFalse);
  });

  test('reads Firebase push status from the broker snapshot', () {
    final snapshot = BrokerSnapshot.fromJson(const {
      'lastSequence': 1,
      'sessions': <Object?>[],
      'events': <Object?>[],
      'push': {'enabled': true, 'devices': 2},
    });

    expect(snapshot.push?.enabled, isTrue);
    expect(snapshot.push?.devices, 2);
    expect(snapshot.push?.error, isEmpty);
  });

  test('shows a client Firebase registration error before broker status', () {
    const push = BrokerPushStatus(enabled: true, devices: 0);

    expect(
      firebasePushStatusSubtitle(
        configured: true,
        clientAvailable: true,
        clientError: 'firebase_messaging · SERVICE_NOT_AVAILABLE',
        push: push,
      ),
      'Erreur sur l’appareil : firebase_messaging · SERVICE_NOT_AVAILABLE',
    );
  });

  test('replay fills gaps by original time without duplicating live items or changing the active turn', () {
    final controller = BridgeController(MemoryProjectStore());
    addTearDown(controller.dispose);
    final session = SessionSummary.fromJson({
      'sessionId': 's',
      'projectId': 'p',
      'projectName': 'p',
      'connected': true,
      'turnInProgress': true,
      'turnId': 't',
      'favorite': true,
    });
    BridgeEvent message(int seq, int minute, {bool saved = false}) =>
        BridgeEvent.fromJson({
          'sessionId': 's',
          'turnId': 't',
          'itemId': 'm$minute',
          'sequence': seq,
          'at': DateTime.utc(2026, 1, 1, 14, minute).toIso8601String(),
          'method': 'item/completed',
          'kind': 'item',
          'replayed': saved,
          'data': {
            'item': {
              'type': 'agentMessage',
              'id': 'm$minute',
              'text': 'Reply $minute',
            },
          },
        });
    void load(String instance, List<BridgeEvent> events) =>
        controller.applySnapshotForTesting(
          testConnection,
          BrokerSnapshot(
            instanceId: instance,
            lastSequence: events.last.sequence,
            sessions: [session],
            events: events,
          ),
        );
    load('a', [message(1, 1), message(2, 3)]);
    load('b', [
      message(3, 1, saved: true),
      message(4, 2, saved: true),
      message(5, 3, saved: true),
      message(6, 4),
    ]);
    final runtime = controller.conversations.single;
    expect(runtime.events.map((e) => e.itemId), ['m1', 'm2', 'm3', 'm4']);
    expect(runtime.events[1].replayed, isTrue);
    expect(runtime.favorite, isTrue);
    expect(runtime.turnInProgress, isTrue);
    expect(runtime.turnId, 't');
  });

  test('command bursts do not evict restored user messages and replies', () {
    final controller = BridgeController(MemoryProjectStore());
    addTearDown(controller.dispose);
    final events = <BridgeEvent>[
      for (var i = 0; i < 900; i++)
        BridgeEvent(
          sequence: i + 1,
          sessionId: 's',
          itemId: 'item$i',
          at: DateTime.utc(2026, 1, 1).add(Duration(seconds: i)),
          kind: 'item',
          method: 'item/completed',
          text: '',
          replayed: i < 2,
          data: {
            'item': {
              'id': 'item$i',
              'type': i == 0
                  ? 'userMessage'
                  : i == 1
                  ? 'agentMessage'
                  : 'commandExecution',
            },
          },
        ),
    ];
    controller.applySnapshotForTesting(
      testConnection,
      BrokerSnapshot(
        instanceId: 'after-reconnect',
        lastSequence: events.length,
        sessions: [
          SessionSummary.fromJson({'sessionId': 's'}),
        ],
        events: events,
      ),
    );
    final kept = controller.conversations.single.events;
    expect(kept.length, 400);
    expect(kept.take(2).map((e) => e.itemId), ['item0', 'item1']);
    expect(kept.last.itemId, 'item899');
  });

  test('keeps snapshot status authoritative and ignores stale snapshots', () {
    final controller = BridgeController(MemoryProjectStore());
    addTearDown(controller.dispose);
    final session = SessionSummary(
      sessionId: 'session-1',
      projectId: 'project',
      projectName: 'Projet',
      projectDirectory: '/workspace/project',
      connected: true,
      turnInProgress: false,
      pendingApprovals: 0,
      lastActivity: DateTime.utc(2026, 8, 26, 10),
      approvals: const [],
      threadId: 'thread-1',
      turnId: 'turn-1',
    );
    controller.applySnapshotForTesting(
      testConnection,
      BrokerSnapshot(
        instanceId: 'instance-a',
        lastSequence: 20,
        sessions: [session],
        events: [
          BridgeEvent(
            sequence: 19,
            at: DateTime.utc(2026, 8, 26, 9, 59),
            kind: 'turn_started',
            method: 'turn/started',
            text: 'started',
            sessionId: 'session-1',
          ),
        ],
      ),
    );
    final runtimeId = '${testConnection.id}::session-1';
    expect(controller.runtime(runtimeId)?.turnInProgress, isFalse);

    controller.applySnapshotForTesting(
      testConnection,
      BrokerSnapshot(
        instanceId: 'instance-a',
        lastSequence: 18,
        sessions: [
          SessionSummary(
            sessionId: session.sessionId,
            projectId: session.projectId,
            projectName: session.projectName,
            projectDirectory: session.projectDirectory,
            connected: false,
            turnInProgress: true,
            pendingApprovals: 0,
            lastActivity: session.lastActivity,
            approvals: const [],
          ),
        ],
        events: const [],
      ),
    );
    expect(controller.runtime(runtimeId)?.connected, isTrue);
    expect(controller.runtime(runtimeId)?.turnInProgress, isFalse);
  });

  test('keeps a temporarily missing conversation through two snapshots', () {
    final controller = BridgeController(MemoryProjectStore());
    addTearDown(controller.dispose);
    final session = SessionSummary(
      sessionId: 'session-1',
      projectId: 'project',
      projectName: 'Projet',
      projectDirectory: '/workspace/project',
      connected: true,
      turnInProgress: true,
      pendingApprovals: 0,
      lastActivity: DateTime.utc(2026, 8, 26, 10),
      approvals: const [],
    );
    controller.applySnapshotForTesting(
      testConnection,
      BrokerSnapshot(
        instanceId: 'instance-a',
        lastSequence: 1,
        sessions: [session],
        events: const [],
      ),
    );
    for (var sequence = 2; sequence <= 3; sequence++) {
      controller.applySnapshotForTesting(
        testConnection,
        BrokerSnapshot(
          instanceId: 'instance-a',
          lastSequence: sequence,
          sessions: const [],
          events: const [],
        ),
      );
    }
    final runtimeId = '${testConnection.id}::session-1';
    expect(controller.runtime(runtimeId), isNotNull);
    expect(controller.runtime(runtimeId)?.connected, isFalse);

    controller.applySnapshotForTesting(
      testConnection,
      const BrokerSnapshot(
        instanceId: 'instance-a',
        lastSequence: 4,
        sessions: [],
        events: [],
      ),
    );
    expect(controller.runtime(runtimeId), isNull);
  });

  testWidgets('offers an image attachment and previews the selected image', (
    tester,
  ) async {
    final prompt = TextEditingController();
    addTearDown(prompt.dispose);
    final image = PromptImage(
      bytes: base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwC'
        'AAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      ),
      name: 'capture.png',
      mimeType: 'image/png',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PromptComposer(
            controller: prompt,
            sending: false,
            enabled: true,
            turnInProgress: false,
            images: [image],
            onPickImage: () {},
            onRemoveImage: (_) {},
            onSend: () {},
          ),
        ),
      ),
    );

    expect(find.byTooltip('Joindre une image'), findsOneWidget);
    expect(find.text('capture.png'), findsOneWidget);
    expect(find.byTooltip('Retirer l’image'), findsOneWidget);
  });

  testWidgets('console conversations can steer and interrupt Codex', (
    tester,
  ) async {
    final runtime =
        ProjectRuntime(
            runtimeId: 'bridge::console-session',
            connectionId: 'bridge',
            config: testConnection,
            projectName: 'Console',
            sessionId: 'console-session',
            source: 'console',
          )
          ..connected = true
          ..turnInProgress = true
          ..loading = false;
    final controller = DashboardTestController(
      testConnections: const [testConnection],
      testConversations: [runtime],
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ProjectPage(controller: controller, projectId: runtime.runtimeId),
      ),
    );
    expect(find.text('Console connectée'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
    expect(find.byTooltip('Joindre une image'), findsOneWidget);
    expect(find.byTooltip('Guider Codex'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Vérifie aussi les tests');
    await tester.tap(find.byTooltip('Guider Codex'));
    await tester.pumpAndSettle();
    expect(controller.sentPrompt, 'Vérifie aussi les tests');
    await tester.tap(find.byTooltip('Interrompre'));
    await tester.pumpAndSettle();
    expect(controller.interruptCalled, isTrue);
  });

  test('parses and summarizes file details attached to an approval', () {
    final approval = Approval.fromJson({
      'id': 'approval-1',
      'method': 'item/fileChange/requestApproval',
      'createdAt': '2026-08-26T10:00:00Z',
      'grantRoot': '/workspace/project',
      'fileChanges': [
        {
          'path': 'frontend/lib/app.dart',
          'kind': 'update',
          'diff': '@@ -1 +1 @@\n-old\n+new',
        },
      ],
    });

    expect(approval.isFileChange, isTrue);
    expect(approval.grantRoot, '/workspace/project');
    expect(approval.fileChanges.single.actionLabel, 'Modification');
    expect(approval.summary, 'Modification · frontend/lib/app.dart');
  });

  testWidgets('shows paths and diffs in a file change approval', (
    tester,
  ) async {
    final controller = BridgeController(MemoryProjectStore());
    addTearDown(controller.dispose);
    final approval = Approval(
      id: 'approval-1',
      method: 'item/fileChange/requestApproval',
      createdAt: DateTime.utc(2026, 8, 26, 10),
      grantRoot: '/workspace/project',
      fileChanges: const [
        ApprovalFileChange(
          path: 'frontend/lib/app.dart',
          kind: 'update',
          diff: '@@ -1 +1 @@\n-old\n+new',
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ApprovalPanel(
            approval: approval,
            controller: controller,
            projectId: 'project',
            onResolve: ({
              String? decision,
              Map<String, List<String>>? answers,
              Map<String, Object?>? permissions,
              String scope = 'turn',
            }) async {},
          ),
        ),
      ),
    );

    expect(find.text('Modification de fichiers'), findsOneWidget);
    expect(find.text('Accès en écriture demandé'), findsOneWidget);
    expect(find.text('/workspace/project'), findsOneWidget);
    expect(find.text('frontend/lib/app.dart'), findsOneWidget);
    expect(find.text('Modification'), findsOneWidget);
    expect(find.text('new'), findsOneWidget);
    expect(find.text('+1'), findsOneWidget);
  });

  test(
    'persists the integrated WireGuard settings securely with the bridge',
    () {
      const config = ProjectConfig(
        id: 'bridge',
        name: 'Mac',
        baseUrl: 'http://10.14.0.1:8787',
        token: 'not-a-real-token-not-a-real-token',
        wireGuardEnabled: true,
        wireGuardAddress: '10.14.0.3/32',
        wireGuardEndpoint: 'mac.example.test:51820',
        wireGuardPrivateKey: 'private-key',
        wireGuardPublicKey: 'phone-public-key',
        wireGuardPeerPublicKey: 'mac-public-key',
      );

      final restored = ProjectConfig.fromJson(config.toJson());

      expect(restored.wireGuardEnabled, isTrue);
      expect(restored.wireGuardAddress, '10.14.0.3/32');
      expect(restored.wireGuardEndpoint, 'mac.example.test:51820');
      expect(restored.wireGuardPrivateKey, 'private-key');
      expect(restored.wireGuardPublicKey, 'phone-public-key');
      expect(restored.wireGuardPeerPublicKey, 'mac-public-key');
      expect(restored.schemaVersion, 3);
    },
  );

  testWidgets('shows the bridge onboarding when no connection is configured', (
    tester,
  ) async {
    final controller = BridgeController(MemoryProjectStore());
    await pumpMobileBridge(tester, controller);
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('Codex Bridge by Connectiva'), findsOneWidget);
    expect(find.text('Connecter cette machine'), findsOneWidget);
    expect(find.text('Configurer le Bridge'), findsOneWidget);
  });

  testWidgets('shows an online bridge waiting for automatic detection', (
    tester,
  ) async {
    final controller = DashboardTestController(
      testConnections: const [testConnection],
    );
    await pumpMobileBridge(tester, controller);

    expect(find.text('Disponible'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('bridge-conversations-count')))
          .data,
      '0',
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('new-conversation-button')))
          .onPressed,
      isNull,
    );
    expect(find.text('Conversations actives'), findsOneWidget);
    expect(find.byKey(const Key('conversation-search')), findsOneWidget);
    expect(find.text('En attente d’une conversation'), findsOneWidget);
    expect(find.text('Ajouter un projet'), findsNothing);
  });

  testWidgets('offers a WireGuard tunnel restricted to Codex Bridge', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final controller = DashboardTestController(
        testConnections: const [testConnection],
      );
      await pumpMobileBridge(tester, controller);

      await tester.tap(find.byTooltip('Préférences'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('preferences-tab-connection')));
      await tester.pumpAndSettle();

      expect(find.text('Tunnel WireGuard intégré'), findsOneWidget);
      expect(
        find.text('Réservé à Codex Bridge et à 10.14.0.1 uniquement'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Tunnel WireGuard intégré'));
      await tester.tap(find.text('Tunnel WireGuard intégré'));
      await tester.pumpAndSettle();
      expect(find.text('Adresse WireGuard de cet appareil'), findsOneWidget);
      expect(find.text('Endpoint WireGuard de la machine'), findsOneWidget);
      expect(find.text('Clé publique WireGuard de la machine'), findsOneWidget);
      expect(find.text('10.14.0.2/32'), findsWidgets);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('groups bridge preferences into clear sections', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final controller = DashboardTestController(
        testConnections: const [testConnection],
        testSleepSettings: const BrokerSleepSettings(
          preventSleep: true,
          active: true,
          supported: true,
        ),
      );
      addTearDown(controller.dispose);
      await pumpMobileBridge(tester, controller);

      await tester.tap(find.byTooltip('Préférences'));
      await tester.pumpAndSettle();

      expect(find.text('Préférences'), findsOneWidget);
      await tester.tap(find.byKey(const Key('preferences-tab-connection')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('preferences-connection-section')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('preferences-wireguard-section')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const Key('preferences-behavior-section'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const Key('preferences-maintenance-section'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const Key('preferences-danger-section'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('keeps the delete connection action above Android navigation', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(400, 800),
            viewPadding: EdgeInsets.only(bottom: 80),
          ),
          child: Scaffold(
            body: ProjectEditor(initial: testConnection, onDelete: () async {}),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('preferences-tab-maintenance')));
    await tester.pumpAndSettle();

    final deleteButton = find.widgetWithText(TextButton, 'Supprimer');
    await tester.ensureVisible(deleteButton);
    await tester.pumpAndSettle();

    expect(tester.getRect(deleteButton).bottom, lessThanOrEqualTo(700));
  });

  testWidgets('toggles host sleep inhibition from bridge settings', (
    tester,
  ) async {
    final controller = DashboardTestController(
      testConnections: const [testConnection],
      testSleepSettings: const BrokerSleepSettings(
        preventSleep: true,
        active: true,
        supported: true,
      ),
    );
    await pumpMobileBridge(tester, controller);

    await tester.tap(find.byTooltip('Préférences'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preferences-tab-activity')));
    await tester.pumpAndSettle();
    final sleepToggle = find.text('Empêcher la veille de la machine');
    await tester.ensureVisible(sleepToggle);
    await tester.pumpAndSettle();

    expect(
      find.text('Active tant que le backend Codex Bridge fonctionne.'),
      findsOneWidget,
    );
    await tester.tap(sleepToggle);
    await tester.pumpAndSettle();

    expect(controller.preventSleepUpdate, isFalse);
    expect(
      find.text('La machine peut suivre ses réglages de veille habituels.'),
      findsOneWidget,
    );
  });

  testWidgets('toggles silent mode for sounds emitted by the Mac', (
    tester,
  ) async {
    final controller = DashboardTestController(
      testConnections: const [testConnection],
      testSleepSettings: const BrokerSleepSettings(
        preventSleep: true,
        active: true,
        supported: true,
      ),
    );
    await pumpMobileBridge(tester, controller);

    await tester.tap(find.byTooltip('Préférences'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preferences-tab-activity')));
    await tester.pumpAndSettle();
    final silentToggle = find.text('Mode silencieux');
    await tester.ensureVisible(silentToggle);
    await tester.pumpAndSettle();

    await tester.tap(silentToggle);
    await tester.pumpAndSettle();

    expect(controller.silentModeUpdate, isTrue);
    expect(controller.testSleepSettings?.silentMode, isTrue);
  });

  testWidgets('toggles phone notifications independently of host settings', (
    tester,
  ) async {
    final controller = DashboardTestController(
      testConnections: const [testConnection],
      testSleepSettings: const BrokerSleepSettings(
        preventSleep: true,
        active: true,
        supported: true,
        silentMode: true,
      ),
    );
    await pumpMobileBridge(tester, controller);
    await tester.tap(find.byTooltip('Préférences'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preferences-tab-activity')));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('phone-notifications-toggle'));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.tap(find.text('Notifications du Bridge'));
    await tester.pumpAndSettle();
    expect(controller.phoneNotificationsUpdate, isFalse);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(controller.testSleepSettings?.silentMode, isTrue);
    expect(controller.testSleepSettings?.preventSleep, isTrue);
    await tester.tap(find.text('Notifications du Bridge'));
    await tester.pumpAndSettle();
    expect(controller.phoneNotificationsUpdate, isTrue);
    expect(BrokerSleepSettings.fromJson({}).phoneNotifications, isTrue);
    expect(
      BrokerSleepSettings.fromJson({'phoneNotifications': false})
          .phoneNotifications,
      isFalse,
    );
  });

  testWidgets('confirms and restarts the backend from bridge settings', (
    tester,
  ) async {
    final controller = DashboardTestController(
      testConnections: const [testConnection],
      testSleepSettings: const BrokerSleepSettings(
        preventSleep: true,
        active: true,
        supported: true,
      ),
    );
    addTearDown(controller.dispose);
    await pumpMobileBridge(tester, controller);

    await tester.tap(find.byTooltip('Préférences'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preferences-tab-maintenance')));
    await tester.pumpAndSettle();
    final restartButton = find.byKey(const Key('restart-backend-button'));
    await tester.ensureVisible(restartButton);
    await tester.tap(restartButton);
    await tester.pumpAndSettle();

    expect(find.text('Relancer le backend ?'), findsOneWidget);
    expect(controller.restartCalled, isFalse);
    await tester.tap(find.widgetWithText(FilledButton, 'Relancer'));
    await tester.pumpAndSettle();

    expect(controller.restartCalled, isTrue);
    expect(
      find.text('Backend relancé, conversations reconnectées.'),
      findsOneWidget,
    );
  });

  testWidgets('confirms and shuts down the frontend from bridge settings', (
    tester,
  ) async {
    var shutdownCalled = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectEditor(
            initial: testConnection,
            onShutdownFrontend: () async => shutdownCalled = true,
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('preferences-tab-maintenance')));
    await tester.pumpAndSettle();

    final shutdownButton = find.byKey(const Key('shutdown-frontend-button'));
    await tester.ensureVisible(shutdownButton);
    await tester.tap(shutdownButton);
    await tester.pumpAndSettle();

    expect(find.text('Éteindre Codex Bridge ?'), findsOneWidget);
    expect(shutdownCalled, isFalse);
    await tester.tap(find.widgetWithText(FilledButton, 'Éteindre'));
    await tester.pumpAndSettle();

    expect(shutdownCalled, isTrue);
  });

  testWidgets('shows an automatically detected IntelliJ conversation', (
    tester,
  ) async {
    final runtime =
        ProjectRuntime(
            runtimeId: 'bridge::session',
            connectionId: 'bridge',
            config: testConnection,
            projectName: 'Codex Bridge',
            projectDirectory: '/workspace/codex_bridge',
            sessionId: 'session',
            customName: 'Bridge principal',
          )
          ..connected = true
          ..loading = false;
    final controller = DashboardTestController(
      testConnections: const [testConnection],
      testConversations: [runtime],
    );
    await pumpMobileBridge(tester, controller);

    expect(find.text('Bridge principal'), findsOneWidget);
    expect(find.text('codex_bridge'), findsOneWidget);
    expect(find.text('Prête'), findsOneWidget);
    expect(find.text('Ajouter un projet'), findsNothing);
  });

  testWidgets('keeps the dashboard open when a conversation is active', (
    tester,
  ) async {
    final runtime =
        ProjectRuntime(
            runtimeId: 'bridge::active-session',
            connectionId: 'bridge',
            config: testConnection,
            projectName: 'Codex Bridge',
            projectDirectory: '/workspace/codex_bridge',
            sessionId: 'active-session',
          )
          ..connected = true
          ..loading = false
          ..turnInProgress = true;
    final controller = DashboardTestController(
      testConnections: const [testConnection],
      testConversations: [runtime],
    );

    await pumpMobileBridge(tester, controller);
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('Codex Bridge by Connectiva'), findsOneWidget);
    expect(find.text('codex_bridge'), findsOneWidget);
    expect(find.text('En cours'), findsOneWidget);
    expect(find.text('Connecté au bridge'), findsNothing);
  });

  testWidgets('shows the current plan in a collapsible bottom panel', (
    tester,
  ) async {
    final runtime =
        ProjectRuntime(
            runtimeId: 'bridge::planned-session',
            connectionId: 'bridge',
            config: testConnection,
            projectName: 'Codex Bridge',
            projectDirectory: '/workspace/codex_bridge',
            sessionId: 'planned-session',
          )
          ..connected = true
          ..loading = false
          ..turnInProgress = true
          ..events.addAll([
            BridgeEvent(
              sequence: 1,
              at: DateTime.utc(2026, 8, 26, 10),
              kind: 'turn_started',
              method: 'turn/started',
              text: 'Codex a commencé à travailler',
            ),
            BridgeEvent(
              sequence: 2,
              at: DateTime.utc(2026, 8, 26, 10, 0, 1),
              kind: 'event',
              method: 'turn/plan/updated',
              text: '',
              data: {
                'explanation': 'Mise en place de l’affichage mobile.',
                'plan': [
                  {'step': 'Analyser les événements', 'status': 'completed'},
                  {'step': 'Créer le volet', 'status': 'inProgress'},
                  {'step': 'Tester l’application', 'status': 'pending'},
                ],
              },
            ),
          ]);
    final controller = DashboardTestController(
      testConnections: const [testConnection],
      testConversations: [runtime],
    );
    addTearDown(controller.dispose);

    await pumpMobileBridge(tester, controller);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('conversation-plan-panel')), findsNothing);
    await tester.tap(find.text('codex_bridge'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('conversation-plan-panel')), findsOneWidget);
    expect(find.text('Plan en cours · 1/3'), findsOneWidget);
    expect(find.text('Mise en place de l’affichage mobile.'), findsOneWidget);
    expect(find.text('Analyser les événements'), findsOneWidget);
    expect(find.text('Créer le volet'), findsOneWidget);
    expect(find.text('En cours'), findsOneWidget);

    await tester.tap(find.byKey(const Key('conversation-plan-toggle')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('conversation-plan-steps')), findsNothing);
    expect(find.text('Mise en place de l’affichage mobile.'), findsNothing);
    expect(find.text('Créer le volet'), findsOneWidget);
  });

  testWidgets('keeps the conversation usable when the keyboard is open', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 600);
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    addTearDown(tester.view.reset);

    final runtime =
        ProjectRuntime(
            runtimeId: 'bridge::keyboard-session',
            connectionId: 'bridge',
            config: testConnection,
            projectName: 'Codex Bridge',
            projectDirectory: '/workspace/codex_bridge',
            sessionId: 'keyboard-session',
          )
          ..connected = true
          ..loading = false
          ..turnInProgress = true
          ..approvals = [
            Approval(
              id: 'approval-keyboard',
              method: 'item/commandExecution/requestApproval',
              createdAt: DateTime.utc(2026, 8, 26, 10),
              reason: 'Autorisation en attente',
              command: 'flutter test',
            ),
          ]
          ..events.add(
            BridgeEvent(
              sequence: 1,
              at: DateTime.utc(2026, 8, 26, 10),
              kind: 'event',
              method: 'turn/plan/updated',
              text: '',
              data: {
                'explanation': 'Plan assez long pour occuper le volet.',
                'plan': [
                  {'step': 'Analyser', 'status': 'completed'},
                  {'step': 'Corriger', 'status': 'inProgress'},
                  {'step': 'Tester', 'status': 'pending'},
                ],
              },
            ),
          );
    final controller = DashboardTestController(
      testConnections: const [testConnection],
      testConversations: [runtime],
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: ProjectPage(controller: controller, projectId: runtime.runtimeId),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(PromptComposer), findsOneWidget);
    expect(find.byKey(const Key('conversation-plan-panel')), findsOneWidget);
    expect(find.byKey(const Key('conversation-plan-steps')), findsNothing);
    expect(find.byType(ApprovalNotice), findsNothing);
  });

  testWidgets('opens a pending request directly from its conversation card', (
    tester,
  ) async {
    final runtime =
        ProjectRuntime(
            runtimeId: 'bridge::approval-session',
            connectionId: 'bridge',
            config: testConnection,
            projectName: 'CakePBX',
            projectDirectory: '/workspace/cake_pbx',
            sessionId: 'approval-session',
          )
          ..connected = true
          ..loading = false
          ..approvals = [
            Approval(
              id: 'approval-direct',
              method: 'item/commandExecution/requestApproval',
              createdAt: DateTime.utc(2026, 8, 26, 10),
              reason: 'Exécuter les tests CakePBX',
              command: 'flutter test',
            ),
          ];
    final controller = DashboardTestController(
      testConnections: const [testConnection],
      testConversations: [runtime],
    );
    addTearDown(controller.dispose);

    await pumpMobileBridge(tester, controller);
    await tester.tap(find.text('CakePBX'));
    await tester.pumpAndSettle();

    expect(find.text('Autorisation demandée'), findsOneWidget);
    expect(find.text('Exécuter les tests CakePBX'), findsWidgets);
    expect(find.text('flutter test'), findsOneWidget);
  });

  testWidgets('confirms and closes a conversation from its app bar', (
    tester,
  ) async {
    final runtime =
        ProjectRuntime(
            runtimeId: 'bridge::session-to-close',
            connectionId: 'bridge',
            config: testConnection,
            projectName: 'CakePBX',
            projectDirectory: '/workspace/cake_pbx',
            sessionId: 'session-to-close',
          )
          ..connected = true
          ..loading = false;
    final controller = DashboardTestController(
      testConnections: const [testConnection],
      testConversations: [runtime],
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ProjectPage(
                      controller: controller,
                      projectId: runtime.runtimeId,
                    ),
                  ),
                ),
                child: const Text('Ouvrir'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actions de la conversation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();

    expect(find.text('Fermer cette conversation ?'), findsOneWidget);
    expect(
      find.textContaining('restera disponible sur la machine'),
      findsOneWidget,
    );
    await tester.tap(find.text('FERMER'));
    await tester.pumpAndSettle();

    expect(controller.closeCalled, isTrue);
    expect(find.text('Ouvrir'), findsOneWidget);
  });

  testWidgets('renames a conversation from its app bar', (tester) async {
    final runtime =
        ProjectRuntime(
            runtimeId: 'bridge::session-to-rename',
            connectionId: 'bridge',
            config: testConnection,
            projectName: 'Projet',
            projectDirectory: '/workspace/project',
            sessionId: 'session-to-rename',
          )
          ..connected = true
          ..loading = false;
    final controller = DashboardTestController(
      testConnections: const [testConnection],
      testConversations: [runtime],
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ProjectPage(controller: controller, projectId: runtime.runtimeId),
      ),
    );

    expect(controller.viewedConversation, runtime.runtimeId);

    await tester.tap(find.byTooltip('Actions de la conversation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Renommer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Diagnostic production');
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();

    expect(controller.renamedConversation, 'Diagnostic production');
    expect(find.text('Diagnostic production'), findsOneWidget);
  });

  test('combines a command lifecycle with its output and final details', () {
    final startedAt = DateTime.utc(2026, 8, 25, 10);
    final entries = buildTimeline([
      BridgeEvent(
        sequence: 1,
        at: startedAt,
        kind: 'item',
        method: 'item/started',
        text: 'commandExecution',
        itemId: 'command-1',
        data: {
          'item': {
            'id': 'command-1',
            'type': 'commandExecution',
            'command': 'flutter test',
            'cwd': '/workspace/frontend',
            'status': 'inProgress',
          },
        },
      ),
      BridgeEvent(
        sequence: 2,
        at: startedAt,
        kind: 'activity',
        method: 'item/commandExecution/outputDelta',
        text: 'All tests passed\n',
        itemId: 'command-1',
      ),
      BridgeEvent(
        sequence: 3,
        at: startedAt.add(const Duration(seconds: 2)),
        kind: 'item',
        method: 'item/completed',
        text: 'commandExecution',
        itemId: 'command-1',
        data: {
          'item': {
            'id': 'command-1',
            'type': 'commandExecution',
            'command': 'flutter test',
            'aggregatedOutput': 'All tests passed\n',
            'cwd': '/workspace/frontend',
            'status': 'completed',
            'exitCode': 0,
            'durationMs': 2150,
          },
        },
      ),
    ]);

    expect(entries, hasLength(1));
    expect(entries.single.title, 'Commande terminée');
    expect(entries.single.text, 'flutter test');
    expect(entries.single.detail, 'All tests passed\n');
    expect(entries.single.metadata, contains('Terminée'));
    expect(entries.single.metadata, contains('code 0'));
    expect(entries.single.metadata, contains('2.1 s'));
    expect(entries.single.metadata, contains('/workspace/frontend'));
  });

  testWidgets('copies a Codex response from its timeline card', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimelineCard(
            entry: TimelineEntry(
              kind: 'message_delta',
              text: 'Réponse complète à copier.',
              at: DateTime.utc(2026, 8, 28, 16),
              method: 'item/agentMessage/delta',
              title: 'Codex',
              itemId: 'agent-message-copy',
            ),
          ),
        ),
      ),
    );
    final titleY = tester.getCenter(find.text('Codex')).dy;
    expect(
      tester.getCenter(find.byIcon(Icons.auto_awesome_rounded)).dy,
      closeTo(titleY, .1),
    );
    expect(
      tester.getCenter(find.byIcon(Icons.copy_rounded)).dy,
      closeTo(titleY, .1),
    );
    final clipboardWrites = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          final arguments = call.arguments as Map<Object?, Object?>;
          clipboardWrites.add(arguments['text']! as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.tap(find.byTooltip('Copier la réponse de Codex'));
    await tester.pump();

    expect(clipboardWrites, ['Réponse complète à copier.']);
    expect(find.text('Réponse de Codex copiée.'), findsOneWidget);
  });

  test('keeps only the latest plan from the current turn', () {
    final at = DateTime.utc(2026, 8, 26, 10);
    final plan = latestConversationPlan([
      BridgeEvent(
        sequence: 1,
        at: at,
        kind: 'turn_started',
        method: 'turn/started',
        text: '',
      ),
      BridgeEvent(
        sequence: 2,
        at: at,
        kind: 'event',
        method: 'turn/plan/updated',
        text: '',
        data: {
          'plan': [
            {'step': 'Ancienne formulation', 'status': 'inProgress'},
          ],
        },
      ),
      BridgeEvent(
        sequence: 3,
        at: at,
        kind: 'event',
        method: 'turn/plan/updated',
        text: '',
        data: {
          'explanation': 'Le plan a été précisé.',
          'plan': [
            {'step': 'Étape terminée', 'status': 'completed'},
            {'step': 'Étape active', 'status': 'in_progress'},
            {'step': 'Étape suivante', 'status': 'pending'},
          ],
        },
      ),
    ]);

    expect(plan, isNotNull);
    expect(plan!.steps, hasLength(3));
    expect(plan.completedCount, 1);
    expect(plan.currentStep?.step, 'Étape active');
    expect(plan.currentStep?.status, ConversationPlanStepStatus.inProgress);
    expect(plan.explanation, 'Le plan a été précisé.');

    final nextTurn = latestConversationPlan([
      BridgeEvent(
        sequence: 1,
        at: at,
        kind: 'event',
        method: 'turn/plan/updated',
        text: '',
        data: {
          'plan': [
            {'step': 'Plan précédent', 'status': 'completed'},
          ],
        },
      ),
      BridgeEvent(
        sequence: 2,
        at: at,
        kind: 'turn_started',
        method: 'turn/started',
        text: '',
      ),
    ]);
    expect(nextTurn, isNull);
  });

  test(
    'empty reasoning stays out of history without losing a streamed summary',
    () {
      BridgeEvent item(int index, String method, {String text = ''}) =>
          BridgeEvent(
            sequence: index,
            at: DateTime.utc(2026),
            kind: 'item',
            method: method,
            itemId: 'r',
            text: text,
            data: {
              'item': {
                'type': 'reasoning',
                'id': 'r',
                'summary': ['  '],
              },
            },
          );
      final start = item(1, 'item/started');
      final end = item(3, 'item/completed');
      expect(buildTimeline([start, end]), isEmpty);
      expect(
        buildTimeline([
          start,
          item(2, 'item/reasoning/summaryTextDelta', text: 'Checking layout'),
          end,
        ]).single.text,
        'Checking layout',
      );
    },
  );

  testWidgets(
    'viewed image shows path on hover and loads original only in the zoomable viewer',
    (tester) async {
      const encoded =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
      var requests = 0;
      final entry = buildTimeline([
        for (final (index, method) in [
          'item/started',
          'item/completed',
        ].indexed)
          BridgeEvent(
            sequence: index + 1,
            at: DateTime(2026, 1, 1, 14, 27, 50),
            kind: 'item',
            method: method,
            text: '',
            data: {
              'item': {
                'id': 'view',
                'type': 'imageView',
                'path': '/private/tmp/screen.png',
                if (index == 1) 'thumbnail': encoded,
                if (index == 1) 'imageRef': 'sample',
              },
            },
          ),
      ]).single;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TimelineCard(
              entry: entry,
              readImage: (ref) async {
                expect(ref, 'sample');
                requests++;
                if (requests > 1) throw StateError('File removed');
                return base64Decode(encoded);
              },
            ),
          ),
        ),
      );
      expect(
        find.text('/private/tmp/screen.png', findRichText: true),
        findsNothing,
      );
      expect(find.byTooltip('/private/tmp/screen.png'), findsOneWidget);
      expect(requests, 0);
      expect(find.text('Terminé'), findsNothing);
      expect(find.byType(Image), findsOneWidget);
      expect(
        tester.widget<Image>(find.byType(Image)).semanticLabel,
        'Image consultée',
      );
      final title = tester.getRect(find.text('Image consultée'));
      final time = tester.getRect(find.text('14:27:50'));
      expect(time.left - title.right, closeTo(8, .1));
      expect(time.center.dy, closeTo(title.center.dy, 1));
      expect(
        tester.getCenter(find.byIcon(Icons.image_outlined)).dy,
        closeTo(title.center.dy, 1),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byType(Image)));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(
        find.text('/private/tmp/screen.png', findRichText: true),
        findsOneWidget,
      );
      expect(requests, 0);
      await mouse.removePointer();
      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();
      expect(requests, 1);
      expect(find.byKey(const Key('image-viewer')), findsOneWidget);
      expect(
        find.text('/private/tmp/screen.png', findRichText: true),
        findsNothing,
      );
      final transform = tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!;
      await tester.tap(find.byTooltip('Zoom avant'));
      await tester.pump();
      expect(transform.value.getMaxScaleOnAxis(), 2);
      await tester.tap(find.byTooltip('Ajuster à la fenêtre'));
      await tester.pump();
      expect(transform.value.isIdentity(), isTrue);
      await tester.tap(find.byTooltip('Fermer'));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();
      expect(requests, 2);
      expect(
        find.text('Original indisponible · miniature uniquement'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('attached image replaces the temporary path in the user card', (
    tester,
  ) async {
    const encoded =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
    final entry = buildTimeline([
      BridgeEvent(
        sequence: 1,
        at: DateTime.utc(2026),
        kind: 'item',
        method: 'item/completed',
        text: '',
        data: {
          'item': {
            'id': 'msg',
            'type': 'userMessage',
            'content': [
              {'type': 'text', 'text': 'Review this'},
              {
                'type': 'localImage',
                'path': '/tmp/private.png',
                'thumbnail': encoded,
              },
              {'type': 'localImage', 'path': '/tmp/old.png'},
            ],
          },
        },
      ),
    ]).single;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TimelineCard(entry: entry)),
      ),
    );
    expect(find.text('Vous'), findsOneWidget);
    expect(find.text('Terminé'), findsNothing);
    expect(find.text('Review this'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byType(Image)).dy -
          tester.getBottomLeft(find.text('Review this')).dy,
      5,
    );
    expect(tester.widget<Image>(find.byType(Image)).height, isNull);
    expect(find.textContaining('/tmp/'), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    expect(find.byIcon(Icons.image_outlined), findsOneWidget);
    expect(find.byIcon(Icons.person_outline_rounded), findsOneWidget);
  });

  test('message headers stay short while errors remain visible', () {
    final entries = buildTimeline([
      for (final (index, status) in ['completed', 'failed'].indexed)
        BridgeEvent(
          sequence: index + 1,
          at: DateTime.utc(2026),
          kind: 'item',
          method: 'item/completed',
          text: '',
          data: {
            'item': {
              'type': 'agentMessage',
              'id': 'reply-$index',
              'text': 'Reply',
              'status': status,
            },
          },
        ),
    ]);
    expect(entries.first.title, 'Codex');
    expect(entries.first.metadata, isEmpty);
    expect(entries.last.metadata, 'Échec');
  });

  testWidgets(
    'a burst of commands keeps the last reply visible and flags failures',
    (tester) async {
      final runtime =
          ProjectRuntime(
              runtimeId: 'commands',
              connectionId: 'test',
              config: testConnection,
              projectName: 'Project',
              sessionId: 's',
            )
            ..connected = true
            ..loading = false;
      runtime.events.addAll([
        BridgeEvent(
          sequence: 1,
          at: DateTime.utc(2026),
          kind: 'message_delta',
          method: 'item/agentMessage/delta',
          text: 'Previous reply',
        ),
        for (var i = 0; i < 12; i++)
          BridgeEvent(
            sequence: i + 2,
            at: DateTime.utc(2026),
            kind: 'item',
            method: 'item/completed',
            text: '',
            data: {
              'item': {
                'type': 'commandExecution',
                'id': 'cmd$i',
                'command': 'command $i',
                'exitCode': i == 2 ? 1 : 0,
                'status': i == 2 ? 'failed' : 'completed',
              },
            },
          ),
      ]);
      final controller = DashboardTestController(
        testConnections: const [testConnection],
        testConversations: [runtime],
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ProjectPage(controller: controller, projectId: 'commands'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Previous reply', findRichText: true).hitTestable(),
        findsOneWidget,
      );
      expect(find.text('command 11'), findsOneWidget);
      expect(find.text('command 10'), findsNothing);
      final group = find.text('11 commandes précédentes · 1 échec');
      await tester.tap(group);
      await tester.pumpAndSettle();
      expect(find.text('command 10'), findsOneWidget);
      await tester.tap(group);
      await tester.pumpAndSettle();
      expect(find.text('command 10'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reading older messages holds position until follow is restored',
    (tester) async {
      final runtime =
          ProjectRuntime(
              runtimeId: 'scroll',
              connectionId: 'test',
              config: testConnection,
              projectName: 'Project',
              sessionId: 's',
            )
            ..connected = true
            ..loading = false
            ..turnInProgress = true;
      BridgeEvent row(int i) => BridgeEvent(
        sequence: i,
        at: DateTime.utc(2026),
        kind: 'item',
        method: 'item/completed',
        text: '',
        data: {
          'item': {'type': 'agentMessage', 'id': 'm$i', 'text': 'Response $i'},
        },
      );
      runtime.events.addAll(List.generate(30, row));
      final controller = DashboardTestController(
        testConnections: const [testConnection],
        testConversations: [runtime],
      );
      addTearDown(controller.dispose);
      Future<void> render() async {
        await tester.pumpWidget(
          MaterialApp(
            home: ProjectPage(controller: controller, projectId: 'scroll'),
          ),
        );
        await tester.pumpAndSettle();
      }

      await render();
      final list = find.byKey(const Key('conversation-timeline'));
      final jump = find.byKey(const Key('follow-latest'));
      expect(jump, findsNothing);
      await tester.drag(list, const Offset(0, 320));
      await tester.pumpAndSettle();
      expect(jump, findsOneWidget);
      final visible = find.byType(TimelineCard).hitTestable().first;
      final id = tester.widget<TimelineCard>(visible).entry.itemId;
      final y = tester.getTopLeft(visible).dy;
      runtime.events.addAll(List.generate(10, (i) => row(30 + i)));
      await render();
      expect(tester.widget<TimelineCard>(visible).entry.itemId, id);
      expect(tester.getTopLeft(visible).dy, closeTo(y, 0.01));
      await tester.tap(jump);
      await tester.pumpAndSettle();
      expect(jump, findsNothing);
      expect(tester.widget<TimelineCard>(visible).entry.itemId, 'm39');
      runtime.events.add(row(40));
      await render();
      expect(tester.widget<TimelineCard>(visible).entry.itemId, 'm40');

      // Sending while reading is equivalent to pressing the follow button.
      await tester.drag(list, const Offset(0, 320));
      await tester.pumpAndSettle();
      expect(jump, findsOneWidget);
      runtime.events.add(row(41));
      await render();
      await tester.enterText(find.byType(TextField), 'Continue');
      await tester.tap(find.byTooltip('Guider Codex'));
      await tester.pumpAndSettle();
      expect(controller.sentPrompt, 'Continue');
      expect(jump, findsNothing);
      expect(tester.widget<TimelineCard>(visible).entry.itemId, 'm41');
      runtime.events.add(row(42));
      await render();
      expect(tester.widget<TimelineCard>(visible).entry.itemId, 'm42');
    },
  );

  test('combines reasoning deltas and keeps the authoritative summary', () {
    final at = DateTime.utc(2026, 8, 25, 10);
    final entries = buildTimeline([
      BridgeEvent(
        sequence: 1,
        at: at,
        kind: 'item',
        method: 'item/started',
        text: 'reasoning',
        itemId: 'reasoning-1',
        data: {
          'item': {
            'id': 'reasoning-1',
            'type': 'reasoning',
            'summary': <String>[],
          },
        },
      ),
      BridgeEvent(
        sequence: 2,
        at: at,
        kind: 'activity',
        method: 'item/reasoning/summaryTextDelta',
        text: 'Je vérifie les événements.',
        itemId: 'reasoning-1',
      ),
      BridgeEvent(
        sequence: 3,
        at: at,
        kind: 'item',
        method: 'item/completed',
        text: 'reasoning',
        itemId: 'reasoning-1',
        data: {
          'item': {
            'id': 'reasoning-1',
            'type': 'reasoning',
            'summary': ['Résumé final du raisonnement.'],
          },
        },
      ),
    ]);

    expect(entries, hasLength(1));
    expect(entries.single.title, 'Raisonnement terminé');
    expect(entries.single.text, 'Résumé final du raisonnement.');
    expect(entries.single.metadata, 'Terminé');
  });

  test('shows useful details for files, tools, and web searches', () {
    final at = DateTime.utc(2026, 8, 25, 10);
    final entries = buildTimeline([
      BridgeEvent(
        sequence: 1,
        at: at,
        kind: 'item',
        method: 'item/completed',
        text: 'fileChange',
        itemId: 'files-1',
        data: {
          'item': {
            'id': 'files-1',
            'type': 'fileChange',
            'status': 'completed',
            'changes': [
              {
                'path': 'lib/app.dart',
                'kind': 'update',
                'diff': '+ détail ajouté',
              },
            ],
          },
        },
      ),
      BridgeEvent(
        sequence: 2,
        at: at,
        kind: 'item',
        method: 'item/completed',
        text: 'mcpToolCall',
        itemId: 'tool-1',
        data: {
          'item': {
            'id': 'tool-1',
            'type': 'mcpToolCall',
            'server': 'github',
            'tool': 'get_pull_request',
            'status': 'completed',
            'arguments': {'number': 42},
            'result': {'state': 'open'},
          },
        },
      ),
      BridgeEvent(
        sequence: 3,
        at: at,
        kind: 'item',
        method: 'item/completed',
        text: 'webSearch',
        itemId: 'search-1',
        data: {
          'item': {
            'id': 'search-1',
            'type': 'webSearch',
            'query': 'documentation Codex App Server',
            'action': {'type': 'search'},
          },
        },
      ),
    ]);

    expect(entries, hasLength(3));
    expect(entries[0].text, '1 fichier concerné');
    expect(entries[0].detail, contains('lib/app.dart'));
    expect(entries[0].detail, contains('détail ajouté'));
    expect(entries[1].text, 'github · get_pull_request');
    expect(entries[1].detail, contains('"number": 42'));
    expect(entries[1].detail, contains('"state": "open"'));
    expect(entries[2].title, 'Recherche web');
    expect(entries[2].text, 'documentation Codex App Server');
    expect(entries[2].detail, contains('search'));
  });

  test('parses multiple conversations from one broker', () {
    final snapshot = BrokerSnapshot.fromJson({
      'lastSequence': 8,
      'sessions': [
        {
          'sessionId': 'one',
          'projectId': 'overview',
          'projectName': 'Codex Bridge',
          'projectDirectory': '/workspace/overview',
          'connected': true,
          'turnInProgress': false,
          'pendingApprovals': 0,
          'lastActivity': '2026-08-25T20:00:00Z',
          'approvals': <Object?>[],
        },
        {
          'sessionId': 'two',
          'projectId': 'overview',
          'projectName': 'Codex Bridge',
          'projectDirectory': '/workspace/overview',
          'connected': true,
          'turnInProgress': true,
          'pendingApprovals': 0,
          'lastActivity': '2026-08-25T20:01:00Z',
          'approvals': <Object?>[],
        },
      ],
      'events': [
        {
          'sequence': 8,
          'sessionId': 'two',
          'at': '2026-08-25T20:01:00Z',
          'kind': 'turn_started',
        },
      ],
    });

    expect(snapshot.sessions, hasLength(2));
    expect(snapshot.sessions.map((item) => item.sessionId), ['one', 'two']);
    expect(snapshot.events.single.sessionId, 'two');
  });

  test('distinguishes legacy and current bridge configurations', () {
    final legacy = ProjectConfig.fromJson({
      'id': 'legacy',
      'name': 'Codex bridge',
      'baseUrl': 'http://10.14.0.1:8787',
      'token': 'not-a-real-token',
      'enabled': false,
    });
    const current = ProjectConfig(
      id: 'current',
      name: 'Codex bridge',
      baseUrl: 'http://10.14.0.1:8787',
      token: 'not-a-real-token',
      enabled: false,
    );

    expect(legacy.schemaVersion, 1);
    expect(current.schemaVersion, 3);
    expect(current.toJson()['schemaVersion'], 3);
  });
}
