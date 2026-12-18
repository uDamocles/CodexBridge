import 'dart:io';

import 'package:codex_bridge/design/appearance.dart';
import 'package:codex_bridge/localization/bridge_language.dart';
import 'package:codex_bridge/project_store.dart';
import 'package:codex_bridge/secure_storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'local Mac profiles persist only display choices without touching Keychain',
    () async {
      final home = await Directory.systemTemp.createTemp('bridge-ui-');
      addTearDown(() => home.delete(recursive: true));
      const channel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      expect(LocalUiPreferences.forDesktopProfile({'HOME': home.path}), isNull);
      final prefs = LocalUiPreferences.forDesktopProfile({
        'HOME': home.path,
        'CODEX_BRIDGE_DESKTOP_CONFIG_JSON': '{"token":"test-only"}',
      })!;
      final appearance = BridgeAppearance(localPreferences: prefs);
      final language = BridgeLanguage(localPreferences: prefs);
      addTearDown(appearance.dispose);
      addTearDown(language.dispose);
      await appearance.load();
      await language.load();
      expect(appearance.darkMode, isFalse);
      expect(language.code, 'fr');
      await Future.wait([
        appearance.setDarkMode(true),
        language.setLanguage('en'),
      ]);
      final next = LocalUiPreferences.forDesktopProfile({
        'HOME': home.path,
        'CODEX_BRIDGE_DESKTOP_CONFIG': 'example.json',
      })!;
      final nextAppearance = BridgeAppearance(localPreferences: next);
      final nextLanguage = BridgeLanguage(localPreferences: next);
      addTearDown(nextAppearance.dispose);
      addTearDown(nextLanguage.dispose);
      await nextAppearance.load();
      await nextLanguage.load();
      expect(nextAppearance.darkMode, isTrue);
      expect(nextLanguage.code, 'en');
      expect(calls, isEmpty);
      expect(
        home
            .listSync(recursive: true)
            .whereType<File>()
            .map((file) => file.readAsStringSync()),
        unorderedEquals(['dark', 'en']),
      );
    },
  );

  testWidgets(
    'regular builds use the login Keychain without sharing',
    (tester) async {
      const channel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      final values = <String, String>{};
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        final arguments = Map<String, dynamic>.from(call.arguments as Map);
        final key = arguments['key'] as String;
        switch (call.method) {
          case 'write':
            values[key] = arguments['value'] as String;
            return null;
          case 'read':
            return values[key];
          default:
            throw StateError('Unexpected storage operation: ${call.method}');
        }
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      await ProjectStore().save([]);
      expect(await ProjectStore().load(), isEmpty);
      final appearance = BridgeAppearance();
      final restoredAppearance = BridgeAppearance();
      final language = BridgeLanguage();
      final restoredLanguage = BridgeLanguage();
      addTearDown(appearance.dispose);
      addTearDown(restoredAppearance.dispose);
      addTearDown(language.dispose);
      addTearDown(restoredLanguage.dispose);
      await appearance.setDarkMode(true);
      await restoredAppearance.load();
      await language.setLanguage('en');
      await restoredLanguage.load();
      expect(restoredAppearance.darkMode, isTrue);
      expect(restoredLanguage.code, 'en');
      expect(calls.where((call) => call.method == 'write'), hasLength(3));
      expect(calls.where((call) => call.method == 'read'), hasLength(3));
      for (final call in calls) {
        final options = (call.arguments as Map)['options'] as Map;
        expect(options['usesDataProtectionKeychain'], 'false');
        expect(options['groupId'], isNull);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
