import 'dart:ui' show PointerDeviceKind;

import 'package:codex_bridge/app.dart';
import 'package:codex_bridge/bridge_api.dart';
import 'package:codex_bridge/design_preview.dart';
import 'package:codex_bridge/design/bridge_theme.dart';
import 'package:codex_bridge/models.dart';
import 'package:codex_bridge/project_page.dart';
import 'package:codex_bridge/project_folders.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> showBridge(
  WidgetTester tester,
  PreviewController controller, {
  double width = 1280,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    CodexBridgeApp(controller: controller, initialDarkMode: false),
  );
  await tester.pumpAndSettle();
}

class FailingArchiveController extends PreviewController {
  @override
  Future<void> setConversationArchived(
    String id,
    bool archived, {
    bool removeFavorite = false,
  }) async => throw const BridgeApiException('Archive unavailable');
}

class FailingSendController extends PreviewController {
  @override
  Future<void> sendPrompt(
    String id,
    String text, {
    List<PromptImage> images = const [],
  }) async => throw const BridgeApiException('Send unavailable');
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<void> selectArchive(
    WidgetTester tester, {
    bool archived = false,
  }) async {
    final menu = find.byKey(const Key('conversation-menu-preview::one'));
    final action = find.byKey(const Key('archive-conversation-preview::one'));
    await tester.ensureVisible(menu);
    expect(action, findsNothing);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: action,
        matching: find.text(archived ? 'Désarchiver' : 'Archiver'),
      ),
      findsOneWidget,
    );
    await tester.tap(action);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'hover previews the star only, clicking saves without opening a different card',
    (tester) async {
      final controller = PreviewController();
      await showBridge(tester, controller);
      const id = 'preview::three';
      final icon = find.byKey(const Key('conversation-favorite-button-$id'));
      final star = find.byKey(const Key('favorite-star-$id'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      for (final favorite in [true, false]) {
        final position = tester.getCenter(icon);
        final before = controller.conversations
            .map((item) => item.runtimeId)
            .toList();
        await mouse.moveTo(position);
        await tester.pumpAndSettle();
        expect(star, favorite ? findsOneWidget : findsNothing);
        expect(controller.runtime(id)!.favorite, !favorite);
        expect(controller.conversations.map((item) => item.runtimeId), before);
        await mouse.moveTo(Offset.zero);
        await tester.pumpAndSettle();
        expect(star, favorite ? findsNothing : findsOneWidget);
        await mouse.moveTo(position);
        await tester.pumpAndSettle();
        await mouse.down(position);
        await mouse.up();
        await tester.pumpAndSettle();
        expect(controller.runtime(id)!.favorite, favorite);
        expect(star, favorite ? findsOneWidget : findsNothing);
        expect(
          find.byIcon(Icons.star_rounded),
          favorite ? findsOneWidget : findsNothing,
        );
        expect(
          tester.widget<ProjectPage>(find.byType(ProjectPage)).projectId,
          'preview::one',
        );
        await mouse.moveTo(Offset.zero);
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'tapping the icon toggles favorites on mobile without navigating',
    (tester) async {
      final controller = PreviewController();
      await showBridge(tester, controller, width: 390);
      final icon = find.byKey(
        const Key('conversation-favorite-button-preview::one'),
      );
      expect(tester.getSize(icon).shortestSide, greaterThanOrEqualTo(44));
      final card = find.ancestor(of: icon, matching: find.byType(Card));
      final original = tester.widget<Card>(card);
      for (final value in [true, false]) {
        await tester.tap(icon);
        await tester.pumpAndSettle();
        expect(controller.runtime('preview::one')!.favorite, value);
        final updated = tester.widget<Card>(card);
        expect(updated.color, original.color);
        expect(updated.shape == original.shape, !value);
        expect(find.byKey(const Key('conversation-search')), findsOneWidget);
      }
    },
  );

  testWidgets(
    'offline favorite stays in Favorites and preserves the open conversation',
    (tester) async {
      final controller = PreviewController();
      controller.runtime('preview::three')!.connected = false;
      await showBridge(tester, controller);
      const id = 'preview::three';
      final menu = find.byKey(const Key('conversation-menu-$id'));
      final star = find.byKey(const Key('favorite-star-$id'));
      expect(controller.conversations.last.runtimeId, id);
      for (final favorite in [true, false]) {
        await tester.ensureVisible(menu);
        expect(
          tester.widget<IconButton>(menu).tooltip,
          'Actions de la conversation',
        );
        await tester.tap(menu);
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(favorite ? 'Ajouter aux favoris' : 'Retirer des favoris'),
        );
        await tester.pumpAndSettle();
        expect(star, favorite ? findsOneWidget : findsNothing);
        if (favorite) {
          expect(tester.widget<Icon>(star).icon, Icons.star_rounded);
        }
        final order = controller.conversations;
        expect((favorite ? order.first : order.last).runtimeId, id);
        expect(find.text('Favoris'), favorite ? findsOneWidget : findsNothing);
        if (favorite) {
          expect(
            tester.getTopLeft(star).dy,
            lessThan(
              tester
                  .getTopLeft(find.byKey(const Key('active-conversations-add')))
                  .dy,
            ),
          );
        }
        expect(
          tester.widget<ProjectPage>(find.byType(ProjectPage)).projectId,
          'preview::one',
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'favorites keep active then offline threads above the ordinary sections',
    (tester) async {
      final controller = PreviewController();
      controller.runtime('preview::one')!.favorite = true;
      controller.applyHistoryForTesting(PreviewController.connection, [
        StoredThread(
          'recent',
          'Recent',
          '/workspace/app',
          'App',
          DateTime.utc(2026, 6),
        ),
        StoredThread(
          'older',
          'Older',
          '/workspace/app',
          'App',
          DateTime.utc(2026, 5),
          favorite: true,
        ),
        StoredThread(
          'oldest',
          'Oldest',
          '/workspace/app',
          'App',
          DateTime.utc(2026, 4),
          favorite: true,
        ),
      ]);
      await showBridge(tester, controller);
      expect(controller.conversations.map((item) => item.sessionId), [
        'one',
        'older',
        'oldest',
        'two',
        'three',
        'recent',
      ]);
      expect(find.text('Favoris'), findsOneWidget);
      expect(find.byKey(const Key('active-conversations-add')), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('bridge-conversations-count')))
            .data,
        '3',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('bridge-inactive-count')))
            .data,
        '3',
      );
      await tester.enterText(
        find.byKey(const Key('conversation-search')),
        'older',
      );
      await tester.pumpAndSettle();
      expect(find.text('Favoris'), findsOneWidget);
      expect(find.text('Conversations inactives'), findsOneWidget);
      expect(find.byKey(const Key('active-conversations-add')), findsNothing);
    },
  );

  testWidgets(
    'opening and dismissing another card menu leaves the current conversation intact',
    (tester) async {
      final controller = PreviewController();
      await showBridge(tester, controller);
      final current = tester
          .widget<ProjectPage>(find.byType(ProjectPage))
          .projectId;
      expect(current, 'preview::one');
      final menu = find.byKey(const Key('conversation-menu-preview::two'));
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.text('Archiver'), findsOneWidget);
      expect(
        tester.widget<ProjectPage>(find.byType(ProjectPage)).projectId,
        current,
      );
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      expect(find.text('Archiver'), findsNothing);
      expect(controller.runtime('preview::two')!.archived, isFalse);
      expect(
        tester.widget<ProjectPage>(find.byType(ProjectPage)).projectId,
        current,
      );
    },
  );

  testWidgets(
    'compact bridge summary and creation action share the list header',
    (tester) async {
      final font = FontLoader('Nunito')
        ..addFont(rootBundle.load('assets/fonts/NunitoSans.ttf'));
      await font.load();
      final controller = PreviewController();
      for (var i = controller.conversations.length; i < 34; i++) {
        await controller.createConversation(
          'preview',
          '/workspace/app',
          name: 'Test $i',
        );
      }
      await showBridge(tester, controller, width: 390);
      final conversations = find.text('Conversations actives');
      final inactive = find.text('Conversations inactives');
      final archived = find.text('Conversations archivées');
      expect(conversations, findsOneWidget);
      final pending = find.text('Actions requises');
      final status = find.text('Statut du bridge');
      final value = find.text('Disponible');
      final create = find.byKey(const Key('new-conversation-button'));
      final search = find.byKey(const Key('conversation-search'));
      expect(
        find.text('Détectées dans IntelliJ et les consoles'),
        findsNothing,
      );
      expect(find.text(PreviewController.connection.name), findsNothing);
      final count = find.byKey(const Key('bridge-conversations-count'));
      final actions = find.byKey(const Key('bridge-actions-count'));
      expect(tester.widget<Text>(count).data, '34');
      expect(tester.widget<Text>(actions).data, '0');
      double firstDigitLeft(Finder finder) {
        final paragraph = tester.renderObject<RenderParagraph>(finder);
        final digit = paragraph
            .getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 1),
            )
            .first;
        return tester.getTopLeft(finder).dx + digit.left;
      }

      expect(firstDigitLeft(count), closeTo(firstDigitLeft(actions), .1));
      expect(
        tester.getCenter(count).dy,
        closeTo(tester.getCenter(conversations).dy, 1),
      );
      expect(
        tester.getCenter(actions).dy,
        closeTo(tester.getCenter(pending).dy, 1),
      );
      expect(
        tester.getRect(actions).left,
        greaterThan(tester.getRect(pending).right),
      );
      expect(find.text('Nouvelle conversation'), findsNothing);
      expect(find.byTooltip('Nouvelle conversation'), findsOneWidget);
      expect(tester.widget<IconButton>(create).onPressed, isNotNull);
      expect(
        tester.getCenter(conversations).dy,
        lessThan(tester.getCenter(pending).dy),
      );
      expect(
        tester.getCenter(status).dy,
        lessThan(tester.getCenter(conversations).dy),
      );
      final pulse = find.byKey(const Key('bridge-status-pulse'));
      expect(tester.getSize(pulse), const Size.square(19));
      expect(
        tester.getCenter(pulse).dx,
        tester.getCenter(find.byIcon(Icons.forum_outlined)).dx,
      );
      expect(
        tester.getCenter(pulse).dy,
        closeTo(tester.getCenter(status).dy, 1),
      );
      expect(
        tester.getCenter(value).dy,
        closeTo(tester.getCenter(status).dy, 1),
      );
      expect(
        tester.getRect(value).left,
        greaterThan(tester.getRect(status).right),
      );
      expect(
        tester.getTopLeft(conversations).dx,
        tester.getTopLeft(pending).dx,
      );
      expect(tester.getTopLeft(conversations).dx, tester.getTopLeft(status).dx);
      expect(
        tester.getRect(create).left,
        greaterThan(tester.getRect(count).right),
      );
      final refresh = find.byTooltip('Actualiser');
      expect(tester.getCenter(create).dx, tester.getCenter(refresh).dx);
      expect(
        tester.getRect(create).top,
        greaterThan(tester.getRect(refresh).bottom),
      );
      expect(tester.getSize(create).shortestSide, greaterThanOrEqualTo(44));
      for (final key in ['inactive', 'archived']) {
        final value = find.byKey(Key('bridge-$key-count'));
        expect(tester.widget<Text>(value).data, '0');
        expect(firstDigitLeft(count), closeTo(firstDigitLeft(value), .1));
      }
      expect(
        tester.getRect(search).top,
        greaterThan(tester.getRect(status).bottom),
      );
      void checkRowSpacing() {
        final firstGap =
            tester.getRect(conversations).top - tester.getRect(status).bottom;
        final secondGap =
            tester.getRect(inactive).top - tester.getRect(conversations).bottom;
        expect(
          tester.getRect(pending).top - tester.getRect(archived).bottom,
          closeTo(secondGap, 1),
        );
        expect(firstGap, greaterThanOrEqualTo(6));
        expect(secondGap, closeTo(firstGap, 1));
      }

      checkRowSpacing();
      final card = find.byKey(
        Key('conversation-card-${controller.conversations.first.runtimeId}'),
      );
      expect(
        tester.getRect(card).top - tester.getRect(search).bottom,
        inInclusiveRange(8, 16),
      );
      await tester.binding.setSurfaceSize(const Size(320, 800));
      await tester.pumpAndSettle();
      expect(firstDigitLeft(count), closeTo(firstDigitLeft(actions), .1));
      checkRowSpacing();
      expect(find.text('Rechercher…'), findsOneWidget);
    },
  );

  for (final width in [1280.0, 768.0, 390.0]) {
    testWidgets('only mobile scrolls the bridge and search at width $width', (
      tester,
    ) async {
      final controller = PreviewController();
      for (var i = 0; i < 15; i++) {
        await controller.createConversation(
          'preview',
          '/workspace/app',
          name: 'Test $i',
        );
      }
      await showBridge(tester, controller, width: width);
      if (width == 768) {
        await tester.tap(find.byIcon(Icons.menu_rounded));
        await tester.pumpAndSettle();
      }
      final controls = [
        find.byKey(const Key('bridge-conversations-count')),
        find.byKey(const Key('conversation-search')),
        find.byKey(const Key('archived-conversations-toggle')),
      ];
      final bridge = find.byKey(const Key('bridge-status-card'));
      final refresh = find.descendant(
        of: bridge,
        matching: find.byIcon(Icons.refresh_rounded),
      );
      final create = find.byKey(const Key('new-conversation-button'));
      expect(
        (tester.getCenter(refresh).dy + tester.getCenter(create).dy) / 2,
        closeTo(tester.getCenter(bridge).dy, 0.1),
      );
      final before = controls.map(tester.getTopLeft).toList();
      final card = find.byKey(
        Key('conversation-card-${controller.conversations.first.runtimeId}'),
      );
      final top = tester.getTopLeft(card).dy;
      await tester.drag(card, const Offset(0, -85));
      await tester.pumpAndSettle();
      final delta = top - tester.getTopLeft(card).dy;
      expect(delta, greaterThan(40));
      for (final (i, control) in controls.indexed) {
        expect(
          before[i].dy - tester.getTopLeft(control).dy,
          closeTo(width < 600 ? delta : 0, 0.1),
        );
      }
    });
  }

  testWidgets(
    'search filters titles and projects without changing the open draft or totals',
    (tester) async {
      await showBridge(tester, PreviewController());
      final search = find.byKey(const Key('conversation-search'));
      final prompt = find.byKey(const Key('prompt-text-input'));
      final current = tester
          .widget<ProjectPage>(find.byType(ProjectPage))
          .projectId;
      await tester.enterText(prompt, 'Brouillon');
      for (final (query, expected) in [
        ('  PREPARER  docu ', 'three'),
        ('direct /workspace/api', 'two'),
        ('mobile', 'one'),
        ('inconnu', ''),
      ]) {
        await tester.enterText(search, query);
        await tester.pumpAndSettle();
        for (final id in ['one', 'two', 'three']) {
          expect(
            find.byKey(Key('conversation-card-preview::$id')),
            id == expected ? findsOneWidget : findsNothing,
          );
        }
        expect(
          tester.widget<ProjectPage>(find.byType(ProjectPage)).projectId,
          current,
        );
        expect(tester.widget<TextField>(prompt).controller!.text, 'Brouillon');
        expect(
          tester
              .widget<Text>(find.byKey(const Key('bridge-conversations-count')))
              .data,
          '3',
        );
      }
      expect(find.text('Aucune conversation trouvée.'), findsOneWidget);
      await tester.tap(find.byTooltip('Effacer la recherche'));
      await tester.pumpAndSettle();
      expect(find.text('Aucune conversation trouvée.'), findsNothing);
      expect(
        find.byKey(const Key('conversation-card-preview::two')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('conversation-card-preview::three')),
        findsOneWidget,
      );
    },
  );

  testWidgets('empty archives remain accessible from the search field', (
    tester,
  ) async {
    await showBridge(tester, PreviewController(), width: 390);
    final archive = find.descendant(
      of: find.byKey(const Key('conversation-search')),
      matching: find.byKey(const Key('archived-conversations-toggle')),
    );
    expect(tester.widget<IconButton>(archive).isSelected, isFalse);
    await tester.tap(archive);
    await tester.pumpAndSettle();
    expect(find.text('Aucune conversation archivée.'), findsOneWidget);
    expect(tester.widget<IconButton>(archive).isSelected, isTrue);
    await tester.tap(archive);
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(archive).isSelected, isFalse);
    expect(
      find.byKey(const Key('conversation-card-preview::one')),
      findsOneWidget,
    );
  });

  testWidgets('search applies to the current archive view on mobile', (
    tester,
  ) async {
    final controller = PreviewController();
    controller.runtime('preview::two')!.archived = true;
    await showBridge(tester, controller, width: 390);
    await tester.enterText(
      find.byKey(const Key('conversation-search')),
      'notifications',
    );
    await tester.pumpAndSettle();
    expect(find.text('Aucune conversation trouvée.'), findsOneWidget);
    final archive = find.byKey(const Key('archived-conversations-toggle'));
    expect(find.byTooltip('Afficher les archives'), findsOneWidget);
    expect(
      tester.getCenter(archive).dy,
      closeTo(
        tester.getCenter(find.byKey(const Key('conversation-search'))).dy,
        1,
      ),
    );
    expect(tester.getSize(archive).shortestSide, greaterThanOrEqualTo(44));
    await tester.tap(archive);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Quitter les archives'), findsOneWidget);
    expect(find.text('Archives'), findsOneWidget);
    expect(tester.widget<IconButton>(archive).isSelected, isTrue);
    expect(
      find.byKey(const Key('conversation-card-preview::two')),
      findsOneWidget,
    );
    expect(find.text('Aucune conversation trouvée.'), findsNothing);
    expect(find.text('notifications'), findsOneWidget);
  });

  for (final width in [390.0, 1280.0]) {
    testWidgets('sending from archives keeps the conversation open at $width', (
      tester,
    ) async {
      final controller = PreviewController();
      final item = controller.runtime('preview::two')!
        ..archived = true
        ..canPrompt = false
        ..connected = false;
      await showBridge(tester, controller, width: width);
      final archives = find.byKey(const Key('archived-conversations-toggle'));
      await tester.tap(archives);
      await tester.pumpAndSettle();
      if (width < 600) {
        await tester.tap(
          find.byKey(const Key('conversation-card-preview::two')),
        );
        await tester.pumpAndSettle();
      }
      final input = find.byKey(const Key('prompt-text-input'));
      expect(find.text('Bridge hors ligne'), findsNothing);
      expect(tester.widget<TextField>(input).enabled, isTrue);
      await tester.enterText(input, 'Reprendre');
      await tester.pumpAndSettle();
      expect(item.archived, isTrue);
      await tester.tap(find.byTooltip('Envoyer'));
      await tester.pumpAndSettle();
      expect(item.archived, isFalse);
      expect(
        tester.widget<ProjectPage>(find.byType(ProjectPage)).projectId,
        item.runtimeId,
      );
      expect(tester.widget<TextField>(input).controller!.text, isEmpty);
      if (width < 600) {
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
      }
      expect(tester.widget<IconButton>(archives).isSelected, isFalse);
      expect(
        find.byKey(const Key('conversation-card-preview::two')),
        findsOneWidget,
      );
    });
  }

  testWidgets('a failed send preserves the archived conversation and draft', (
    tester,
  ) async {
    final controller = FailingSendController();
    final item = controller.runtime('preview::two')!..archived = true;
    await showBridge(tester, controller);
    final archives = find.byKey(const Key('archived-conversations-toggle'));
    await tester.tap(archives);
    await tester.pumpAndSettle();
    final input = find.byKey(const Key('prompt-text-input'));
    await tester.enterText(input, 'Reprendre');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Envoyer'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Send unavailable'), findsOneWidget);
    expect(item.archived, isTrue);
    expect(tester.widget<IconButton>(archives).isSelected, isTrue);
    expect(tester.widget<TextField>(input).controller!.text, 'Reprendre');
  });

  testWidgets(
    'archiving a favorite requires confirmation from the card and the detail menu',
    (tester) async {
      final controller = PreviewController();
      final item = controller.runtime('preview::one')!..favorite = true;
      await showBridge(tester, controller);
      await selectArchive(tester);
      expect(find.text('Archiver ce favori ?'), findsOneWidget);
      expect(item.favorite, isTrue);
      expect(item.archived, isFalse);
      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();
      expect(item.favorite, isTrue);
      expect(item.archived, isFalse);
      await tester.tap(find.byKey(const Key('conversation-detail-menu')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('archive-conversation-preview::one')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Cette conversation sera retirée de vos favoris si vous l’archivez.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('confirm-archive-favorite')));
      await tester.pumpAndSettle();
      expect(item.favorite, isFalse);
      expect(item.archived, isTrue);
    },
  );

  testWidgets(
    'archive toggle replaces the list and unarchive restores its membership',
    (tester) async {
      final controller = PreviewController();
      await showBridge(tester, controller);
      await selectArchive(tester);
      expect(
        find.byKey(const Key('conversation-card-preview::one')),
        findsNothing,
      );
      expect(controller.runtime('preview::one')!.archived, isTrue);
      await tester.ensureVisible(
        find.byKey(const Key('archived-conversations-toggle')),
      );
      await tester.tap(find.byKey(const Key('archived-conversations-toggle')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('conversation-card-preview::one')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('conversation-card-preview::two')),
        findsNothing,
      );
      final composer = tester.widget<PromptComposer>(
        find.byType(PromptComposer),
      );
      expect(composer.enabled, isTrue);
      await selectArchive(tester, archived: true);
      expect(find.text('Aucune conversation archivée.'), findsOneWidget);
      expect(find.byType(ProjectPage), findsNothing);
      await tester.tap(find.byKey(const Key('archived-conversations-toggle')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('conversation-card-preview::one')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'creation validates its directory and opens the new conversation',
    (tester) async {
      final controller = PreviewController();
      await showBridge(tester, controller, width: 390);
      await tester.tap(find.byKey(const Key('new-conversation-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('create-conversation-submit')));
      await tester.pumpAndSettle();
      expect(find.text('Le dossier du projet est requis.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('new-conversation-directory')),
        '/workspace/new-project',
      );
      await tester.enterText(
        find.byKey(const Key('new-conversation-name')),
        'Nouvelle tâche',
      );
      await tester.tap(find.byKey(const Key('create-conversation-submit')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<ProjectPage>(find.byType(ProjectPage)).projectId,
        'preview::created-1',
      );
      expect(find.text('Nouvelle tâche'), findsOneWidget);
      expect(controller.conversations.length, 4);
      expect(controller.runtime('preview::created-1')!.turnInProgress, isFalse);
    },
  );

  testWidgets(
    'project search by path or name, including folders without threads',
    (tester) async {
      final controller = PreviewController();
      await showBridge(tester, controller);
      await tester.tap(find.byKey(const Key('new-conversation-button')));
      await tester.pumpAndSettle();
      final menu = find.byKey(const Key('new-conversation-project'));
      final search = find.descendant(
        of: menu,
        matching: find.byType(TextField),
      );
      await tester.enterText(search, 'zZZmissing');
      await tester.pumpAndSettle();
      expect(find.text('Aucun projet trouvé').hitTestable(), findsOneWidget);
      await tester.enterText(search, 'WORKSPACE/des');
      await tester.pumpAndSettle();
      expect(find.text('/workspace/app').hitTestable(), findsNothing);
      await tester.tap(find.text('/workspace/design').hitTestable());
      await tester.pumpAndSettle();
      final folder = find.byKey(const Key('new-conversation-directory'));
      String value() => tester.widget<TextFormField>(folder).controller!.text;
      expect(value(), '/workspace/design');
      await tester.enterText(search, 'mobile');
      await tester.pumpAndSettle();
      expect(value(), isEmpty);
      await tester.tap(find.text('/workspace/app').hitTestable());
      await tester.pumpAndSettle();
      expect(value(), '/workspace/app');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('browse host directories and pick one without a project', (
    tester,
  ) async {
    final controller = PreviewController();
    await showBridge(tester, controller, width: 390);
    await tester.tap(find.byKey(const Key('new-conversation-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('browse-project-directory')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('folder-filter')), 'HoMe');
    await tester.pumpAndSettle();
    expect(find.text('personal'), findsNothing);
    await tester.tap(find.text('home'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('sandbox'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choisir ce dossier'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(
            find.byKey(const Key('new-conversation-directory')),
          )
          .controller!
          .text,
      '/home/sandbox',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('roots can be removed or added through the browser', (
    tester,
  ) async {
    final controller = PreviewController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectRootPreferences(
            controller: controller,
            connectionId: 'preview',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Retirer de la liste').last);
    await tester.pumpAndSettle();
    expect(await controller.projectRoots('preview'), ['/workspace']);
    await tester.tap(find.text('Ajouter un dossier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('home'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choisir ce dossier'));
    await tester.pumpAndSettle();
    expect(await controller.projectRoots('preview'), ['/workspace', '/home']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('custom delay, manual run and never survive reopening settings', (
    tester,
  ) async {
    final controller = PreviewController();
    addTearDown(controller.dispose);
    Future<void> open() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ArchivePreferences(
              key: UniqueKey(),
              controller: controller,
              connectionId: 'preview',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await open();
    final delay = find.byKey(const Key('archive-delay'));
    final save = find.byKey(const Key('archive-save'));
    final run = find.byKey(const Key('archive-run'));
    expect(tester.widget<TextField>(delay).controller!.text, '14');
    await tester.enterText(delay, '0');
    await tester.pump();
    expect(find.text('De 1 à 3 650 jours'), findsOneWidget);
    await tester.enterText(delay, '23');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect((await controller.archivePolicy('preview')).days, 23);
    for (final label in ['Manuel', 'Jamais']) {
      await tester.tap(find.byKey(const Key('archive-mode')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      await open();
      if (label == 'Manuel') {
        expect(run, findsOneWidget);
        await tester.tap(run);
        await tester.pumpAndSettle();
        expect(find.textContaining('lors du contrôle'), findsOneWidget);
      } else {
        expect(delay, findsNothing);
        expect(run, findsNothing);
      }
    }
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 1280.0]) {
    testWidgets('creation uses a rounded project menu at width $width', (
      tester,
    ) async {
      final controller = PreviewController();
      await showBridge(tester, controller, width: width);
      await tester.tap(find.byKey(const Key('new-conversation-button')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(CakeIconTitle),
        ),
        findsOneWidget,
      );
      final menu = find.byKey(const Key('new-conversation-project'));
      final dropdown = tester.widget<DropdownMenu<String>>(menu);
      final menuShape =
          dropdown.menuStyle!.shape!.resolve({}) as RoundedRectangleBorder;
      expect(menuShape.borderRadius, BorderRadius.circular(14));
      final rowShape = dropdown.dropdownMenuEntries.first.style!.shape!.resolve(
        {WidgetState.hovered},
      ) as RoundedRectangleBorder;
      expect(rowShape.borderRadius, BorderRadius.circular(9));
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('/workspace/app').hitTestable());
      await tester.pumpAndSettle();
      final field = find.byKey(const Key('new-conversation-directory'));
      final input = tester.widget<TextField>(
        find.descendant(of: field, matching: find.byType(TextField)),
      );
      expect(input.controller!.text, '/workspace/app');
      await tester.enterText(field, '/workspace/custom');
      await tester.pumpAndSettle();
      expect(dropdown.controller!.text, isEmpty);
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byTooltip('Fermer'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  final selectConversation = find.byKey(
    const Key('existing-conversation-selector'),
  );
  final directory = find.byKey(const Key('new-conversation-directory'));
  final name = find.byKey(const Key('new-conversation-name'));
  final submit = find.byKey(const Key('create-conversation-submit'));

  Future<void> selectExisting(WidgetTester tester, String title) async {
    await tester.tap(selectConversation);
    await tester.pumpAndSettle();
    final option = find
        .descendant(of: find.byType(MenuItemButton), matching: find.text(title))
        .hitTestable();
    await tester.tap(option);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a project can open an existing thread without creating or renaming one',
    (tester) async {
      final controller = PreviewController();
      final current = controller.runtime('preview::two')!;
      controller.runtime('preview::three')!
        ..projectDirectory = current.projectDirectory
        ..archived = true;
      await showBridge(tester, controller, width: 390);
      await tester.tap(find.byKey(const Key('new-conversation-button')));
      await tester.pumpAndSettle();
      expect(selectConversation, findsNothing);
      await tester.tap(find.byKey(const Key('new-conversation-project')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('/workspace/api').hitTestable());
      await tester.pumpAndSettle();
      final choices = tester
          .widget<DropdownMenu<String>>(selectConversation)
          .dropdownMenuEntries;
      expect(choices.map((e) => e.value), ['', current.runtimeId]);
      await tester.enterText(name, 'Other name');
      await selectExisting(tester, current.displayName);
      expect(name, findsNothing);
      expect(
        find.descendant(
          of: submit,
          matching: find.text('Ouvrir la conversation'),
        ),
        findsOneWidget,
      );
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(
        tester.widget<ProjectPage>(find.byType(ProjectPage)).projectId,
        current.runtimeId,
      );
      expect(controller.conversations, hasLength(3));
      expect(current.displayName, 'Notifications en direct');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'changing folders resets selection and keeps the optional new name',
    (tester) async {
      final controller = PreviewController();
      await showBridge(tester, controller);
      await tester.tap(find.byKey(const Key('new-conversation-button')));
      await tester.pumpAndSettle();
      await tester.enterText(directory, '/workspace/app/');
      await tester.pumpAndSettle();
      await tester.enterText(name, 'Saved name');
      final title = controller.runtime('preview::one')!.displayName;
      await selectExisting(tester, title);
      await selectExisting(tester, 'Nouvelle conversation');
      expect(find.text('Saved name'), findsOneWidget);
      await selectExisting(tester, title);
      await tester.enterText(directory, '/workspace/api');
      await tester.pumpAndSettle();
      expect(find.text('Créer la conversation'), findsOneWidget);
      expect(find.text('Saved name'), findsOneWidget);
      expect(
        tester
            .widget<DropdownMenu<String>>(selectConversation)
            .initialSelection,
        '',
      );
      await tester.enterText(directory, '/workspace/other');
      await tester.pumpAndSettle();
      expect(selectConversation, findsNothing);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      final created = controller.runtime('preview::created-1')!;
      expect(created.projectDirectory, '/workspace/other');
      expect(created.displayName, 'Saved name');
    },
  );

  testWidgets('a stale choice never silently creates a new conversation', (
    tester,
  ) async {
    final controller = PreviewController();
    await showBridge(tester, controller);
    await tester.tap(find.byKey(const Key('new-conversation-button')));
    await tester.pumpAndSettle();
    await tester.enterText(directory, '/workspace/app');
    await tester.pumpAndSettle();
    final item = controller.runtime('preview::one')!;
    await selectExisting(tester, item.displayName);
    item.archived = true;
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.text('Conversation indisponible'), findsOneWidget);
    expect(controller.conversations, hasLength(3));
    expect(item.archived, isTrue);
    expect(selectConversation, findsNothing);
  });

  testWidgets(
    'failed archive keeps the conversation visible and shows the error',
    (tester) async {
      await showBridge(tester, FailingArchiveController());
      await selectArchive(tester);
      expect(
        find.byKey(const Key('conversation-card-preview::one')),
        findsOneWidget,
      );
      expect(find.text('Archive unavailable'), findsOneWidget);
    },
  );

  testWidgets(
    'drafts survive switching between the active and archived lists',
    (tester) async {
      final controller = PreviewController();
      controller.runtime('preview::three')!.archived = true;
      await showBridge(tester, controller);
      await tester.enterText(
        find.byKey(const Key('prompt-text-input')),
        'Keep this draft',
      );
      await tester.tap(find.byKey(const Key('archived-conversations-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('archived-conversations-toggle')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('prompt-text-input')))
            .controller!
            .text,
        'Keep this draft',
      );
    },
  );

  testWidgets(
    'nested history is searchable but never extends project suggestions',
    (tester) async {
      final controller = PreviewController();
      final now = DateTime.now();
      controller.runtime('preview::one')!.threadId = 'ide';
      controller.applyHistoryForTesting(PreviewController.connection, [
        StoredThread('ide', 'Duplicate', '/workspace/app', 'app', now),
        StoredThread(
          'nested',
          'Nested history',
          '/workspace/app/deep',
          'deep',
          now,
        ),
        StoredThread(
          'more',
          'Previous work',
          '/workspace/app',
          'app',
          now.subtract(const Duration(days: 2)),
        ),
      ]);
      await showBridge(tester, controller);
      final all = controller.conversations;
      expect(all.where((r) => r.threadId == 'ide'), hasLength(1));
      expect(all.last.threadId, 'more');
      expect(all[all.length - 2].threadId, 'nested');
      expect(all.take(3).every((item) => item.connected), isTrue);
      expect(controller.canReopen(all.last), isTrue);
      await tester.tap(find.byKey(const Key('new-conversation-button')));
      await tester.pumpAndSettle();
      final menu = tester.widget<DropdownMenu<String>>(
        find.byKey(const Key('new-conversation-project')),
      );
      expect(
        menu.dropdownMenuEntries.map((e) => e.value),
        isNot(contains('/workspace/app/deep')),
      );
      await tester.enterText(
        find.byKey(const Key('new-conversation-directory')),
        '/workspace/app/deep',
      );
      await tester.pumpAndSettle();
      final selector = tester.widget<DropdownMenu<String>>(
        find.byKey(const Key('existing-conversation-selector')),
      );
      expect(
        selector.dropdownMenuEntries.map((e) => e.label),
        contains('Nested history'),
      );
    },
  );

  testWidgets('indexed archives stay separate and totals ignore filters', (
    tester,
  ) async {
    final controller = PreviewController();
    controller.applyHistoryForTesting(PreviewController.connection, [
      for (final id in ['saved', 'old'])
        StoredThread.fromJson({
          'id': id,
          'name': id,
          'directory': '/workspace/app',
          'project': 'app',
          'updated': 1000,
          'archived': id == 'old',
        }),
    ]);
    await showBridge(tester, controller, width: 390);
    void counts(String active, String inactive, String archived) {
      for (final (id, total) in [
        ('conversations', active),
        ('inactive', inactive),
        ('archived', archived),
      ]) {
        expect(
          tester.widget<Text>(find.byKey(Key('bridge-$id-count'))).data,
          total,
        );
      }
    }

    counts('3', '1', '1');
    await tester.enterText(
      find.byKey(const Key('conversation-search')),
      'saved',
    );
    await tester.pumpAndSettle();
    counts('3', '1', '1');
    await tester.enterText(find.byKey(const Key('conversation-search')), '');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('archived-conversations-toggle')));
    await tester.pumpAndSettle();
    counts('3', '1', '1');
    expect(controller.canReopen(controller.runtime('preview::old')!), isTrue);
    await tester.tap(find.byKey(const Key('conversation-menu-preview::old')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Désarchiver'));
    await tester.pumpAndSettle();
    counts('3', '2', '0');
  });

  testWidgets(
    'inactive threads follow active sessions and reopen only when selected',
    (tester) async {
      final controller = PreviewController();
      controller.applyHistoryForTesting(PreviewController.connection, [
        StoredThread(
          'nested',
          'Nested history',
          '/workspace/app/deep',
          'deep',
          DateTime.now(),
        ),
      ]);
      await showBridge(tester, controller);
      expect(find.text('Conversations actives'), findsNWidgets(2));
      expect(find.text('Conversations inactives'), findsNWidgets(2));
      final add = find.byKey(const Key('active-conversations-add'));
      final title = find.text('Conversations actives').last;
      expect(tester.getCenter(add).dy, closeTo(tester.getCenter(title).dy, 1));
      expect(
        tester.getRect(add).right,
        tester.getRect(find.byKey(const Key('conversation-search'))).right,
      );
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('new-conversation-directory')),
        findsOneWidget,
      );
      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('conversation-search')),
        'history /deep',
      );
      await tester.pumpAndSettle();
      expect(add, findsNothing);
      expect(controller.runtime('preview::nested')!.connected, isFalse);
      await tester.tap(
        find.byKey(const Key('conversation-card-preview::nested')),
      );
      await tester.pumpAndSettle();
      expect(controller.runtime('preview::nested')!.connected, isTrue);
      expect(
        tester.widget<ProjectPage>(find.byType(ProjectPage)).projectId,
        'preview::nested',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'earlier messages are fetched on demand and never notify the live stream',
    (tester) async {
      final controller = PreviewController();
      await showBridge(tester, controller);
      await tester.tap(
        find.byKey(const ValueKey('conversation-card-preview::two')),
      );
      await tester.pumpAndSettle();
      final button = find.text('Afficher les messages précédents');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      final count = controller.runtime('preview::two')!.events.length;
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Afficher les messages précédents'), findsNothing);
      expect(controller.runtime('preview::two')!.events, hasLength(count));
      expect(tester.takeException(), isNull);
    },
  );

  test('snapshot archive status overrides older event backlog', () {
    final controller = PreviewController();
    addTearDown(controller.dispose);
    // ignore: invalid_use_of_visible_for_testing_member
    controller.applySnapshotForTesting(
      PreviewController.connection,
      BrokerSnapshot.fromJson({
        'lastSequence': 20,
        'sessions': [
          {'sessionId': 'one', 'projectName': 'App', 'archived': false},
        ],
        'events': [
          {
            'sequence': 12,
            'sessionId': 'one',
            'kind': 'conversation_archive_changed',
            'data': {'archived': true},
          },
        ],
      }),
    );
    expect(controller.runtime('preview::one')!.archived, isFalse);
  });
}
