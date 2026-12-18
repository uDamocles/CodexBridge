import 'package:codex_bridge/app.dart';
import 'package:codex_bridge/bridge_controller.dart';
import 'package:codex_bridge/design_preview.dart';
import 'package:codex_bridge/project_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const firstCard = ValueKey('conversation-card-preview::one');
const secondCard = ValueKey('conversation-card-preview::two');

Future<void> openWorkspace(
  WidgetTester tester,
  Size size,
  PreviewController controller,
) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    CodexBridgeApp(controller: controller, initialDarkMode: false),
  );
  await tester.pumpAndSettle();
}

class ClosingPreviewController extends PreviewController {
  final closed = <String>{};
  @override
  List<ProjectRuntime> get conversations => super.conversations
      .where((runtime) => !closed.contains(runtime.runtimeId))
      .toList();
  @override
  ProjectRuntime? runtime(String id) =>
      closed.contains(id) ? null : super.runtime(id);
  @override
  Future<void> closeConversation(String id) async {
    closed.add(id);
    notifyListeners();
  }
}

void main() {
  for (final percent in [null, 0, 5, 20, 73, 100]) {
    testWidgets('only show reported weekly remaining percentage $percent', (
      tester,
    ) async {
      final controller = PreviewController(weeklyRemaining: percent);
      await openWorkspace(tester, const Size(1280, 900), controller);
      final gauge = find.byKey(const Key('weekly-limit-gauge'));
      if (percent == null) {
        expect(gauge, findsNothing);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsNothing,
        );
        return;
      }
      expect(
        find.descendant(of: gauge, matching: find.text('Quota')),
        findsOneWidget,
      );
      final ring = find.descendant(
        of: gauge,
        matching: find.byType(CircularProgressIndicator),
      );
      expect(
        tester.widget<CircularProgressIndicator>(ring).value,
        percent / 100,
      );
      expect(tester.getSize(ring), const Size.square(28));
      expect(
        find.descendant(of: gauge, matching: find.textContaining('$percent')),
        findsOneWidget,
      );
      final message = tester.widget<Tooltip>(gauge).message!;
      final l10n = MaterialLocalizations.of(tester.element(gauge));
      final reset = controller.weeklyLimit('preview')!.resetsAt;
      expect(message, contains(l10n.formatShortDate(reset)));
      expect(
        message,
        contains(l10n.formatTimeOfDay(TimeOfDay.fromDateTime(reset))),
      );
      expect(message, contains('Quota hebdomadaire restant'));
      expect(message, isNot(contains('tokens')));
      expect(message, contains('Réinitialisation'));
      if (percent == 73) {
        final original = tester.widget<CircularProgressIndicator>(ring).color;
        await controller.saveWeeklyReserve('preview', 73);
        await tester.pumpAndSettle();
        expect(
          tester.widget<CircularProgressIndicator>(ring).color,
          isNot(original),
        );
        expect(
          tester.widget<Tooltip>(gauge).message,
          contains('Réserve hebdomadaire'),
        );
      }
    });
  }

  for (final width in [600.0, 768.0, 1280.0]) {
    testWidgets('navigation bar follows the selected conversation at $width', (
      tester,
    ) async {
      await openWorkspace(tester, Size(width, 900), PreviewController());
      expect(find.byType(AppBar), findsOneWidget);
      final bar = tester.getRect(find.byType(AppBar));
      final gauge = find.byKey(const Key('weekly-limit-gauge'));
      if (width == 600) {
        expect(gauge, findsNothing);
      } else {
        expect(gauge, findsOneWidget);
        expect(tester.getCenter(gauge).dy, closeTo(bar.center.dy, 1));
        final indicator = find.descendant(
          of: gauge,
          matching: find.byType(CircularProgressIndicator),
        );
        expect(tester.widget<CircularProgressIndicator>(indicator).value, .73);
        final message = tester.widget<Tooltip>(gauge).message!;
        expect(message, contains('Quota hebdomadaire restant'));
        await tester.tap(gauge);
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
      }
      for (final key in [
        'conversation-heading',
        'conversation-project-model',
        'conversation-detail-menu',
      ]) {
        expect(bar.contains(tester.getCenter(find.byKey(Key(key)))), isTrue);
      }
      expect(
        tester.getRect(find.byType(ProjectPage)).top,
        closeTo(bar.bottom, 1),
      );
      if (width < 1100) {
        await tester.tap(find.byTooltip('Afficher les conversations'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(secondCard));
      await tester.pumpAndSettle();
      expect(gauge, width == 600 ? findsNothing : findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('conversation-heading'))).data,
        'Notifications en direct',
      );
      await tester.tap(find.byKey(const Key('conversation-detail-menu')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('archive-conversation-preview::two')),
        findsOneWidget,
      );
    });
  }

  testWidgets(
    'desktop selects conversations in place and preserves separate drafts',
    (tester) async {
      await openWorkspace(tester, const Size(1280, 900), PreviewController());
      expect(
        find.byKey(const Key('desktop-conversation-sidebar')),
        findsOneWidget,
      );
      expect(
        tester.widget<ProjectPage>(find.byType(ProjectPage)).projectId,
        'preview::one',
      );
      expect(
        find.bySemanticsLabel('Codex Bridge by Connectiva'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const Key('prompt-text-input')),
        'Brouillon conservé',
      );
      await tester.tap(find.byKey(secondCard));
      await tester.pumpAndSettle();
      expect(
        tester.widget<ProjectPage>(find.byType(ProjectPage)).projectId,
        'preview::two',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('prompt-text-input')))
            .controller!
            .text,
        isEmpty,
      );
      await tester.tap(find.byKey(firstCard));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('prompt-text-input')))
            .controller!
            .text,
        'Brouillon conservé',
      );
      expect(
        Navigator.of(tester.element(find.byType(DashboardPage))).canPop(),
        isFalse,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'tablet menu opens and dismisses without losing the conversation draft',
    (tester) async {
      await openWorkspace(tester, const Size(768, 1024), PreviewController());
      expect(
        find.byKey(const Key('desktop-conversation-sidebar')),
        findsNothing,
      );
      expect(find.byType(Drawer), findsNothing);
      await tester.enterText(
        find.byKey(const Key('prompt-text-input')),
        'Texte tablette',
      );
      await tester.tap(find.byTooltip('Afficher les conversations'));
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsOneWidget);
      await tester.tap(find.byTooltip('Masquer les conversations'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('prompt-text-input')))
            .controller!
            .text,
        'Texte tablette',
      );
      await tester.tap(find.byTooltip('Afficher les conversations'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(secondCard));
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsNothing);
      expect(
        tester.widget<ProjectPage>(find.byType(ProjectPage)).projectId,
        'preview::two',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'resizing between desktop, tablet and mobile keeps the active draft',
    (tester) async {
      await openWorkspace(tester, const Size(1280, 900), PreviewController());
      await tester.enterText(
        find.byKey(const Key('prompt-text-input')),
        'Ne pas perdre ce texte',
      );
      for (final size in [
        const Size(768, 1024),
        const Size(390, 844),
        const Size(1280, 900),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('prompt-text-input')))
              .controller!
              .text,
          'Ne pas perdre ce texte',
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'mobile returns to the list and restores the conversation draft',
    (tester) async {
      await openWorkspace(tester, const Size(390, 844), PreviewController());
      expect(find.byType(ProjectPage), findsNothing);
      await tester.ensureVisible(find.byKey(secondCard));
      await tester.tap(find.byKey(secondCard));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('prompt-text-input')),
        'Brouillon mobile',
      );
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(ProjectPage), findsNothing);
      await tester.tap(find.byKey(secondCard));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('prompt-text-input')))
            .controller!
            .text,
        'Brouillon mobile',
      );
    },
  );

  testWidgets(
    'closing the desktop conversation selects the next one without popping the workspace',
    (tester) async {
      await openWorkspace(
        tester,
        const Size(1280, 900),
        ClosingPreviewController(),
      );
      await tester.tap(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byTooltip('Actions de la conversation'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fermer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('FERMER'));
      await tester.pumpAndSettle();
      expect(find.byType(DashboardPage), findsOneWidget);
      expect(find.byKey(firstCard), findsNothing);
      expect(
        tester.widget<ProjectPage>(find.byType(ProjectPage)).projectId,
        'preview::two',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
