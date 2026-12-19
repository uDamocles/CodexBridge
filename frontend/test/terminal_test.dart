import 'dart:async';
import 'dart:convert';

import 'package:codex_bridge/app.dart';
import 'package:codex_bridge/bridge_api.dart';
import 'package:codex_bridge/conversation_markdown.dart';
import 'package:codex_bridge/design_preview.dart';
import 'package:codex_bridge/models.dart';
import 'package:codex_bridge/project_page.dart';
import 'package:codex_bridge/terminal_connection.dart';
import 'package:codex_bridge/terminal_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm2/xterm.dart';

class RecordingTerminalApi extends BridgeApi {
  RecordingTerminalApi() : super(PreviewController.connection);
  final frames = StreamController<Map<String, Object?>>.broadcast();
  final inputs = <Map<String, Object?>>[];
  final requestedSince = <int>[];
  final closed = <String>[];
  @override
  Future<String> openTerminal(String sessionId, int cols, int rows) async =>
      'terminal-one';
  @override
  Stream<Map<String, Object?>> terminalEvents(
    String sessionId,
    String id,
    int since,
  ) async* {
    requestedSince.add(since);
    yield const {'connected': true};
    yield* frames.stream;
  }

  @override
  Future<void> terminalInput(
    String sessionId,
    String id,
    Map<String, Object?> value,
  ) async => inputs.add(value);
  @override
  Future<void> closeTerminal(String sessionId, String terminalId) async =>
      closed.add(terminalId);
}

class TerminalPreviewController extends PreviewController {
  final peer = PreviewTerminalConnection();
  int promptCalls = 0;
  @override
  BridgeTerminalConnection terminalConnection(String id) => peer;
  @override
  Future<void> sendPrompt(
    String id,
    String text, {
    List<PromptImage> images = const [],
  }) async {
    promptCalls++;
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('terminal stays attached across server maintenance', () async {
    final api = RecordingTerminalApi();
    final connection = BridgeTerminalConnection(api, 'session');
    await connection.start(80, 24);
    await Future<void>.delayed(Duration.zero);
    connection.send('old input');
    api.frames.add({'sequence': 1, 'suspended': true});
    await Future<void>.delayed(Duration.zero);
    expect(connection.suspended, isTrue);
    expect(connection.ready, isFalse);
    await connection.pause();
    connection.resume();
    await Future<void>.delayed(Duration.zero);
    expect(api.requestedSince, [0, 1]);
    expect(connection.ready, isFalse);
    connection.send('paused input');
    connection.resize(99, 41);
    api.frames.add({'sequence': 2, 'reset': true});
    await Future<void>.delayed(Duration.zero);
    expect(connection.ready, isTrue);
    expect(connection.suspended, isFalse);
    expect(connection.ended, isFalse);
    expect(connection.terminalId, 'terminal-one');
    expect(api.closed, isEmpty);
    connection.send('new input');
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(api.inputs, [
      {'data': base64Encode(utf8.encode('new input'))},
      {'cols': 99, 'rows': 41},
    ]);
    api.frames.add({'sequence': 3, 'suspended': true});
    api.frames.add({'sequence': 4, 'exit': 1, 'restoreFailed': true});
    await Future<void>.delayed(Duration.zero);
    expect(connection.ready, isFalse);
    expect(connection.suspended, isFalse);
    expect(connection.error, 'Impossible de rouvrir un terminal du Bridge.');
    await connection.close();
    connection.dispose();
    await api.frames.close();
  });

  test('the complete proposed plan replaces streamed fragments', () {
    final at = DateTime.utc(2026);
    final events = [
      for (final n in [1, 2])
        BridgeEvent(
          sequence: n,
          at: at,
          kind: 'activity',
          method: 'item/plan/delta',
          itemId: 'p',
          text: 'line$n',
        ),
    ];
    expect(buildTimeline(events).single.text, 'line1line2');
    events.add(
      BridgeEvent(
        sequence: 3,
        at: at,
        kind: 'item',
        method: 'item/completed',
        itemId: 'p',
        text: '',
        data: const {
          'item': {'type': 'plan', 'id': 'p', 'text': '**Final**'},
        },
      ),
    );
    expect(buildTimeline(events).single.text, '**Final**');
    expect(buildTimeline(events).single.kind, 'plan');
  });

  for (final width in [1280.0, 768.0, 390.0, 320.0]) {
    testWidgets('review, refine and implement a plan at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 900);
      addTearDown(tester.view.reset);
      final controller = PreviewController()..showPlanPreview();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        CodexBridgeApp(
          controller: controller,
          initialLanguage: 'fr',
          initialDarkMode: false,
        ),
      );
      await tester.pumpAndSettle();
      if (width < 600) {
        await tester.tap(
          find.byKey(const Key('conversation-card-preview::one')),
        );
        await tester.pumpAndSettle();
      }
      final mode = find.byKey(const Key('composer-mode'));
      final input = find.byKey(const Key('prompt-text-input'));
      final modeRect = tester.getRect(mode);
      final attachRect = tester.getRect(find.byTooltip('Joindre une image'));
      if (width < 600) {
        final body = tester.getRect(find.byType(ConversationMarkdown));
        expect(body.left, 20);
        expect(width - body.right, 20);
        expect(modeRect.center.dx, attachRect.center.dx);
        expect(modeRect.bottom, lessThanOrEqualTo(attachRect.top));
        expect(attachRect.height, greaterThanOrEqualTo(44));
        expect(tester.getRect(input).left - modeRect.right, 8);
        expect(
          tester.getRect(input).center.dy,
          tester.getCenter(find.byTooltip('Envoyer')).dy,
        );
      } else {
        expect(modeRect.center.dy, attachRect.center.dy);
        expect(modeRect.right, lessThanOrEqualTo(attachRect.left));
      }
      final runtime = controller.runtime('preview::one')!;
      expect(find.byTooltip('Copier le plan'), findsOneWidget);
      if (width >= 1100) expect(find.text('Plan à valider'), findsOneWidget);
      await tester.tap(mode);
      await tester.pumpAndSettle();
      expect(runtime.planning, isFalse);
      if (width < 600) expect(tester.getRect(mode), modeRect);
      await tester.enterText(input, '/plan');
      await tester.tap(find.byTooltip('Envoyer'));
      await tester.pumpAndSettle();
      expect(runtime.planning, isTrue);
      expect(find.byType(CodexTerminalPage), findsNothing);
      expect(tester.widget<TextField>(input).controller!.text, isEmpty);
      await tester.tap(mode);
      await tester.pumpAndSettle();
      await tester.enterText(input, 'Brouillon');
      await tester.tap(find.byKey(const Key('refine-plan')));
      await tester.pumpAndSettle();
      expect(runtime.planning, isTrue);
      expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
      await tester.tap(find.byKey(const Key('implement-plan')));
      await tester.pumpAndSettle();
      expect(runtime.implementing, isTrue);
      expect(runtime.planning, isFalse);
      expect(find.byKey(const Key('implement-plan')), findsNothing);
      expect(tester.widget<TextField>(input).controller!.text, 'Brouillon');
      expect(tester.takeException(), isNull);
    });
  }

  test(
    'terminal input is batched, UTF-8 encoded and independent of prompts',
    () async {
      final api = RecordingTerminalApi();
      final connection = BridgeTerminalConnection(api, 'session');
      await connection.start(80, 24);
      await Future<void>.delayed(Duration.zero);
      connection.send('/model');
      connection.send(' é\r');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(api.inputs.length, 1);
      expect(
        utf8.decode(base64Decode(api.inputs.single['data']! as String)),
        '/model é\r',
      );
      await connection.close();
      expect(api.closed, ['terminal-one']);
      connection.dispose();
      await api.frames.close();
    },
  );

  test(
    'terminal resumes its stream from the last sequence and drops duplicates',
    () async {
      final api = RecordingTerminalApi();
      final connection = BridgeTerminalConnection(api, 'session');
      final received = <Map<String, Object?>>[];
      final subscription = connection.output.listen(received.add);
      await connection.start(80, 24);
      await Future<void>.delayed(Duration.zero);
      api.frames.add({
        'sequence': 4,
        'data': base64Encode(utf8.encode('first')),
      });
      await Future<void>.delayed(Duration.zero);
      await connection.pause();
      connection.resume();
      await Future<void>.delayed(Duration.zero);
      api.frames.add({
        'sequence': 4,
        'data': base64Encode(utf8.encode('duplicate')),
      });
      api.frames.add({
        'sequence': 5,
        'data': base64Encode(utf8.encode('second')),
      });
      await Future<void>.delayed(Duration.zero);
      expect(api.requestedSince, [0, 4]);
      expect(received.map((frame) => frame['sequence']), [4, 5]);
      await connection.close();
      connection.dispose();
      await subscription.cancel();
      await api.frames.close();
    },
  );

  for (final width in [390.0, 768.0, 1280.0]) {
    testWidgets('composer terminal shortcut at $width keeps the draft', (
      tester,
    ) async {
      final controller = TerminalPreviewController();
      addTearDown(controller.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 900);
      addTearDown(tester.view.reset);
      controller.runtime('preview::one')!.canOpenTerminal = true;
      await tester.pumpWidget(
        CodexBridgeApp(
          controller: controller,
          initialLanguage: 'fr',
          initialDarkMode: false,
        ),
      );
      await tester.pumpAndSettle();
      if (width < 600) {
        await tester.tap(
          find.byKey(const Key('conversation-card-preview::one')),
        );
        await tester.pumpAndSettle();
      }
      final input = find.byKey(const Key('prompt-text-input'));
      expect(input, findsOneWidget);
      final shortcut = find.byKey(const Key('composer-terminal'));
      if (width < 600) {
        expect(shortcut, findsNothing);
        return;
      }
      expect(shortcut, findsOneWidget);
      expect(
        tester.getRect(shortcut).left,
        greaterThan(tester.getRect(input).right),
      );
      expect(
        tester.getRect(shortcut).right,
        lessThan(tester.getRect(find.byTooltip('Guider Codex')).left),
      );
      await tester.enterText(input, 'Brouillon');
      await tester.tap(shortcut);
      await tester.pumpAndSettle();
      expect(find.byType(CodexTerminalPage), findsOneWidget);
      expect(controller.peer.sent, isEmpty);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input).controller!.text, 'Brouillon');
      expect(controller.promptCalls, 0);
    });
  }

  testWidgets('a narrow native desktop keeps the full terminal height', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final controller = TerminalPreviewController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: CodexTerminalPage(
            controller: controller,
            projectId: 'preview::two',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TerminalView), findsOneWidget);
      expect(find.text('Ctrl+C'), findsNothing);
      expect(find.byIcon(Icons.keyboard_outlined), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'terminal palettes change in place and persist without sending input',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Future<void> open() async {
        final controller = TerminalPreviewController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          CodexBridgeApp(
            key: UniqueKey(),
            controller: controller,
            initialLanguage: 'fr',
            initialDarkMode: false,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('conversation-card-preview::two')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('composer-terminal')));
        await tester.pumpAndSettle();
      }

      await open();
      TerminalView view() =>
          tester.widget<TerminalView>(find.byType(TerminalView));
      final original = view().terminal;
      for (final theme in [
        'Nord',
        'Solarized Light',
        'Monokai',
        'Solarized Dark',
        'GitHub Light',
        'Dracula',
      ]) {
        await tester.tap(find.byKey(const Key('terminal-themes')));
        await tester.pumpAndSettle();
        final item = find.byKey(ValueKey('terminal-theme-$theme'));
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
        expect(view().terminal, same(original));
        final p = view().theme;
        final a = p.foreground.computeLuminance(),
            b = p.background.computeLuminance();
        expect(
          (a > b ? (a + .05) / (b + .05) : (b + .05) / (a + .05)),
          greaterThan(4.5),
        );
      }
      expect(view().theme.background, const Color(0xff282a36));
      await open();
      expect(view().theme.background, const Color(0xff282a36));
    },
  );

  testWidgets(
    'a slash command opens the native terminal without becoming an agent prompt',
    (tester) async {
      final controller = TerminalPreviewController();
      addTearDown(controller.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        CodexBridgeApp(controller: controller, initialDarkMode: false),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('conversation-card-preview::two')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('prompt-text-input')),
        '/model',
      );
      await tester.tap(find.byTooltip('Envoyer'));
      await tester.pumpAndSettle();
      expect(find.byType(CodexTerminalPage), findsOneWidget);
      expect(tester.getSize(find.byType(AppBar)).height, 60);
      expect(find.text('Ctrl+C'), findsNothing);
      expect(find.byIcon(Icons.keyboard_outlined), findsNothing);
      tester.view.physicalSize = const Size(768, 1024);
      await tester.pumpAndSettle();
      expect(find.text('Ctrl+C'), findsOneWidget);
      tester.view.physicalSize = const Size(1280, 1000);
      await tester.pumpAndSettle();
      final view = tester.widget<TerminalView>(find.byType(TerminalView));
      final palette = view.theme;
      for (final color in [
        palette.foreground,
        palette.brightBlack,
        palette.red,
        palette.green,
        palette.yellow,
        palette.blue,
        palette.cyan,
        palette.magenta,
      ]) {
        expect(
          (palette.background.computeLuminance() + .05) /
              (color.computeLuminance() + .05),
          greaterThanOrEqualTo(4.5),
        );
      }
      final terminal = view.terminal;
      terminal.write('\x1b[0m\x1b[38;2;145;160;170m');
      expect(terminal.cursor.foreground & 0xffffff, 0x465b70);
      terminal.write('\x1b[0m\x1b[38;5;247m');
      expect(terminal.cursor.foreground & 0xffffff, 0x465b70);
      terminal.write('\x1b[0m\x1b[38;2;0;65;170m');
      expect(terminal.cursor.foreground & 0xffffff, 0x0041aa);
      expect(palette.background.computeLuminance(), lessThan(.88));
      expect(palette.foreground.computeLuminance(), greaterThan(.05));
      terminal.write('\x1b[0m\x1b[38;2;255;0;60m');
      expect(
        terminal.cursor.foreground & 0xffffff,
        palette.red.toARGB32() & 0xffffff,
      );
      terminal.write('\x1b[0m\x1b[38;5;214m');
      expect(
        terminal.cursor.foreground & 0xffffff,
        palette.yellow.toARGB32() & 0xffffff,
      );
      terminal.write('\x1b[0m\x1b[48;2;244;246;248m');
      expect(terminal.cursor.background & 0xffffff, 0xdbe4ec);
      terminal.write('\x1b[0m\x1b[48;2;20;25;30m\x1b[38;2;255;0;60m');
      expect(terminal.cursor.foreground & 0xffffff, 0xff003c);
      terminal.write('\x1b[0m');
      expect(controller.promptCalls, 0);
      await tester.tap(find.byKey(const Key('terminal-run-prepared-command')));
      await tester.pump();
      expect(controller.peer.sent, contains('/model'));
      expect(controller.peer.sent, contains('\r'));
      expect(controller.promptCalls, 0);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(ProjectPage), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('prompt-text-input')))
            .controller!
            .text,
        isEmpty,
      );
    },
  );

  for (final width in [320.0, 768.0, 1280.0]) {
    testWidgets(
      'terminal and virtual keys fit width $width with enlarged text',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 800));
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(() async {
          tester.platformDispatcher.clearTextScaleFactorTestValue();
          await tester.binding.setSurfaceSize(null);
        });
        final controller = TerminalPreviewController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: CodexTerminalPage(
              controller: controller,
              projectId: 'preview::two',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(TerminalView), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.widgetWithText(TextButton, '/'));
        await tester.pump();
        expect(controller.peer.sent, contains('/'));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
