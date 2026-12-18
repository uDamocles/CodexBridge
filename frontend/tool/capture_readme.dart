// Run from frontend/: flutter test tool/capture_readme.dart
// Renders the real widgets using only PreviewController's synthetic data.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:codex_bridge/app.dart';
import 'package:codex_bridge/design/bridge_theme.dart';
import 'package:codex_bridge/design_preview.dart';
import 'package:codex_bridge/models.dart';
import 'package:codex_bridge/preferences/preferences_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Capture the public README gallery in French and English', (
    tester,
  ) async {
    // This tool is executed by flutter test, with no platform credentials.
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
    final font = FontLoader('Nunito')
      ..addFont(rootBundle.load('assets/fonts/NunitoSans.ttf'));
    await font.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
    final cupertino = FontLoader('packages/cupertino_icons/CupertinoIcons')
      ..addFont(
        rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
      );
    await cupertino.load();
    // Use the host's monospace font only for this capture process. It is not
    // copied into the application, source archive or screenshot directory.
    if (Platform.isMacOS) {
      await tester.runAsync(() async {
        final bytes = await File('/System/Library/Fonts/Menlo.ttc')
            .readAsBytes();
        final mono = FontLoader('monospace')
          ..addFont(Future.value(ByteData.sublistView(bytes)));
        await mono.load();
      });
    }
    final boundary = GlobalKey();
    PreviewController? controller;
    var generation = 0;
    Future<void> mount(
      String language,
      Size size, {
      bool dark = false,
      PreferenceTab? tab,
    }) async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller?.dispose();
      controller = PreviewController(includeArchive: true)
        ..runtime('preview::one')!.favorite = true;
      final english = language == 'en';
      final at = DateTime.utc(2026, 1, 1, 9, 40);
      for (final runtime in controller!.conversations) {
        runtime.turnStartedAt = null;
        runtime.customName = switch (runtime.sessionId) {
          'archived' => 'Guide PDF',
          'one' =>
            english ? 'Review notifications' : 'Vérifier les notifications',
          'two' =>
            english ? 'Prepare documentation' : 'Préparer la documentation',
          _ => english ? 'Review approvals' : 'Revoir les autorisations',
        };
        runtime.lastActivity = at;
        final events = runtime.events
            .map(
              (event) => BridgeEvent(
                sequence: event.sequence,
                at: at,
                kind: event.kind,
                method: event.method,
                text: event.kind == 'message_delta'
                    ? (english
                          ? 'Live updates work **without Firebase** while the app is open.\n\nReconnection catches up with missed events. [Project documentation](https://example.org/codex-bridge)'
                          : 'Le flux direct fonctionne **sans Firebase** lorsque l’application est ouverte.\n\nLa reconnexion reprend les événements manqués. [Documentation du projet](https://example.org/codex-bridge)')
                    : event.text,
                sessionId: event.sessionId,
                threadId: event.threadId,
                turnId: event.turnId,
                itemId: event.itemId,
                data: event.method == 'turn/plan/updated'
                    ? {
                        'plan': [
                          {
                            'step': english
                                ? 'Check the live connection'
                                : 'Vérifier la connexion directe',
                            'status': 'completed',
                          },
                          {
                            'step': english
                                ? 'Test local notifications'
                                : 'Tester les notifications locales',
                            'status': 'in_progress',
                          },
                          {
                            'step': english
                                ? 'Check reconnection'
                                : 'Contrôler la reconnexion',
                            'status': 'pending',
                          },
                        ],
                      }
                    : event.data,
              ),
            )
            .toList();
        runtime.events
          ..clear()
          ..addAll([
            if (runtime.sessionId == 'one')
              BridgeEvent(
                sequence: 0,
                at: at,
                kind: 'item',
                method: 'item/completed',
                text: '',
                data: {
                  'item': {
                    'id': 'demo-user',
                    'type': 'userMessage',
                    'content': [
                      {
                        'type': 'text',
                        'text': english
                            ? 'Check that notifications work without Firebase while the app is open.'
                            : 'Vérifie que les notifications fonctionnent sans Firebase lorsque l’application est ouverte.',
                      },
                    ],
                  },
                },
              ),
            ...events.where((event) => event.itemId != 'preview-user'),
          ]);
      }
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: CodexBridgeApp(
            key: ValueKey(++generation),
            controller: controller,
            initialLanguage: language,
            initialDarkMode: dark,
            initialPreferencesTab: tab,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => precacheImage(
          const AssetImage(CodexBridgeBrand.iconAsset),
          tester.element(find.byType(CodexBridgeApp)),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> capture(String language, String name) async {
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await render.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final output = File('../docs/screenshots/$language/$name.png');
        await output.parent.create(recursive: true);
        await output.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    Future<void> openConversation(
      String id, {
      bool tablet = false,
      String language = 'fr',
    }) async {
      if (tablet) {
        await tester.tap(
          find.byTooltip(
            language == 'fr'
                ? 'Afficher les conversations'
                : 'Show conversations',
          ),
        );
        await tester.pumpAndSettle();
      }
      final card = find.byKey(Key('conversation-card-preview::$id'));
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.tap(card);
      await tester.pumpAndSettle();
    }

    for (final language in ['fr', 'en']) {
      await mount(language, const Size(1440, 960));
      await openConversation('one');
      final desktopList = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const PageStorageKey('bridge-conversation-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      desktopList.position.jumpTo(0);
      await tester.pumpAndSettle();
      await capture(language, 'desktop-conversation');
      final fullFileButton = find.text(
        language == 'fr' ? 'Fichier complet' : 'Full file',
      );
      await tester.ensureVisible(fullFileButton);
      await tester.tap(fullFileButton);
      await tester.pumpAndSettle();
      await capture(language, 'desktop-file-modal');
      await tester.tap(find.byTooltip(language == 'fr' ? 'Fermer' : 'Close'));
      await tester.pumpAndSettle();

      await mount(language, const Size(768, 1024));
      await openConversation('one', tablet: true, language: language);
      await capture(language, 'tablet-conversation');
      await tester.tap(
        find.byTooltip(
          language == 'fr'
              ? 'Afficher les conversations'
              : 'Show conversations',
        ),
      );
      await tester.pumpAndSettle();
      final tabletList = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const PageStorageKey('bridge-conversation-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      tabletList.position.jumpTo(0);
      await capture(language, 'tablet-conversations-panel');

      await mount(language, const Size(390, 844));
      await capture(language, 'mobile-conversations');
      await tester.tap(find.byKey(const Key('new-conversation-button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('new-conversation-directory')),
        '/workspace/app',
      );
      await tester.enterText(
        find.byKey(const Key('new-conversation-name')),
        language == 'fr'
            ? 'Vérifier les notifications'
            : 'Review notifications',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await capture(language, 'mobile-new-conversation');

      await mount(language, const Size(390, 844), dark: true);
      await openConversation('one');
      await capture(language, 'mobile-conversation-dark');

      await mount(language, const Size(768, 1024), tab: PreferenceTab.general);
      await capture(language, 'tablet-preferences');

      await mount(
        language,
        const Size(1440, 1000),
        tab: PreferenceTab.documentation,
      );
      await capture(language, 'desktop-documentation');
    }
    await tester.pumpWidget(const SizedBox.shrink());
    controller?.dispose();
    await tester.binding.setSurfaceSize(null);
  });
}
