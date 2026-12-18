import 'package:codex_bridge/app.dart';
import 'package:codex_bridge/design/appearance.dart';
import 'package:codex_bridge/design/bridge_theme.dart';
import 'package:codex_bridge/design_preview.dart';
import 'package:codex_bridge/project_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('navbar keeps ten pixels between the bridge and its name', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(appBar: AppBar(title: const CodexBridgeBrand())),
      ),
    );
    final brand = find.byType(CodexBridgeBrand);
    final icon = tester.getRect(
      find.descendant(of: brand, matching: find.byType(Image)),
    );
    final text = tester.getRect(
      find.descendant(of: brand, matching: find.byType(Text)),
    );
    expect(text.left - icon.right, closeTo(10, .1));
    expect(text.center.dy, closeTo(icon.center.dy, .1));
    expect(icon.height, 31);
    expect(find.bySemanticsLabel('Codex Bridge by Connectiva'), findsOneWidget);
  });

  for (final width in [320.0, 390.0, 768.0, 1280.0]) {
    testWidgets('dashboard and conversation fit $width with enlarged text', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 1000));
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(() async {
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        await tester.binding.setSurfaceSize(null);
      });
      final controller = PreviewController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(CodexBridgeApp(controller: controller));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      if (width >= 600 && width < 1100) {
        await tester.tap(find.byTooltip('Afficher les conversations'));
        await tester.pumpAndSettle();
      }
      final card = find.byKey(const ValueKey('conversation-card-preview::one'));
      await tester.scrollUntilVisible(
        card,
        200,
        scrollable: width >= 600 && width < 1100
            ? find
                  .descendant(
                    of: find.byType(Drawer),
                    matching: find.byType(Scrollable),
                  )
                  .first
            : find.byType(Scrollable).first,
      );
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  for (final entry in {
    'dark': bridgeDarkTheme(),
    'light': AppThemeConfig.defaults(),
  }.entries) {
    testWidgets('${entry.key} theme highlights Codex replies in mint', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: bridgeTheme(config: entry.value),
          home: Scaffold(
            body: Column(
              children: [
                for (final kind in [
                  'user_message',
                  'message_delta',
                  'reasoning',
                ])
                  TimelineCard(
                    entry: TimelineEntry(
                      kind: kind,
                      title: kind,
                      text: 'Example',
                      method: 'item/completed',
                      at: DateTime.utc(2026),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      final cards = find.byType(TimelineCard);
      Color? background(int index) {
        final container = tester.widget<Container>(
          find
              .descendant(of: cards.at(index), matching: find.byType(Container))
              .first,
        );
        return (container.decoration as BoxDecoration).color;
      }

      final colors = entry.value.values;
      final surface = colors[AppThemeKey.cardBackground]!.color;
      expect(background(0), surface);
      expect(
        background(1),
        Color.alphaBlend(
          colors[AppThemeKey.success]!.color.withValues(alpha: .14),
          surface,
        ),
      );
      expect(background(2), colors[AppThemeKey.tableSelectedBackground]!.color);
    });

    testWidgets('${entry.key} theme remains authoritative throughout the app', (
      tester,
    ) async {
      final controller = PreviewController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        CodexBridgeApp(
          controller: controller,
          initialDarkMode: entry.key == 'dark',
        ),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(DashboardPage));
      expect(
        Theme.of(context).scaffoldBackgroundColor,
        entry.value.values[AppThemeKey.appBackground]!.color,
      );
      expect(
        Theme.of(context).colorScheme.onSurface,
        entry.value.values[AppThemeKey.textPrimary]!.color,
      );
      await tester.tap(find.byTooltip('Afficher les conversations'));
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('conversation-card-preview::one'));
      await tester.scrollUntilVisible(
        card,
        200,
        scrollable: find
            .descendant(
              of: find.byType(Drawer),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
