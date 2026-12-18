import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../secure_storage.dart';
import 'language_codes.dart';
import 'strings_en.dart';
import 'strings_de.dart';
import 'strings_es.dart';
import 'strings_it.dart';
import 'strings_nl.dart';

export 'language_codes.dart';

const bridgeTranslations = {
  'en': englishStrings,
  'de': deStrings,
  'es': esStrings,
  'it': itStrings,
  'nl': nlStrings,
};

String normalizeSearchText(String value) {
  var result = value.toLowerCase().replaceAll(RegExp(r'[\u0300-\u036f]'), '');
  const groups = {
    'àâäáã': 'a',
    'éèêë': 'e',
    'îïíì': 'i',
    'ôöóò': 'o',
    'ùûüú': 'u',
    'ñ': 'n',
    'ç': 'c',
  };
  for (final entry in groups.entries) {
    for (final char in entry.key.split('')) {
      result = result.replaceAll(char, entry.value);
    }
  }
  return result;
}

class BridgeStrings {
  const BridgeStrings(this.locale);
  final Locale locale;
  static const delegate = _BridgeStringsDelegate();
  static BridgeStrings of(BuildContext context) =>
      Localizations.of<BridgeStrings>(context, BridgeStrings) ??
      const BridgeStrings(Locale('fr'));
}

class _BridgeStringsDelegate extends LocalizationsDelegate<BridgeStrings> {
  const _BridgeStringsDelegate();
  @override
  bool isSupported(Locale locale) =>
      bridgeLanguageNames.containsKey(locale.languageCode);
  @override
  Future<BridgeStrings> load(Locale locale) =>
      SynchronousFuture(BridgeStrings(locale));
  @override
  bool shouldReload(_BridgeStringsDelegate old) => false;
}

/// Device preference, independent of the Bridge connection and theme.
class BridgeLanguage extends ChangeNotifier {
  BridgeLanguage({
    String initialLanguage = 'fr',
    FlutterSecureStorage? storage,
    this.localPreferences,
  }) : _code = bridgeLanguageNames.containsKey(initialLanguage)
           ? initialLanguage
           : 'fr',
       _storage = storage ?? bridgeSecureStorage;

  static const storageKey = 'codex_bridge_language_v1';
  final FlutterSecureStorage _storage;
  final LocalUiPreferences? localPreferences;
  String _code;
  bool _disposed = false;
  int _revision = 0;
  Future<void> _pendingSave = Future.value();

  String get code => _code;
  Locale get locale => Locale(_code);

  Future<void> load() async {
    final revision = _revision;
    try {
      final saved =
          await (localPreferences?.readLanguage() ??
              _storage.read(key: storageKey));
      if (_disposed || revision != _revision) return;
      if (bridgeLanguageNames.containsKey(saved)) {
        _code = saved!;
        notifyListeners();
      }
    } on Object {
      // The interface and offline guide remain usable without storage.
    }
  }

  Future<void> setLanguage(String code) async {
    if (!bridgeLanguageNames.containsKey(code)) return;
    _revision++;
    _code = code;
    notifyListeners();
    _pendingSave = _pendingSave
        .catchError((Object _) {})
        .then(
          (_) =>
              localPreferences?.writeLanguage(code) ??
              _storage.write(key: storageKey, value: code),
        );
    await _pendingSave;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Only interface labels are translated. Prompts, replies, paths and names
/// received from a session must be displayed verbatim.
String bridgeText(BuildContext context, String french) =>
    bridgeTranslations[context.bridgeLanguage]?[french] ?? french;

extension BridgeLocalization on BuildContext {
  String get bridgeLanguage => BridgeStrings.of(this).locale.languageCode;
  bool get bridgeEnglish => bridgeLanguage == 'en';
  String tr(String french) => bridgeText(this, french);
  String counted(String french, int n) =>
      tr(french).replaceAll('{n}', n.toString());
}
