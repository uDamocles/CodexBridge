import 'dart:io';
import 'localization/language_codes.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

// The app does not share Keychain items with other apps. Use the macOS login
// Keychain so local builds need neither Keychain Sharing nor provisioning.
// Values remain in the OS Keychain; other platforms keep their default options.
const bridgeSecureStorage = FlutterSecureStorage(
  mOptions: MacOsOptions(usesDataProtectionKeychain: false),
);

// Each ad-hoc macOS build has a different Keychain identity. The local
// launcher already supplies the connection, so loading UI preferences
// should never require reading an item owned by an earlier build.
class LocalUiPreferences {
  const LocalUiPreferences(this._directory);
  final Directory _directory;

  static LocalUiPreferences? forCurrentApp() {
    if (!kDebugMode || kIsWeb || !Platform.isMacOS) return null;
    return forDesktopProfile(Platform.environment);
  }

  static LocalUiPreferences? forDesktopProfile(Map<String, String> env) {
    if ((env['CODEX_BRIDGE_DESKTOP_CONFIG_JSON'] ?? '').isEmpty &&
        (env['CODEX_BRIDGE_DESKTOP_CONFIG'] ?? '').isEmpty) {
      return null;
    }
    final home = env['HOME'];
    if (home == null || !home.startsWith('/')) return null;
    return LocalUiPreferences(
      Directory('$home/Library/Application Support/CodexBridge/Display'),
    );
  }

  // Only display choices belong here. Connection data stays
  // exclusively in ProjectStore and is never passed to this class.
  Future<String?> readTerminalPalette() => _read('terminal-palette');
  Future<void> writeTerminalPalette(String palette) =>
      _write('terminal-palette', palette);

  Future<String?> readLanguage() => _read('language');
  Future<void> writeLanguage(String code) {
    if (!bridgeLanguageNames.containsKey(code)) throw ArgumentError.value(code);
    return _write('language', code);
  }

  Future<bool?> readDarkMode() async => switch (await _read('theme')) {
    'dark' => true,
    'light' => false,
    _ => null,
  };
  Future<void> writeDarkMode(bool dark) =>
      _write('theme', dark ? 'dark' : 'light');

  Future<String?> _read(String name) async {
    final file = File('${_directory.path}/$name');
    return await file.exists() ? await file.readAsString() : null;
  }

  Future<void> _write(String name, String value) async {
    await _directory.create(recursive: true);
    final path = '${_directory.path}/$name';
    final temp = File('$path.$pid.tmp');
    await temp.writeAsString(value, flush: true);
    await temp.rename(path);
  }
}
