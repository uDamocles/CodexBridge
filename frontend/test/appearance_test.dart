import 'dart:convert';

import 'package:codex_bridge/design/appearance.dart';
import 'package:codex_bridge/design/bridge_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('migrates custom colors to the fixed light theme', () async {
    FlutterSecureStorage.setMockInitialValues({
      'codex_bridge_appearance_v1': jsonEncode(
        AppThemeConfig.fromSeedColors([const Color(0xFF6C5CE7)]).toJson(),
      ),
    });
    final appearance = BridgeAppearance();
    addTearDown(appearance.dispose);
    await appearance.load();
    expect(appearance.darkMode, isFalse);
    expect(appearance.theme.toJson(), AppThemeConfig.defaults().toJson());
    expect(
      await const FlutterSecureStorage().read(
        key: 'codex_bridge_appearance_v1',
      ),
      isNull,
    );
    expect(
      jsonDecode(
        (await const FlutterSecureStorage().read(
          key: 'codex_bridge_appearance_v2',
        ))!,
      ),
      {'mode': 'light'},
    );
  });

  test('keeps the existing dark choice and persists only the mode', () async {
    FlutterSecureStorage.setMockInitialValues({
      'codex_bridge_appearance_v1': jsonEncode(bridgeDarkTheme().toJson()),
    });
    final appearance = BridgeAppearance();
    addTearDown(appearance.dispose);
    await appearance.load();
    expect(appearance.darkMode, isTrue);
    await appearance.setDarkMode(false);
    final reloaded = BridgeAppearance();
    addTearDown(reloaded.dispose);
    await reloaded.load();
    expect(reloaded.darkMode, isFalse);
  });

  testWidgets('appearance offers only light and dark', (tester) async {
    final appearance = BridgeAppearance();
    addTearDown(appearance.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AppearancePanel(appearance: appearance)),
      ),
    );
    expect(find.text('Clair'), findsOneWidget);
    expect(find.text('Sombre'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(ExpansionTile), findsNothing);
    expect(find.text('Couleur d’accent'), findsNothing);
    await tester.tap(find.text('Sombre'));
    await tester.pumpAndSettle();
    expect(appearance.darkMode, isTrue);
  });
}
