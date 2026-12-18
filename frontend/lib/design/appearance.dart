import '../localization/bridge_language.dart';

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../secure_storage.dart';
import 'bridge_theme.dart';

class BridgeAppearance extends ChangeNotifier {
  BridgeAppearance({
    bool initialDarkMode = false,
    FlutterSecureStorage? storage,
    this.localPreferences,
  }) : _darkMode = initialDarkMode,
       _storage = storage ?? bridgeSecureStorage;

  final FlutterSecureStorage _storage;
  final LocalUiPreferences? localPreferences;
  static const _key = 'codex_bridge_appearance_v2';
  static const _legacyKey = 'codex_bridge_appearance_v1';
  bool _darkMode;
  bool _disposed = false;
  int _revision = 0;
  Future<void> _pendingSave = Future.value();

  bool get darkMode => _darkMode;
  AppThemeConfig get theme =>
      _darkMode ? bridgeDarkTheme() : AppThemeConfig.defaults();

  Future<void> load() async {
    final revision = _revision;
    try {
      if (localPreferences case final preferences?) {
        final dark = await preferences.readDarkMode();
        if (_disposed || revision != _revision || dark == null) return;
        _darkMode = dark;
        notifyListeners();
        return;
      }
      final raw = await _storage.read(key: _key);
      if (_disposed || revision != _revision) return;
      if (raw != null) {
        final mode = (jsonDecode(raw) as Map<String, dynamic>)['mode'];
        if (mode != 'light' && mode != 'dark') return;
        _darkMode = mode == 'dark';
        notifyListeners();
        return;
      }
      final legacy = await _storage.read(key: _legacyKey);
      if (_disposed || revision != _revision || legacy == null) return;
      final previous = AppThemeConfig.fromJson(
        jsonDecode(legacy) as Map<String, dynamic>,
      );
      final dark =
          previous.values[AppThemeKey.contentSurface]!.color
              .computeLuminance() <
          0.3;
      // Preserve the light/dark choice; discard every old custom paint.
      await setDarkMode(dark);
      await _storage.delete(key: _legacyKey);
    } on Object {
      // Appearance remains usable if storage is unavailable or invalid.
    }
  }

  Future<void> setDarkMode(bool enabled) async {
    _revision++;
    _darkMode = enabled;
    notifyListeners();
    final raw = jsonEncode({'mode': enabled ? 'dark' : 'light'});
    _pendingSave = _pendingSave.then(
      (_) =>
          localPreferences?.writeDarkMode(enabled) ??
          _storage.write(key: _key, value: raw),
    );
    try {
      await _pendingSave;
    } on Object {
      _pendingSave = Future.value();
      rethrow;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

AppThemeConfig bridgeDarkTheme() {
  final defaults = AppThemeConfig.defaults();
  return AppThemeConfig.withSpecializedDefaults(
    values: {
      ...defaults.values,
      for (final key in [
        AppThemeKey.appBackground,
        AppThemeKey.menuBackground,
        AppThemeKey.topbarBackground,
      ])
        key: AppThemePaint.solid(const Color(0xFF17232D)),
      for (final key in [
        AppThemeKey.contentSurface,
        AppThemeKey.cardBackground,
        AppThemeKey.inputBackground,
      ])
        key: AppThemePaint.solid(const Color(0xFF22333F)),
      for (final key in [AppThemeKey.textPrimary, AppThemeKey.inputForeground])
        key: AppThemePaint.solid(const Color(0xFFF4F7FA)),
      AppThemeKey.textSecondary: AppThemePaint.solid(const Color(0xFFB7C7D4)),
      AppThemeKey.borderDivider: AppThemePaint.solid(const Color(0xFF4B6375)),
      AppThemeKey.inputBorder: AppThemePaint.solid(const Color(0xFF4B6375)),
      AppThemeKey.tableSelectedBackground: AppThemePaint.solid(
        const Color(0xFF294B69),
      ),
      AppThemeKey.brandAccent: AppThemePaint.solid(const Color(0xFF78BFFF)),
      AppThemeKey.success: AppThemePaint.solid(const Color(0xFF67DCC0)),
      AppThemeKey.warning: AppThemePaint.solid(const Color(0xFFFFCF78)),
    },
  );
}

class AppearancePanel extends StatefulWidget {
  const AppearancePanel({super.key, required this.appearance});
  final BridgeAppearance appearance;

  @override
  State<AppearancePanel> createState() => _AppearancePanelState();
}

class _AppearancePanelState extends State<AppearancePanel> {
  String? error;

  Future<void> _select(bool dark) async {
    try {
      await widget.appearance.setDarkMode(dark);
      if (mounted) setState(() => error = null);
    } on Object {
      if (mounted) {
        setState(
          () => error = context.tr(
            'Le mode est appliqué mais n’a pas pu être enregistré.',
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.appearance,
    builder: (context, _) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.tr('Apparence'),
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(context.tr('Thème Connectiva')),
            const SizedBox(height: 20),
            RadioGroup<bool>(
              groupValue: widget.appearance.darkMode,
              onChanged: (dark) {
                if (dark != null) _select(dark);
              },
              child: Column(
                children: [
                  RadioListTile<bool>(
                    value: false,
                    title: Text(context.tr('Clair')),
                    secondary: Icon(Icons.light_mode_outlined),
                  ),
                  RadioListTile<bool>(
                    value: true,
                    title: Text(context.tr('Sombre')),
                    secondary: Icon(Icons.dark_mode_outlined),
                  ),
                ],
              ),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.tr('Fermer')),
            ),
          ],
        ),
      ),
    ),
  );
}
