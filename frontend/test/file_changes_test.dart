import 'package:codex_bridge/file_changes.dart';
import 'package:codex_bridge/models.dart';
import 'package:codex_bridge/project_page.dart';
import 'package:codex_bridge/localization/bridge_language.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'long command blocks stay compact and remain available in a dialog',
    (tester) async {
      final command = List.generate(30, (i) => 'source line $i').join('\n');
      final entry = TimelineEntry(
        kind: 'command_execution',
        text: command,
        detail: command,
        at: DateTime.utc(2026, 12, 15),
        method: 'item/completed',
        title: 'Commande terminée',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: TimelineCard(entry: entry)),
          ),
        ),
      );
      expect(find.text(command), findsNothing);
      expect(
        tester.getSize(find.byType(TimelineCard)).height,
        lessThanOrEqualTo(48),
      );
      await tester.tap(find.text('source line 0'));
      await tester.pumpAndSettle();
      expect(find.text(command), findsNWidgets(2));
      await tester.tap(find.text('Voir la commande et la sortie'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.text('Commande et sortie'), findsOneWidget);
      expect(find.text('Commande'), findsOneWidget);
      expect(find.text('Sortie'), findsOneWidget);
      expect(
        find.descendant(of: find.byType(Dialog), matching: find.text(command)),
        findsNWidgets(2),
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'command dialog wraps long lines and copies the original sections separately',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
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
      const command = 'flutter test --reporter expanded test/widget_test.dart';
      final output = '  example output ${"x" * 160}\n  second line\n';
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [BridgeStrings.delegate],
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showCommandDialog(
                  context,
                  command: command,
                  output: output,
                  metadata: 'Failed • code 1',
                  failed: true,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Command and output'), findsOneWidget);
      expect(find.text('Failed • code 1'), findsOneWidget);
      expect(find.byType(SelectableText), findsNWidgets(2));
      expect(tester.getSize(find.text(output)).width, lessThan(296));
      expect(tester.getSize(find.text(output)).height, greaterThan(110));
      for (final label in ['Copy command', 'Copy output']) {
        final button = find.byTooltip(label);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pump();
      }
      expect(copied, [command, output]);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a failed command stays on one line on a narrow phone and toggles',
    (tester) async {
      final entry = TimelineEntry(
        kind: 'command_execution',
        text: "/bin/zsh -lc 'flutter test'",
        detail: 'Error output',
        metadata: 'Échec  •  code 1',
        at: DateTime.utc(2026),
        method: 'item/completed',
        title: 'Commande échouée',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 260,
              child: SingleChildScrollView(child: TimelineCard(entry: entry)),
            ),
          ),
        ),
      );
      final header = find.text('flutter test');
      expect(
        tester.getSize(find.byType(TimelineCard)).height,
        lessThanOrEqualTo(48),
      );
      expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
      expect(find.text('Error output'), findsNothing);
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(find.text(entry.text), findsOneWidget);
      expect(find.text('Error output'), findsOneWidget);
      expect(find.text(entry.metadata), findsOneWidget);
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(find.text('Error output'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'English file dialog handles a synchronous read failure and retries',
    (tester) async {
      var reads = 0;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [BridgeStrings.delegate],
          home: Scaffold(
            body: FileChangeCard(
              change: const ApprovalFileChange(
                path: 'file.dart',
                diff: '@@ -1 +1 @@\n-old\n+new',
              ),
              readFile: () {
                if (++reads == 1) throw StateError('unavailable');
                return Future.value('complete source');
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Full file'));
      await tester.pumpAndSettle();
      expect(find.text('Could not load the full file.'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('complete source'), findsOneWidget);
      expect(reads, 2);
      expect(tester.takeException(), isNull);
    },
  );
  test('unified diff counts ignore headers and retain source line numbers', () {
    final lines = parseDiff(
      '--- a/file.dart\n+++ b/file.dart\n@@ -10,2 +10,3 @@\n context\n-old\n+new\n+added\n',
    );
    expect(lines.where((line) => line.kind == 'add').length, 2);
    expect(lines.where((line) => line.kind == 'delete').length, 1);
    expect(
      lines.where((line) => line.kind == 'add').map((line) => line.number),
      [11, 12],
    );
    expect(
      ApprovalFileChange.fromJson({
        'path': 'file.dart',
        'kind': {'type': 'update'},
      }).kind,
      'update',
    );
  });

  testWidgets(
    'timeline previews a bounded diff and opens full current file only on demand',
    (tester) async {
      final diff =
          '@@ -1 +1,40 @@\n-old\n${List.generate(40, (i) => '+new line $i').join('\n')}';
      final entry = buildTimeline([
        BridgeEvent(
          sequence: 1,
          at: DateTime.utc(2026, 12, 15),
          kind: 'item',
          method: 'item/completed',
          text: '',
          itemId: 'change',
          data: {
            'item': {
              'id': 'change',
              'type': 'fileChange',
              'changes': [
                {
                  'path': 'lib/file.dart',
                  'kind': {'type': 'update'},
                  'diff': diff,
                },
              ],
            },
          },
        ),
      ]).single;
      var reads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TimelineCard(
              entry: entry,
              readFile: (path) async {
                reads++;
                expect(path, 'lib/file.dart');
                return 'the entire current file\nnot just the diff';
              },
            ),
          ),
        ),
      );
      expect(reads, 0);
      expect(find.text('new line 39'), findsNothing);
      expect(find.text('+40'), findsOneWidget);
      final heading = tester.getRect(find.text('Fichier modifié'));
      final path = tester.getRect(find.text('lib/file.dart'));
      final time = tester.getRect(
        find.text(entry.at.toLocal().toString().substring(11, 19)),
      );
      expect(path.top, greaterThan(heading.bottom));
      expect(path.left, closeTo(heading.left, 1));
      expect(time.left - heading.right, closeTo(8, 1));
      expect(time.center.dy, closeTo(heading.center.dy, 1));
      expect(
        tester.widget<Text>(find.text('lib/file.dart')).style!.fontSize,
        lessThan(
          tester.widget<Text>(find.text('Fichier modifié')).style!.fontSize!,
        ),
      );
      final diffLabel = tester.getCenter(find.text('Voir le diff complet'));
      final fileLabel = tester.getCenter(find.text('Fichier complet'));
      expect(fileLabel.dy, closeTo(diffLabel.dy, 1));
      final action = find.ancestor(
        of: find.text('Fichier complet'),
        matching: find.byWidgetPredicate((w) => w is OutlinedButton),
      );
      final right = tester.getRect(find.byType(FileChangeCard)).right;
      expect(right - tester.getRect(action).right, closeTo(9, 1));
      await tester.tap(find.text('Fichier complet'));
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(
        find.text('the entire current file\nnot just the diff'),
        findsOneWidget,
      );
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.byTooltip('Fermer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Voir le diff complet'));
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(find.text(diff), findsOneWidget);
    },
  );

  for (final size in [
    const Size(320, 700),
    const Size(768, 1024),
    const Size(1280, 900),
  ]) {
    testWidgets('file preview and modal fit $size with large text', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: FileChangeCard(
                at: DateTime(2026, 1, 1, 14, 30, 56),
                applied: true,
                change: const ApprovalFileChange(
                  path: 'a/long/project/path/file.dart',
                  kind: 'update',
                  diff: '@@ -1 +1 @@\n-old\n+new',
                ),
                readFile: () async => 'full file\n',
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Fichier complet'));
      await tester.pumpAndSettle();
      expect(find.text('full file\n'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
