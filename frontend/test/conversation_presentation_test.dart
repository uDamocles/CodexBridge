import 'package:codex_bridge/conversation_markdown.dart';
import 'package:codex_bridge/conversation_activity.dart';
import 'package:codex_bridge/bridge_controller.dart';
import 'package:codex_bridge/models.dart';
import 'package:codex_bridge/project_page.dart';
import 'package:codex_bridge/external_link.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_test.dart' show testConnection;

void main() {
  test('list preview keeps readable Markdown labels without markers', () {
    expect(
      conversationPreview(
        '**Live updates** and [documentation](https://example.org).',
      ),
      'Live updates and documentation.',
    );
    expect(conversationPreview('\n# Heading\nMore text'), 'Heading');
    expect(conversationPreview('`**literal**`'), '**literal**');
  });
  test('external opener rejects executable and relative targets', () async {
    for (final url in [
      'javascript:alert(1)',
      'file:///tmp/test.sh',
      '../script',
      'data:text/html,test',
      'https:/missing-host',
    ]) {
      expect(await openConversationLink(url), isFalse);
    }
  });

  testWidgets('renders Markdown, opens links and copies their exact URL', (
    tester,
  ) async {
    const url =
        'http://127.0.0.1:8799/preview.html?page=index.html&device=desktop#example';
    final opened = <Uri>[];
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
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
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConversationMarkdown(
            data:
                '**Bold** and *italic*, `code`, ~~deleted~~.\n\n- First\n- Second\n\n[Desktop **preview**]($url)',
            openLink: (uri) async {
              opened.add(uri);
              return true;
            },
          ),
        ),
      ),
    );
    expect(find.textContaining('**Bold**', findRichText: true), findsNothing);
    final spans = [
      ...tester.widgetList<RichText>(find.byType(RichText)).map((w) => w.text),
      ...tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .map((w) => w.textSpan)
          .whereType<InlineSpan>(),
    ];
    bool hasStyle(
      InlineSpan span,
      bool Function(TextSpan) predicate, [
      TextStyle inherited = const TextStyle(),
    ]) {
      if (span is! TextSpan) return false;
      final effective = inherited.merge(span.style);
      return predicate(TextSpan(text: span.text, style: effective)) ||
          (span.children ?? []).any(
            (child) => hasStyle(child, predicate, effective),
          );
    }

    expect(
      spans.any(
        (w) => hasStyle(
          w,
          (s) =>
              (s.text ?? '').contains('Bold') &&
              s.style?.fontWeight == FontWeight.bold,
        ),
      ),
      isTrue,
    );
    expect(
      spans.any(
        (w) => hasStyle(
          w,
          (s) =>
              (s.text ?? '').contains('italic') &&
              s.style?.fontStyle == FontStyle.italic,
        ),
      ),
      isTrue,
    );
    await tester.tap(find.text('Desktop preview', findRichText: true));
    await tester.pump();
    expect(opened.single.toString(), url);
    final copy = find.widgetWithIcon(IconButton, Icons.link_rounded);
    expect(tester.widget<IconButton>(copy).tooltip, "Copier l'url : $url");
    expect(find.byTooltip(url), findsOneWidget);
    await tester.tap(copy);
    await tester.pump();
    expect(copied, [url]);
    expect(opened, hasLength(1));
    expect(find.text('Lien copié.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'copies each code block independently and keeps inline code plain',
    (tester) async {
      const first = 'cd ~/projects/sample\ngit push -u origin main';
      const second = '  echo "<a> && **literal**"\n\n  echo done  ';
      final copied = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 280,
              child: ConversationMarkdown(
                data:
                    'Use `git` here.\n\n```bash\n$first\n```\n\nNext\n\n~~~\n$second\n~~~',
              ),
            ),
          ),
        ),
      );
      final buttons = find.byTooltip('Copier le code');
      expect(buttons, findsNWidgets(2));
      final position = tester.getCenter(buttons.last);
      await tester.drag(find.text(second), const Offset(-100, 0));
      await tester.pumpAndSettle();
      expect(tester.getCenter(buttons.last), position);
      await tester.tap(buttons.last);
      await tester.pump();
      expect(find.text('Code copié.'), findsOneWidget);
      await tester.tap(buttons.first);
      await tester.pump();
      expect(copied, [second, first]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('code stays literal; unsupported links cannot execute anything', (
    tester,
  ) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConversationMarkdown(
            data:
                '```text\n**literal**\n```\n\n[Command](javascript:alert%281%29)',
            openLink: (_) async {
              opened = true;
              return true;
            },
          ),
        ),
      ),
    );
    expect(
      find.textContaining('**literal**', findRichText: true),
      findsWidgets,
    );
    await tester.tap(find.text('Command', findRichText: true));
    await tester.pump();
    expect(opened, isFalse);
    expect(find.textContaining('Impossible d’ouvrir'), findsOneWidget);
  });

  for (final width in [320.0, 768.0, 1280.0]) {
    testWidgets('Markdown remains readable at $width with large text', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 900),
              textScaler: const TextScaler.linear(1.8),
            ),
            child: const Scaffold(
              body: SingleChildScrollView(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: ConversationMarkdown(
                    data:
                        '# Title\n\n**Bold** and text.\n\n[Very long preview link with several words that need to wrap](https://example.org/a-long-path?one=1&two=2)\n\n| Feature | State |\n| --- | --- |\n| Markdown | Ready |\n\n- [x] Done\n- [ ] Next\n\n> Quoted text\n\n```sh\nlong_command --with-an-argument-that-does-not-fit-on-a-small-screen\n```',
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  }

  ProjectRuntime runtime() =>
      ProjectRuntime(
          runtimeId: 'r',
          connectionId: 'c',
          config: testConnection,
          projectName: 'Sample project',
        )
        ..connected = true
        ..turnInProgress = true
        ..turnId = 'turn';
  BridgeEvent event(
    int sequence,
    String method,
    Map<String, Object?> data, {
    String text = '',
    String turn = 'turn',
  }) => BridgeEvent(
    sequence: sequence,
    sessionId: 's',
    at: DateTime.utc(2026, 12, 15, 10),
    kind: 'event',
    method: method,
    data: data,
    text: text,
    turnId: turn,
    itemId: 'reasoning',
  );

  test(
    'compaction stays active through unrelated completions and updates the same card only on completion',
    () {
      final r = runtime();
      const data = {
        'item': {'id': 'compact', 'type': 'contextCompaction'},
      };
      r.events.add(event(1, 'item/started', data));
      final pending = buildTimeline(r.events).single;
      expect(pending.title, 'Compactage du contexte en cours');
      expect(pending.text, contains('condense'));
      expect(conversationActivityLabel(r), pending.title);
      r.events.add(
        event(2, 'item/completed', {
          'item': {'type': 'commandExecution', 'id': 'cmd'},
        }),
      );
      expect(conversationActivityLabel(r), pending.title);
      r.events.add(event(3, 'item/completed', data));
      final cards = buildTimeline(r.events);
      expect(
        cards.where((e) => e.kind == 'context_compaction').single.title,
        'Contexte compacté',
      );
      expect(conversationActivityLabel(r), 'Codex travaille…');
      r.events.add(
        event(4, 'item/started', {
          'item': {'type': 'fileChange'},
        }),
      );
      expect(conversationActivityLabel(r), 'Modification des fichiers');
    },
  );

  test(
    'activity uses actual turn events and follows automatic approval review',
    () {
      final r = runtime();
      r.events.add(
        event(
          1,
          'item/reasoning/summaryTextDelta',
          {},
          text: '**Checking the layout**\nMore detail.',
        ),
      );
      expect(conversationActivityLabel(r), 'Checking the layout');
      r.events.add(
        event(2, 'item/autoApprovalReview/started', {'reviewId': 'one'}),
      );
      expect(
        conversationActivityLabel(r),
        'Analyse de la demande d’autorisation',
      );
      expect(r.approvals, isEmpty);
      r.events.add(
        event(3, 'item/autoApprovalReview/completed', {'reviewId': 'one'}),
      );
      expect(conversationActivityLabel(r), 'Checking the layout');
      r.events.add(
        event(4, 'item/started', {
          'item': {'type': 'commandExecution'},
        }),
      );
      expect(conversationActivityLabel(r), 'Exécution de commande');
      r.events.add(
        event(
          5,
          'item/reasoning/summaryTextDelta',
          {},
          text: '**Old turn**',
          turn: 'older',
        ),
      );
      expect(conversationActivityLabel(r), 'Exécution de commande');
      r.events.add(
        event(6, 'thread/status/changed', {
          'status': {
            'type': 'active',
            'activeFlags': ['waitingOnUserInput'],
          },
        }),
      );
      expect(conversationActivityLabel(r), 'En attente de votre réponse');
    },
  );

  test(
    'latest public title survives empty reasoning and a rolled history only for its turn',
    () {
      final r = runtime();
      r.events.addAll([
        event(1, 'item/reasoning/summaryTextDelta', {'delta': '**Planning '}),
        event(2, 'item/reasoning/summaryTextDelta', {
          'delta': 'scroll anchoring**',
        }),
        event(3, 'item/started', {
          'item': {'type': 'reasoning', 'summary': []},
        }),
      ]);
      expect(conversationActivityLabel(r), 'Planning scroll anchoring');
      r.earlierHeading.accept(r.events.removeAt(0));
      r.earlierHeading.accept(r.events.removeAt(0));
      expect(conversationActivityLabel(r), 'Planning scroll anchoring');
      r.events.add(
        event(4, 'item/reasoning/summaryTextDelta', {
          'summaryIndex': 1,
          'delta': '**Testing**',
        }),
      );
      expect(conversationActivityLabel(r), 'Testing');
      r.events.add(
        event(5, 'item/completed', {
          'item': {
            'type': 'reasoning',
            'summary': ['**Final check**'],
          },
        }),
      );
      expect(conversationActivityLabel(r), 'Final check');
      r.turnId = 'new turn';
      expect(conversationActivityLabel(r), 'Codex travaille…');
    },
  );

  testWidgets('activity clock uses known turn start and interrupt works', (
    tester,
  ) async {
    final r = runtime()
      ..turnStartedAt = DateTime.now().subtract(
        const Duration(minutes: 6, seconds: 29),
      );
    var interrupted = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConversationActivity(
            runtime: r,
            onInterrupt: () {
              interrupted = true;
            },
          ),
        ),
      ),
    );
    expect(find.text('6:29'), findsOneWidget);
    r.turnStartedAt = DateTime.now().subtract(
      const Duration(minutes: 6, seconds: 30),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('6:30'), findsOneWidget);
    await tester.tap(find.byTooltip('Interrompre'));
    expect(interrupted, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
