import 'package:codex_bridge/app.dart';
import 'package:codex_bridge/bridge_controller.dart';
import 'package:codex_bridge/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_test.dart' show MemoryProjectStore, testConnection;

SessionSummary session(
  String id,
  int minute, {
  bool connected = true,
  bool busy = false,
  bool archived = false,
  bool favorite = false,
  List<Approval> approvals = const [],
  String directory = '/workspace/project',
  String projectName = 'Sample project',
  String? title,
  String model = '',
  String effort = '',
}) => SessionSummary(
  sessionId: id,
  projectId: 'project',
  projectName: projectName,
  projectDirectory: directory,
  displayName: title ?? 'Conversation $id',
  model: model,
  reasoningEffort: effort,
  connected: connected,
  turnInProgress: busy,
  pendingApprovals: approvals.length,
  favorite: favorite,
  lastActivity: DateTime.utc(2026, 12, 15, 10, minute),
  approvals: approvals,
  archived: archived,
);

class UpdatingController extends BridgeController {
  UpdatingController() : super(MemoryProjectStore()) {
    loaded = true;
  }
  String? refreshed;
  @override
  Future<void> refresh(String id) async {
    refreshed = id;
  }

  void update(
    List<SessionSummary> sessions,
    int sequence, {
    List<BridgeEvent> events = const [],
  }) {
    applySnapshotForTesting(
      testConnection,
      BrokerSnapshot(
        instanceId: 'stable-instance',
        lastSequence: sequence,
        sessions: sessions,
        events: events,
      ),
    );
    notifyListeners();
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('context follows the last call, even after compaction and replay', () {
    final controller = UpdatingController();
    addTearDown(controller.dispose);
    final sessions = [session('a', 1), session('b', 2)];
    BridgeEvent usage(int sequence, int used, {int? capacity = 1000}) =>
        BridgeEvent.fromJson({
          'sessionId': 'a',
          'sequence': sequence,
          'method': 'thread/tokenUsage/updated',
          'data': {
            'tokenUsage': {
              'last': {'totalTokens': used},
              'total': {'totalTokens': 50000},
              'modelContextWindow': capacity,
            },
          },
        });
    controller.update(sessions, 1, events: [usage(1, 900)]);
    final a = controller.runtime('${testConnection.id}::a')!;
    expect(a.contextUsage!.fraction, .9);
    expect(controller.runtime('${testConnection.id}::b')!.contextUsage, isNull);
    controller.update(sessions, 2, events: [usage(2, 125), usage(1, 900)]);
    expect(a.contextUsage!.fraction, .125);
    expect(a.events, isEmpty);
    expect(a.lastActivity, sessions.first.lastActivity);
    controller.update(sessions, 3, events: [usage(3, 1100)]);
    expect(a.contextUsage!.fraction, 1);
    controller.update(sessions, 4, events: [usage(4, 0, capacity: 0)]);
    expect(a.contextUsage, isNull);
    controller.update(sessions, 5, events: [usage(5, 50, capacity: null)]);
    expect(a.contextUsage, isNull);
    controller.update(sessions, 6, events: [usage(6, 0)]);
    expect(a.contextUsage!.fraction, 0);
    controller.applySnapshotForTesting(
      testConnection,
      BrokerSnapshot(
        instanceId: 'new',
        lastSequence: 1,
        sessions: sessions,
        events: [usage(1, 700)],
      ),
    );
    expect(a.contextUsage!.fraction, .7);
  });

  testWidgets('only the last timeline command expands automatically', (
    tester,
  ) async {
    final controller = UpdatingController();
    addTearDown(controller.dispose);
    final at = DateTime.utc(2026, 12, 16);
    final sessions = [session('one', 1, busy: true)];
    BridgeEvent command(int i) => BridgeEvent(
      sequence: i,
      sessionId: 'one',
      at: at,
      kind: 'item',
      method: 'item/completed',
      itemId: 'cmd-$i',
      text: '',
      data: {
        'item': {
          'id': 'cmd-$i',
          'type': 'commandExecution',
          'command': 'pwd $i',
          'aggregatedOutput': 'output $i',
          'status': 'completed',
        },
      },
    );
    controller.update(sessions, 1, events: [command(1)]);
    await tester.pumpWidget(
      CodexBridgeApp(
        controller: controller,
        initialLanguage: 'fr',
        initialDarkMode: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('output 1'), findsOneWidget);
    controller.update(sessions, 2, events: [command(2)]);
    await tester.pumpAndSettle();
    expect(find.text('output 1'), findsNothing);
    expect(find.text('output 2'), findsOneWidget);
    controller.update(
      sessions,
      3,
      events: [
        BridgeEvent(
          sequence: 3,
          sessionId: 'one',
          at: at,
          kind: 'message_delta',
          method: '',
          text: 'Réponse suivante',
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('output 2'), findsNothing);
    await tester.tap(find.text('pwd 2'));
    await tester.pumpAndSettle();
    expect(find.text('output 2'), findsOneWidget);
  });

  testWidgets(
    'card reflects current plan, pending requests and outcome without growing',
    (tester) async {
      final controller = UpdatingController();
      addTearDown(controller.dispose);
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final now = DateTime.utc(2026, 12, 16);
      final question = Approval(
        id: 'q',
        method: 'item/tool/requestUserInput',
        createdAt: now,
        questions: const [
          {'question': 'Quelle option choisir ?'},
        ],
      );
      final permission = Approval(
        id: 'p',
        method: 'item/commandExecution/requestApproval',
        createdAt: now,
        reason: 'Lancer les tests ?',
      );
      int sequence = 0;
      void update({
        bool busy = true,
        String turn = 'a',
        List<Approval> pending = const [],
        String? outcome,
        String? eventTurn,
        bool replay = false,
      }) {
        sequence++;
        controller.update(
          [
            SessionSummary(
              sessionId: 'a',
              projectId: 'app',
              projectName: 'Demo',
              projectDirectory: '/workspace/demo',
              displayName: 'Notifications',
              connected: true,
              turnInProgress: busy,
              turnId: turn,
              pendingApprovals: pending.length,
              lastActivity: now,
              approvals: pending,
            ),
          ],
          sequence,
          events: [
            if (sequence == 1)
              BridgeEvent(
                sequence: 1,
                at: now,
                kind: 'event',
                method: 'turn/plan/updated',
                turnId: turn,
                sessionId: 'a',
                text: '',
                data: const {
                  'plan': [
                    {'step': 'Lire', 'status': 'completed'},
                    {'step': 'Vérifier', 'status': 'in_progress'},
                  ],
                },
              ),
            if (outcome != null)
              BridgeEvent(
                sequence: sequence,
                at: now,
                kind: 'turn_completed',
                method: 'turn/completed',
                sessionId: 'a',
                turnId: eventTurn ?? turn,
                replayed: replay,
                text: '',
                data: {
                  'turn': {'status': outcome},
                },
              ),
          ],
        );
      }

      update();
      await tester.pumpWidget(
        CodexBridgeApp(
          controller: controller,
          initialLanguage: 'fr',
          initialDarkMode: false,
        ),
      );
      await tester.pumpAndSettle();
      final card = find.byKey(
        ValueKey('conversation-card-${testConnection.id}::a'),
      );
      final height = tester.getSize(card).height;
      Future<void> check(String label) async {
        await tester.pump();
        expect(
          find.descendant(of: card, matching: find.text(label)),
          findsOneWidget,
        );
        expect(tester.getSize(card).height, closeTo(height, 1));
        expect(tester.takeException(), isNull);
      }

      await check('Étape 2/2');
      expect(find.text('Vérifier'), findsOneWidget);
      update(pending: [question]);
      await check('Question');
      expect(find.text('Quelle option choisir ?'), findsOneWidget);
      update(pending: [question, permission]);
      await check('Action requise');
      update(pending: [permission]);
      await check('Autorisation');
      expect(find.text('Lancer les tests ?'), findsOneWidget);
      update();
      await check('Étape 2/2');
      update(busy: false, outcome: 'completed');
      await check('Terminée');
      update(turn: 'b', outcome: 'completed', eventTurn: 'a');
      await check('En cours');
      update(turn: 'b', busy: false, outcome: 'failed');
      await check('Échec');
      update(turn: 'b', busy: false, outcome: 'completed', replay: true);
      await check('Échec');
      update(turn: 'c', busy: false, outcome: 'interrupted');
      await check('Interrompue');
      update(turn: 'd', busy: false, outcome: 'unknown');
      await check('Prête');
    },
  );

  testWidgets(
    'conversation title uses available width beside the top-right menu',
    (tester) async {
      final controller = UpdatingController();
      addTearDown(controller.dispose);
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const name = 'Harmonise le design et les composants';
      controller.update([session('a', 1, title: name)], 1);
      await tester.pumpWidget(
        CodexBridgeApp(
          controller: controller,
          initialDarkMode: false,
          initialLanguage: 'fr',
        ),
      );
      await tester.pumpAndSettle();
      final card = find.byKey(
        ValueKey('conversation-card-${testConnection.id}::a'),
      );
      final title = find.descendant(of: card, matching: find.text(name)).first;
      final titleWidget = tester.widget<Text>(title);
      expect(titleWidget.maxLines, 1);
      expect(titleWidget.overflow, TextOverflow.ellipsis);
      expect(
        find.descendant(of: card, matching: find.byTooltip(name)),
        findsOneWidget,
      );
      final menu = find.byKey(Key('conversation-menu-${testConnection.id}::a'));
      expect(
        tester.getSize(title).width,
        greaterThan(tester.getSize(card).width * .65),
      );
      expect(
        tester.getRect(menu).left,
        greaterThanOrEqualTo(tester.getRect(title).right),
      );
      expect(tester.getRect(menu).top, lessThan(tester.getRect(title).top));
      expect(
        tester.getRect(menu).right,
        closeTo(tester.getRect(card).right, 6),
      );
      expect(tester.getSize(menu).shortestSide, greaterThanOrEqualTo(44));
      expect(
        find.descendant(
          of: card,
          matching: find.byIcon(Icons.archive_outlined),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'compact card groups icon, title and status; details show project and actual model',
    (tester) async {
      final controller = UpdatingController();
      addTearDown(controller.dispose);
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      controller.update([
        session(
          'a',
          1,
          title: 'Review the layout',
          directory: '/workspace/Sample project',
          projectName: 'Sample project',
          model: 'test-model',
          effort: 'high',
        ),
      ], 1);
      await tester.pumpWidget(
        CodexBridgeApp(
          controller: controller,
          initialDarkMode: false,
          initialLanguage: 'en',
        ),
      );
      await tester.pumpAndSettle();
      final card = find.byKey(
        ValueKey('conversation-card-${testConnection.id}::a'),
      );
      expect(tester.getSize(card).height, lessThan(120));
      expect(
        find.descendant(
          of: card,
          matching: find.textContaining('Conversation 1'),
        ),
        findsNothing,
      );
      final title = find.descendant(
        of: card,
        matching: find.text('Review the layout'),
      );
      final status = find
          .descendant(of: card, matching: find.text('Ready'))
          .first;
      final project = find.descendant(
        of: card,
        matching: find.text('Sample project'),
      );
      expect(project, findsOneWidget);
      expect(
        tester.getRect(project).left,
        greaterThan(tester.getRect(status).right),
      );
      expect(
        tester.getCenter(project).dy,
        closeTo(tester.getCenter(status).dy, 1),
      );
      expect(find.byTooltip('/workspace/Sample project'), findsWidgets);
      expect(
        tester.getRect(status).left,
        closeTo(tester.getRect(title).left + 8, .1),
      );
      expect(
        tester.getRect(status).top - tester.getRect(title).bottom,
        lessThan(12),
      );
      await tester.tap(card);
      await tester.pumpAndSettle();
      final model = tester.getRect(
        find.text('Sample project · test-model · high'),
      );
      final connection = tester.getRect(find.text('Connected to Bridge'));
      final menu = find.byKey(const Key('conversation-detail-menu'));
      final button = tester.getRect(menu);
      expect(connection.right, closeTo(model.right, 1));
      expect(button.left - model.right, inInclusiveRange(4, 40));
      expect((model.top + connection.bottom) / 2, closeTo(button.center.dy, 1));
      expect(
        find.descendant(
          of: find.byType(AppBar).last,
          matching: find.byIcon(Icons.refresh_rounded),
        ),
        findsNothing,
      );
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.text('Refresh'), findsOneWidget);
      await tester.tap(find.text('Refresh'));
      await tester.pumpAndSettle();
      expect(controller.refreshed, '${testConnection.id}::a');
      expect(find.text('Refresh'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'opening a promoted card keeps it in place until the next alert',
    (tester) async {
      final controller = UpdatingController();
      addTearDown(controller.dispose);
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final sessions = [session('a', 1), session('b', 2), session('c', 3)];
      controller.update(sessions, 1);
      await tester.pumpWidget(
        CodexBridgeApp(controller: controller, initialDarkMode: false),
      );
      await tester.pumpAndSettle();
      Finder card(String id) =>
          find.byKey(Key('conversation-card-${testConnection.id}::$id'));
      double top(String id) => tester.getTopLeft(card(id)).dy;
      final first = top('a');
      Future<void> complete(String id, int sequence) async {
        controller.update(
          sessions,
          sequence,
          events: [
            BridgeEvent(
              sequence: sequence,
              at: DateTime.utc(2026, 12, 16, 10),
              sessionId: id,
              kind: 'turn_completed',
              method: 'turn/completed',
              text: '',
              data: const {
                'turn': {'status': 'completed'},
              },
            ),
          ],
        );
        await tester.pumpAndSettle();
      }

      await complete('c', 2);
      expect(top('c'), first);
      await tester.tap(card('c'));
      await tester.pumpAndSettle();
      expect(top('c'), first);
      controller.update(sessions, 2);
      await tester.pumpAndSettle();
      expect(top('c'), first);
      // Same timestamp, later sequence.
      await complete('b', 3);
      expect(top('b'), first);
      expect(top('c'), greaterThan(top('b')));
      expect(top('c'), lessThan(top('a')));
    },
  );

  test('alerts keep their rank through reading, resolution and refresh in both groups', () async {
    final controller = BridgeController(MemoryProjectStore());
    addTearDown(controller.dispose);
    final now = DateTime.utc(2026, 12, 16);
    final question = Approval(
      id: 'q',
      method: 'item/tool/requestUserInput',
      createdAt: now,
    );
    final permission = Approval(
      id: 'p',
      method: 'item/fileChange/requestApproval',
      createdAt: now.add(const Duration(seconds: 1)),
    );
    void update(
      int n, {
      bool pending = true,
      List<BridgeEvent> events = const [],
    }) {
      controller.applySnapshotForTesting(
        testConnection,
        BrokerSnapshot(
          lastSequence: n,
          settings: const BrokerSleepSettings(
            preventSleep: false,
            active: false,
            supported: false,
            phoneNotifications: false,
          ),
          sessions: [
            session('f1', 1, favorite: true),
            session('f2', 2, favorite: true),
            session(
              'f3',
              3,
              favorite: true,
              approvals: [if (pending) question],
            ),
            session('a', 4),
            session('b', 5),
            session('c', 6, approvals: [if (pending) permission]),
            session('d', 7, approvals: [if (pending) question]),
          ],
          events: events,
        ),
      );
    }

    List<String> order() =>
        controller.conversations.map((r) => r.sessionId).toList();
    BridgeEvent result(String id, int n, {bool replayed = false}) =>
        BridgeEvent(
          sessionId: id,
          sequence: n,
          kind: 'turn_completed',
          method: 'turn/completed',
          text: '',
          at: now.add(Duration(seconds: n)),
          replayed: replayed,
          data: const {
            'turn': {'status': 'completed'},
          },
        );
    update(1, events: [result('b', 1)]);
    expect(order(), ['f3', 'f1', 'f2', 'c', 'd', 'a', 'b']);
    await controller.markConversationViewed('${testConnection.id}::f3');
    expect(order().first, 'f3');
    update(3, events: [result('f2', 2), result('b', 3)]);
    final promoted = ['f2', 'f3', 'f1', 'b', 'c', 'd', 'a'];
    expect(order(), promoted);
    for (final id in ['f2', 'b']) {
      await controller.markConversationViewed('${testConnection.id}::$id');
      expect(order(), promoted);
    }
    update(4, pending: false, events: [result('d', 4, replayed: true)]);
    expect(order(), promoted);
    update(5, pending: false, events: [result('d', 5)]);
    final next = ['f2', 'f3', 'f1', 'd', 'b', 'c', 'a'];
    expect(order(), next);
    await controller.markConversationViewed('${testConnection.id}::d');
    update(5, pending: false, events: [result('d', 5)]);
    expect(order(), next);
    update(7, pending: false, events: [result('f1', 6), result('b', 7)]);
    expect(order(), ['f1', 'f2', 'f3', 'b', 'd', 'c', 'a']);
  });

  test('a plan alert keeps its position through cancellation, output and a new turn', () {
    final controller = UpdatingController();
    addTearDown(controller.dispose);
    final sessions = [session('a', 1), session('b', 2, busy: true)];
    controller.update(sessions, 1);
    void event(int n, String kind, {String method = '', String status = ''}) {
      controller.update(
        sessions,
        n,
        events: [
          BridgeEvent(
            sessionId: 'b',
            sequence: n,
            kind: kind,
            method: method,
            text: '',
            at: DateTime.utc(2026, 12, 16, 10, n),
            data: {
              'plan': [
                {'step': 'Build', 'status': status},
              ],
            },
          ),
        ],
      );
    }

    String first() => controller.conversations.first.sessionId;
    event(2, 'event', method: 'turn/plan/updated', status: 'completed');
    expect(first(), 'a');
    event(3, 'event', method: 'turn/plan/updated', status: 'in_progress');
    expect(first(), 'b');
    event(4, 'event', method: 'item/commandExecution/outputDelta');
    expect(first(), 'b');
    event(5, 'event', method: 'turn/plan/updated', status: 'completed');
    expect(first(), 'b');
    event(6, 'turn_started');
    expect(first(), 'b');
  });

  test('sorts connected conversations first, then each group by execution directory', () {
    final controller = UpdatingController();
    addTearDown(controller.dispose);
    controller.update([
      session('z', 1, directory: '/elsewhere/zeta', projectName: 'AAA'),
      session('b', 2, directory: '/workspace/Beta', projectName: 'ZZZ'),
      session('a', 3, directory: '/workspace/alpha', projectName: 'MMM'),
      session(
        'idle-a',
        4,
        directory: '/workspace/alpha',
        connected: false,
        busy: true,
      ),
      session('idle-z', 5, directory: '/workspace/zeta', connected: false),
      session('unknown', 6, directory: ''),
    ], 1);
    expect(controller.conversations.map((r) => r.sessionId), [
      'a',
      'b',
      'z',
      'unknown',
      'idle-a',
      'idle-z',
    ]);
  });

  test('a disconnect only moves a favorite behind active favorites', () {
    final controller = UpdatingController();
    addTearDown(controller.dispose);
    void update(int sequence, bool connected) => controller.update([
      session('first', 1, favorite: true, connected: connected),
      session('second', 2, favorite: true),
      session('online', 3),
      session('offline', 4, connected: false),
    ], sequence);

    List<String> order() =>
        controller.conversations.map((item) => item.sessionId).toList();
    update(1, true);
    expect(order(), ['first', 'second', 'online', 'offline']);
    update(2, false);
    expect(order(), ['second', 'first', 'online', 'offline']);
    update(3, true);
    expect(order(), ['first', 'second', 'online', 'offline']);
  });

  test('connection, activity, archives and removals preserve conversation identities', () {
    final controller = UpdatingController();
    addTearDown(controller.dispose);
    controller.update([session('a', 1), session('b', 2)], 1);
    List<String> order() =>
        controller.conversations.map((r) => r.sessionId).toList();
    Map<String, int> numbers() => {
      for (final r in controller.conversations)
        r.sessionId: r.conversationNumber,
    };
    expect(order(), ['a', 'b']);
    controller.update([session('b', 2), session('a', 4, connected: false)], 2);
    expect(order(), ['b', 'a']);
    expect(numbers(), {'a': 1, 'b': 2});
    expect(controller.runtime('${testConnection.id}::a')!.connected, isFalse);
    controller.update([
      session('c', 0),
      session('a', 5),
      session('b', 2, archived: true),
    ], 3);
    expect(order(), ['a', 'b', 'c']);
    expect(numbers(), {'a': 1, 'b': 2, 'c': 3});
    controller.update(
      [session('c', 0), session('b', 6)],
      4,
      events: [
        BridgeEvent(
          sequence: 4,
          at: DateTime.utc(2026, 12, 15, 10, 6),
          kind: 'conversation_closed',
          method: '',
          text: '',
          sessionId: 'a',
        ),
      ],
    );
    expect(order(), ['b', 'c']);
    expect(numbers(), {'b': 2, 'c': 3});
    controller.update([session('a', 7), session('b', 6), session('c', 0)], 5);
    expect(order(), ['a', 'b', 'c']);
    expect(numbers(), {'a': 1, 'b': 2, 'c': 3});
  });

  testWidgets(
    'activity keeps card positions; connection-group changes keep heights and drafts',
    (tester) async {
      final controller = UpdatingController();
      addTearDown(controller.dispose);
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      controller.update([session('a', 1), session('b', 2)], 1);
      await tester.pumpWidget(
        CodexBridgeApp(
          controller: controller,
          initialDarkMode: false,
          initialLanguage: 'en',
        ),
      );
      await tester.pumpAndSettle();
      final first = find.byKey(
        ValueKey('conversation-card-${testConnection.id}::a'),
      );
      final second = find.byKey(
        ValueKey('conversation-card-${testConnection.id}::b'),
      );
      final firstRect = tester.getRect(first);
      final secondRect = tester.getRect(second);
      await tester.enterText(
        find.byKey(const Key('prompt-text-input')),
        'Keep this draft',
      );
      for (var i = 2; i < 7; i++) {
        controller.update([
          session('b', 2),
          session('a', i + 2, busy: i.isEven),
        ], i);
        await tester.pumpAndSettle();
        expect(tester.getRect(first), firstRect);
        expect(tester.getRect(second), secondRect);
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('prompt-text-input')))
              .controller!
              .text,
          'Keep this draft',
        );
      }
      controller.update([
        session('a', 10, connected: false),
        session('b', 2),
      ], 10);
      await tester.pumpAndSettle();
      expect(tester.getRect(second).top, firstRect.top);
      expect(tester.getRect(first).top, secondRect.top);
      expect(tester.getSize(first), firstRect.size);
      expect(tester.getSize(second), secondRect.size);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('prompt-text-input')))
            .controller!
            .text,
        'Keep this draft',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
