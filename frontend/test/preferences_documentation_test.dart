import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:codex_bridge/app.dart';
import 'package:codex_bridge/bridge_controller.dart';
import 'package:codex_bridge/design/appearance.dart';
import 'package:codex_bridge/design_preview.dart';
import 'package:codex_bridge/documentation/guide_content.dart';
import 'package:codex_bridge/localization/bridge_language.dart';
import 'package:codex_bridge/preferences/preferences_workspace.dart';
import 'package:codex_bridge/project_store.dart';
import 'package:codex_bridge/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> openPreferences(
  WidgetTester tester,
  Size size, {
  String language = 'fr',
  bool dark = false,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final controller = PreviewController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    CodexBridgeApp(
      controller: controller,
      initialDarkMode: dark,
      initialLanguage: language,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(
    find.byTooltip(language == 'en' ? 'Preferences' : 'Préférences'),
  );
  await tester.pumpAndSettle();
}

Future<void> tab(WidgetTester tester, PreferenceTab tab) async {
  await tester.tap(find.byKey(Key('preferences-tab-${tab.name}')));
  await tester.pumpAndSettle();
}

class _FailedUpdatePreview extends PreviewController {
  @override
  CodexUpdateStatus? codexUpdate(String id) => CodexUpdateStatus.fromJson({
    'automatic': true,
    'state': 'failed',
    'failure': 'preferences',
  });
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets(
    'weekly reserve validates, saves and clears the minimum percentage',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 980));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = PreviewController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        CodexBridgeApp(controller: controller, initialDarkMode: false),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Préférences'));
      await tester.pumpAndSettle();
      final field = find.byKey(const Key('weekly-reserve'));
      final save = find.byKey(const Key('save-weekly-reserve'));
      await tester.ensureVisible(field);
      await tester.enterText(field, '101');
      await tester.pumpAndSettle();
      expect(save, findsNothing);
      expect(find.text('0 – 100 %'), findsOneWidget);
      for (final value in ['20', '']) {
        await tester.enterText(field, value);
        await tester.pumpAndSettle();
        await tester.ensureVisible(save);
        await tester.pumpAndSettle();
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(controller.weeklyReserve('preview'), value.isEmpty ? 0 : 20);
        expect(save, findsNothing);
      }
    },
  );

  test(
    'language is persisted independently of connection and appearance',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'codex_bridge_appearance_v2': '{"mode":"dark"}',
        'codex_bridge_projects_v1': 'unchanged connection data',
      });
      final language = BridgeLanguage();
      addTearDown(language.dispose);
      await language.setLanguage('en');
      final restored = BridgeLanguage();
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.code, 'en');
      await restored.setLanguage('unsupported');
      expect(restored.code, 'en');
      final appearance = BridgeAppearance();
      addTearDown(appearance.dispose);
      await appearance.load();
      expect(appearance.darkMode, isTrue);
      expect(
        await const FlutterSecureStorage().read(
          key: 'codex_bridge_projects_v1',
        ),
        'unchanged connection data',
      );
    },
  );

  testWidgets('maintenance explains a managed preferences failure', (
    tester,
  ) async {
    final controller = _FailedUpdatePreview();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      CodexBridgeApp(
        controller: controller,
        initialLanguage: 'en',
        initialPreferencesTab: PreferenceTab.maintenance,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Codex cannot read managed macOS preferences.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const Key('codex-update-now')))
          .onPressed,
      isNotNull,
    );
  });

  for (final width in [320.0, 1280.0]) {
    testWidgets('Codex server updates in maintenance at $width', (
      tester,
    ) async {
      await openPreferences(tester, Size(width, 940));
      await tab(tester, PreferenceTab.maintenance);
      expect(find.text('Codex CLI 1.2.0 · Serveur 1.2.0'), findsOneWidget);
      final toggle = find.byKey(const Key('codex-auto-update'));
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      final manual = find.byKey(const Key('codex-update-now'));
      await tester.ensureVisible(manual);
      await tester.tap(manual);
      await tester.pumpAndSettle();
      expect(find.textContaining('En attente de la fin'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(manual).onPressed, isNull);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [320.0, 390.0, 768.0, 1280.0]) {
    testWidgets('consistent preference columns and actions at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 940);
      addTearDown(tester.view.reset);
      final controller = PreviewController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        CodexBridgeApp(
          controller: controller,
          initialLanguage: 'fr',
          initialDarkMode: width == 768,
          initialPreferencesTab: PreferenceTab.general,
        ),
      );
      await tester.pumpAndSettle();
      Future<void> select(PreferenceTab target) async {
        if (width < 860) {
          await tester.tap(find.byKey(const Key('preferences-back-button')));
          await tester.pumpAndSettle();
        }
        await tab(tester, target);
        expect(tester.takeException(), isNull);
      }

      Rect bounds(String key) => tester.getRect(find.byKey(Key(key)));
      final first = tester.getRect(find.byType(PreferenceSection).first);
      final last = tester.getRect(find.byType(PreferenceSection).last);
      final folder = tester.getRect(
        find.widgetWithText(OutlinedButton, 'Ajouter un dossier'),
      );
      expect(first.top, width < 600 ? 76 : 84);
      await select(PreferenceTab.connection);
      expect(find.text('Connexion active'), findsOneWidget);
      final save = bounds('preferences-save');
      expect(save.left, folder.left);
      expect(save.right, folder.right);
      await select(PreferenceTab.activity);
      expect(find.text('Connexion active'), findsNothing);
      final behavior = bounds('preferences-behavior-section');
      expect(behavior.topLeft, first.topLeft);
      expect(behavior.right, last.right);
      await select(PreferenceTab.maintenance);
      final maintenance = bounds('preferences-maintenance-section');
      expect(maintenance.topLeft, first.topLeft);
      expect(maintenance.right, last.right);
      final restart = bounds('restart-backend-button');
      expect(restart.left, save.left);
      expect(restart.right, save.right);
      final remove = tester.getRect(
        find.widgetWithText(TextButton, 'Supprimer'),
      );
      expect(remove.left, restart.left);
      expect(remove.right, restart.right);
      await select(PreferenceTab.documentation);
      expect(bounds('documentation-search').top, first.top);
    });
  }

  testWidgets('mobile places General first and Documentation at the bottom', (
    tester,
  ) async {
    await openPreferences(tester, const Size(390, 844));
    final general = find.byKey(const Key('preferences-tab-general'));
    final docs = find.byKey(const Key('preferences-tab-documentation'));
    expect(
      tester.getTopLeft(general).dy,
      lessThan(
        tester
            .getTopLeft(find.byKey(const Key('preferences-tab-connection')))
            .dy,
      ),
    );
    expect(tester.getRect(docs).bottom, greaterThan(760));
    await tab(tester, PreferenceTab.documentation);
    expect(find.text('Découvrir Codex Bridge'), findsWidgets);
    await tester.tap(find.byKey(const Key('preferences-back-button')));
    await tester.pumpAndSettle();
    expect(docs, findsOneWidget);
    expect(find.byType(PreferencesWorkspace), findsOneWidget);
  });

  testWidgets('offline documentation is available before pairing any Bridge', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = BridgeController(ProjectStore())..loaded = true;
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      CodexBridgeApp(
        controller: controller,
        initialDarkMode: false,
        initialLanguage: 'en',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Connect your workstation'), findsOneWidget);
    await tester.tap(find.byTooltip('Preferences'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('preferences-tab-maintenance')), findsNothing);
    await tab(tester, PreferenceTab.documentation);
    expect(find.text('Discover Codex Bridge'), findsWidgets);
    expect(find.text('A bridge to your workstation'), findsOneWidget);
  });

  for (final (width, scale, sideBySide) in [
    (390.0, 1.0, false),
    (768.0, 1.0, true),
    (900.0, 1.0, true),
    (1280.0, 1.0, true),
    (1280.0, 1.25, true),
    (768.0, 1.8, false),
  ]) {
    testWidgets('general settings fit width $width at text scale $scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openPreferences(tester, Size(width, 960));
      await tab(tester, PreferenceTab.general);
      final picker = find.byKey(const ValueKey('language-selector-fr'));
      final toggle = find.byKey(const Key('appearance-switch'));
      Rect cardOf(Finder control) => tester.getRect(
        find.ancestor(of: control, matching: find.byType(Card)).first,
      );
      final language = cardOf(picker);
      final appearance = cardOf(toggle);
      expect(tester.getSize(picker).width, closeTo(language.width - 40, 1));
      expect(tester.getCenter(toggle).dx, closeTo(appearance.center.dx, 1));
      if (sideBySide) {
        expect(appearance.left - language.right, closeTo(20, 1));
        expect(appearance.top, language.top);
        expect(appearance.bottom, closeTo(language.bottom, 1));
        expect(
          tester.getCenter(picker).dy,
          closeTo(tester.getCenter(toggle).dy, 1),
        );
      } else {
        expect(appearance.top, greaterThan(language.bottom));
        expect(appearance.width, language.width);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'language picker offers the six PBX languages with localized names and flags',
    (tester) async {
      await openPreferences(
        tester,
        const Size(1280, 900),
        language: 'en',
        dark: true,
      );
      await tab(tester, PreferenceTab.general);
      final picker = find.byKey(const ValueKey('language-selector-en'));
      final menu = tester.widget<DropdownMenu<String>>(picker);
      expect(menu.dropdownMenuEntries.map((entry) => entry.value), [
        'nl',
        'en',
        'fr',
        'de',
        'it',
        'es',
      ]);
      expect(menu.dropdownMenuEntries.map((entry) => entry.label), [
        'Dutch',
        'English',
        'French',
        'German',
        'Italian',
        'Spanish',
      ]);
      expect(tester.getSize(picker).width, closeTo(450, 1));
      expect(find.byKey(const Key('appearance-switch')), findsOneWidget);
      expect(find.byType(RadioListTile<bool>), findsNothing);
      expect(find.text('A space that suits you'), findsNothing);
      expect(
        find.text('The interface and documentation use your chosen language.'),
        findsNothing,
      );
      expect(find.textContaining('The Connectiva theme'), findsNothing);
      final flag = find.descendant(
        of: picker,
        matching: find.byKey(const ValueKey('language-flag-en')),
      );
      expect(tester.getSize(flag), const Size(32, 24));
      expect(
        tester.getRect(flag).right,
        lessThan(tester.getRect(picker).right),
      );
      expect(
        tester.getCenter(flag).dy,
        closeTo(tester.getCenter(picker).dy, 2),
      );
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('French').last);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('language-selector-fr')),
        findsOneWidget,
      );
      expect(find.textContaining('Le thème Connectiva'), findsNothing);
      expect(find.text('Clair'), findsOneWidget);
      final appearance = tester.widget<Switch>(
        find.byKey(const Key('appearance-switch')),
      );
      expect(
        appearance.thumbIcon!.resolve({})?.icon,
        CupertinoIcons.sun_max_fill,
      );
      expect(
        appearance.thumbIcon!.resolve({WidgetState.selected})?.icon,
        CupertinoIcons.moon_stars_fill,
      );
      expect(find.text('Sombre'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'language and dark mode update preferences and offline guide immediately',
    (tester) async {
      await openPreferences(tester, const Size(390, 844));
      await tab(tester, PreferenceTab.general);
      await tester.tap(find.byKey(const ValueKey('language-selector-fr')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Anglais').last);
      await tester.pumpAndSettle();
      expect(find.text('General'), findsOneWidget);
      expect(find.text('App language'), findsOneWidget);
      final dark = find.text('Dark');
      await tester.ensureVisible(dark);
      await tester.tap(dark);
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byType(ProjectEditor))).brightness,
        Brightness.dark,
      );
      await tester.tap(find.byKey(const Key('preferences-back-button')));
      await tester.pumpAndSettle();
      expect(find.text('Notifications and activity'), findsOneWidget);
      await tab(tester, PreferenceTab.documentation);
      expect(find.text('Discover Codex Bridge'), findsWidgets);
      expect(find.text('A bridge to your workstation'), findsOneWidget);
      expect(
        await const FlutterSecureStorage().read(key: BridgeLanguage.storageKey),
        'en',
      );
      expect(
        await const FlutterSecureStorage().read(
          key: 'codex_bridge_appearance_v2',
        ),
        '{"mode":"dark"}',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('pair a device opens the installation guide on mobile', (
    tester,
  ) async {
    await openPreferences(tester, const Size(390, 844));
    await tab(tester, PreferenceTab.documentation);
    final pair = find.text('Associer un appareil');
    await tester.ensureVisible(pair);
    await tester.pumpAndSettle();
    await tester.tap(pair);
    await tester.pumpAndSettle();
    expect(find.text('2. Associer un appareil'), findsOneWidget);
    expect(find.textContaining('Ajouter un appareil'), findsOneWidget);
  });

  testWidgets(
    'search finds full chapter content and handles accents and empty results',
    (tester) async {
      await openPreferences(tester, const Size(390, 844));
      await tab(tester, PreferenceTab.documentation);
      final search = find.byKey(const Key('documentation-search'));
      await tester.enterText(search, 'premier plan');
      await tester.pumpAndSettle();
      expect(find.text('Notifications et Firebase'), findsOneWidget);
      await tester.tap(find.text('Notifications et Firebase'));
      await tester.pumpAndSettle();
      expect(find.text('Application ouverte : sans Firebase'), findsOneWidget);
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      await tester.enterText(search, 'securite');
      await tester.pumpAndSettle();
      expect(find.text('Sécurité et données'), findsOneWidget);
      await tester.enterText(search, 'thereisnosuchchapter');
      await tester.pumpAndSettle();
      expect(
        find.text('Aucun chapitre trouvé. Essayez un autre mot.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'desktop preserves unsaved connection fields across tabs, locale and theme',
    (tester) async {
      await openPreferences(tester, const Size(1280, 900));
      await tab(tester, PreferenceTab.connection);
      expect(find.text('Nom de la connexion'), findsNothing);
      final url = find.widgetWithText(TextFormField, 'URL du bridge');
      await tester.enterText(url, 'https://draft.example.test');
      await tab(tester, PreferenceTab.general);
      await tester.tap(find.byKey(const ValueKey('language-selector-fr')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Anglais').last);
      await tester.pumpAndSettle();
      await tab(tester, PreferenceTab.documentation);
      expect(find.textContaining('Built-in guide'), findsNothing);
      await tester.tap(find.byKey(const Key('guide-topic-license')));
      await tester.pumpAndSettle();
      expect(find.text('Codex Bridge'), findsOneWidget);
      expect(find.textContaining('GPL-3.0-only'), findsOneWidget);
      expect(find.byKey(const Key('guide-topic-start')), findsOneWidget);
      await tester.tap(find.byKey(const Key('guide-topic-start')));
      await tester.pumpAndSettle();
      expect(find.text('1. Install the backend'), findsOneWidget);
      await tab(tester, PreferenceTab.connection);
      expect(find.text('https://draft.example.test'), findsOneWidget);
      // Neither tab navigation nor language switching saves a connection.
      await tester.tap(find.byKey(const Key('preferences-back-button')));
      await tester.pumpAndSettle();
      expect(find.text('https://draft.example.test'), findsNothing);
      expect(find.text('Bridge status'), findsOneWidget);
      expect(find.text('Available'), findsOneWidget);
      expect(find.text('Actions required'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('bridge-actions-count'))).data,
        '0',
      );
      expect(find.text('Mon espace de travail'), findsNothing);
      await tester.tap(find.byTooltip('Preferences'));
      await tester.pumpAndSettle();
      await tab(tester, PreferenceTab.connection);
      expect(find.text('Mon espace de travail'), findsNothing);
      expect(find.text(PreviewController.connection.baseUrl), findsOneWidget);
    },
  );

  for (final width in [320.0, 768.0, 1280.0]) {
    testWidgets(
      'English dark documentation fits width $width with enlarged text',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.8;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await openPreferences(
          tester,
          Size(width, 1000),
          language: 'en',
          dark: true,
        );
        await tab(tester, PreferenceTab.general);
        expect(tester.takeException(), isNull);
        final menu = find.byKey(const Key('preferences-tab-documentation'));
        if (menu.evaluate().isEmpty) {
          await tester.tap(find.byKey(const Key('preferences-back-button')));
          await tester.pumpAndSettle();
        }
        await tab(tester, PreferenceTab.documentation);
        expect(tester.takeException(), isNull);
        final search = find.byKey(const Key('documentation-search'));
        await tester.enterText(search, 'Firebase');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  test('feature chapters expose searchable controls in every language', () {
    for (final code in bridgeLanguageNames.keys) {
      final topics = {
        for (final chapter in guideChapters)
          chapter.id: chapter.searchable(code),
      };
      String label(String key) => bridgeTranslations[code]?[key] ?? key;

      expect(topics['favorites'], contains('14'));
      expect(topics['plan'], contains('/plan'));
      expect(topics['plan'], contains(label('Affiner le plan')));
      expect(topics['plan'], contains(label('Implémenter le plan')));
      expect(topics['terminal'], contains('/status'));
      expect(topics['terminal'], contains(label('Thème du terminal')));
      expect(topics['terminal'], contains('ConPTY'));
      expect(topics['conversations'], contains(label('Fichier complet')));
      expect(topics['conversations'], contains(label('Voir le diff complet')));
      expect(topics['start'], contains('codex-bridge.exe install'));
    }
  });

  test('all six languages cover the same labels and guide chapters', () {
    expect(
      bridgeLanguageNames.keys,
      unorderedEquals(['de', 'en', 'es', 'fr', 'it', 'nl']),
    );
    for (final table in bridgeTranslations.values) {
      expect(table.keys, unorderedEquals(bridgeTranslations['en']!.keys));
      expect(table.values, everyElement(isNotEmpty));
      for (final entry in table.entries.where((e) => e.key.contains('{n}'))) {
        expect(entry.value, contains('{n}'));
      }
    }
    for (final code in bridgeLanguageNames.keys) {
      final notifications =
          bridgeTranslations[code]?['Notifications du Bridge'] ??
          'Notifications du Bridge';
      expect(
        guideChapters.map((chapter) => chapter.searchable(code)).join(' '),
        contains(notifications),
      );
      for (final chapter in guideChapters) {
        expect(chapter.title.inLanguage(code), isNotEmpty);
        expect(chapter.summary.inLanguage(code), isNotEmpty);
        for (final block in chapter.blocks) {
          expect(block.heading.inLanguage(code), isNotEmpty);
          expect(block.body.inLanguage(code), isNotEmpty);
        }
      }
    }
  });

  for (final code in ['de', 'es', 'it', 'nl']) {
    testWidgets('switch to $code and read the offline guide', (tester) async {
      await openPreferences(tester, const Size(1280, 900));
      await tab(tester, PreferenceTab.general);
      await tester.tap(find.byKey(const ValueKey('language-selector-fr')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(bridgeLanguageNames[code]!).last);
      await tester.pumpAndSettle();
      expect(
        find.text(bridgeTranslations[code]!['Apparence']!),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('appearance-switch')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Switch>(find.byKey(const Key('appearance-switch'))).value,
        isTrue,
      );
      await tab(tester, PreferenceTab.documentation);
      expect(
        find.text(guideChapters.first.title.inLanguage(code)),
        findsWidgets,
      );
      await tester.enterText(
        find.byKey(const Key('documentation-search')),
        guideChapters.first.blocks.first.heading.inLanguage(code),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(guideChapters.first.title.inLanguage(code)),
        findsWidgets,
      );
      expect(
        await const FlutterSecureStorage().read(key: BridgeLanguage.storageKey),
        code,
      );
      expect(tester.takeException(), isNull);
    });
  }

  test('every guide chapter has equivalent bilingual content', () {
    expect(
      guideChapters.map((chapter) => chapter.id).toSet().length,
      guideChapters.length,
    );
    for (final chapter in guideChapters) {
      expect(chapter.title.fr, isNotEmpty);
      expect(chapter.title.en, isNotEmpty);
      expect(chapter.summary.fr, isNotEmpty);
      expect(chapter.summary.en, isNotEmpty);
      for (final block in chapter.blocks) {
        expect(block.heading.fr, isNotEmpty);
        expect(block.heading.en, isNotEmpty);
        expect(block.body.fr, isNotEmpty);
        expect(block.body.en, isNotEmpty);
      }
    }
  });
}
