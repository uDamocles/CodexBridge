// Ported from cake_pbx's shared semantic theme model.
// Keep semantic keys and paint serialization compatible with MyPBX.
// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:convert';

import 'cake_colors.dart';
import 'package:flutter/material.dart';

enum AppThemePaintType { solid, linear, radial, palette }

enum AppThemeGradientDirection {
  horizontal,
  vertical,
  diagonalDown,
  diagonalUp,
  center,
}

/// Carries every semantic paint through Flutter's inherited theme, including
/// paints which do not have a Material ThemeData equivalent.
class AppThemeData extends ThemeExtension<AppThemeData> {
  const AppThemeData(this.config);

  final AppThemeConfig config;

  @override
  AppThemeData copyWith({AppThemeConfig? config}) =>
      AppThemeData(config ?? this.config);

  // Semantic paints can change type (solid/gradient/palette). Apply the new
  // configuration together rather than mixing two incompatible paint sets.
  @override
  AppThemeData lerp(covariant AppThemeData? other, double t) => other ?? this;

  @override
  bool operator ==(Object other) =>
      other is AppThemeData && other.config == config;

  @override
  int get hashCode => config.hashCode;
}

class AppThemePaint {
  const AppThemePaint({
    required this.type,
    required this.colors,
    this.direction,
  });

  AppThemePaint.solid(Color color)
    : type = AppThemePaintType.solid,
      colors = [color],
      direction = null;

  final AppThemePaintType type;
  final List<Color> colors;
  final AppThemeGradientDirection? direction;
  List<Color> get effectiveColors => colors;

  Color get color => effectiveColors.first;

  AppThemePaint copyWith({
    AppThemePaintType? type,
    List<Color>? colors,
    AppThemeGradientDirection? direction,
    bool clearDirection = false,
  }) => AppThemePaint(
    type: type ?? this.type,
    colors: colors ?? effectiveColors,
    direction: clearDirection ? null : direction ?? this.direction,
  );

  BoxDecoration decoration({BorderRadiusGeometry? borderRadius}) =>
      BoxDecoration(
        color: type == AppThemePaintType.solid ? color : null,
        gradient: switch (type) {
          AppThemePaintType.linear => LinearGradient(
            begin: _linearAlignments.$1,
            end: _linearAlignments.$2,
            colors: effectiveColors,
          ),
          AppThemePaintType.radial => RadialGradient(colors: effectiveColors),
          _ => null,
        },
        borderRadius: borderRadius,
      );

  (Alignment, Alignment) get _linearAlignments => switch (direction) {
    AppThemeGradientDirection.vertical => (
      Alignment.topCenter,
      Alignment.bottomCenter,
    ),
    AppThemeGradientDirection.diagonalDown => (
      Alignment.topLeft,
      Alignment.bottomRight,
    ),
    AppThemeGradientDirection.diagonalUp => (
      Alignment.bottomLeft,
      Alignment.topRight,
    ),
    _ => (Alignment.centerLeft, Alignment.centerRight),
  };

  Map<String, dynamic> toJson() => {
    'type': type.name,
    'colors': effectiveColors.map(_colorToHex).toList(),
    if (direction != null) 'direction': _directionToJson(direction!),
  };

  factory AppThemePaint.fromJson(Map<String, dynamic> json) {
    final type = AppThemePaintType.values.firstWhere(
      (value) => value.name == json['type'],
      orElse: () => AppThemePaintType.solid,
    );
    final colors = (json['colors'] as List<dynamic>? ?? const [])
        .map((value) => _colorFromHex(value.toString()))
        .toList();
    if (colors.isEmpty) throw const FormatException('Empty theme paint');
    return AppThemePaint(
      type: type,
      colors: colors,
      direction: _directionFromJson(json['direction'] as String?),
    );
  }

  static String _colorToHex(Color color) {
    final rgb = color.toARGB32() & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  static Color _colorFromHex(String value) {
    final normalized = value.replaceFirst('#', '');
    if (normalized.length != 6) throw const FormatException('Invalid color');
    return Color(0xFF000000 | int.parse(normalized, radix: 16));
  }

  static String _directionToJson(AppThemeGradientDirection value) =>
      switch (value) {
        AppThemeGradientDirection.diagonalDown => 'diagonal_down',
        AppThemeGradientDirection.diagonalUp => 'diagonal_up',
        _ => value.name,
      };

  static AppThemeGradientDirection? _directionFromJson(String? value) =>
      switch (value) {
        'horizontal' => AppThemeGradientDirection.horizontal,
        'vertical' => AppThemeGradientDirection.vertical,
        'diagonal_down' => AppThemeGradientDirection.diagonalDown,
        'diagonal_up' => AppThemeGradientDirection.diagonalUp,
        'center' => AppThemeGradientDirection.center,
        _ => null,
      };
}

abstract final class AppThemeKey {
  static const brandAccent = 'brand.accent';
  static const appBackground = 'app.background';
  static const contentSurface = 'content.surface';
  static const cardBackground = 'card.background';
  static const textPrimary = 'text.primary';
  static const textSecondary = 'text.secondary';
  static const borderDivider = 'border.divider';
  static const link = 'link';
  static const menuBackground = 'menu.background';
  static const menuForeground = 'menu.foreground';
  static const menuCategoryForeground = 'menu.category.foreground';
  static const menuActiveBackground = 'menu.item.active.background';
  static const menuActiveForeground = 'menu.item.active.foreground';
  static const menuLogoBackground = 'menu.logo.background';
  static const menuFooterBackground = 'menu.footer.background';
  static const topbarBackground = 'topbar.background';
  static const topbarForeground = 'topbar.foreground';
  static const tabsBackground = 'tabs.background';
  static const tabsForeground = 'tabs.foreground';
  static const tabsActiveForeground = 'tabs.active.foreground';
  static const tabsIndicator = 'tabs.indicator';
  static const sectionHeaderBackground = 'section.header.background';
  static const sectionHeaderForeground = 'section.header.foreground';
  static const dialogHeaderBackground = 'dialog.header.background';
  static const dialogHeaderForeground = 'dialog.header.foreground';
  static const tableHeaderBackground = 'table.header.background';
  static const tableHeaderForeground = 'table.header.foreground';
  static const tableSelectedBackground = 'table.row.selected.background';
  static const inputBackground = 'input.background';
  static const inputForeground = 'input.foreground';
  static const inputBorder = 'input.border';
  static const inputFocusedBorder = 'input.border.focused';
  static const primaryActionBackground = 'action.primary.background';
  static const primaryActionForeground = 'action.primary.foreground';
  static const secondaryActionBackground = 'action.secondary.background';
  static const secondaryActionForeground = 'action.secondary.foreground';
  static const authBackground = 'auth.background';
  static const authForeground = 'auth.foreground';
  static const dialplanCanvasBackground = 'dialplan.canvas.background';
  static const dialplanModuleStandard = 'dialplan.module.standard';
  static const dialplanModuleCommunication = 'dialplan.module.communication';
  static const dialplanModuleCondition = 'dialplan.module.condition';
  static const dialplanModuleWaiting = 'dialplan.module.waiting';
  static const dialplanModuleExit = 'dialplan.module.exit';
  static const softphoneHomeBackground = 'softphone.home.background';
  static const softphoneKeypadBackground = 'softphone.keypad.background';
  static const softphoneKeyBackground = 'softphone.key.background';
  static const softphoneKeyForeground = 'softphone.key.foreground';
  static const softphoneKeySecondaryForeground =
      'softphone.key.secondary.foreground';
  static const softphoneKeyBorder = 'softphone.key.border';
  static const softphoneNumberBackground = 'softphone.number.background';
  static const softphoneNumberForeground = 'softphone.number.foreground';
  static const softphoneNumberBorder = 'softphone.number.border';
  static const softphoneCallBackground = 'softphone.call.background';
  static const softphoneCallForeground = 'softphone.call.foreground';
  static const softphoneDeleteForeground = 'softphone.delete.foreground';
  static const softphoneUserAvatarBackground =
      'softphone.user.avatar.background';
  static const softphoneUserAvatarForeground =
      'softphone.user.avatar.foreground';
  // Local roles stored in the existing params channel, keeping v2 values stable.
  static const specializedKeys = {
    dialplanModuleStandard,
    dialplanModuleCommunication,
    dialplanModuleCondition,
    dialplanModuleWaiting,
    dialplanModuleExit,
    softphoneHomeBackground,
    softphoneKeypadBackground,
    softphoneKeyBackground,
    softphoneKeyForeground,
    softphoneKeySecondaryForeground,
    softphoneKeyBorder,
    softphoneNumberBackground,
    softphoneNumberForeground,
    softphoneNumberBorder,
    softphoneCallBackground,
    softphoneCallForeground,
    softphoneDeleteForeground,
    softphoneUserAvatarBackground,
    softphoneUserAvatarForeground,
  };
  static const success = 'status.success';
  static const warning = 'status.warning';
  static const error = 'status.error';
  static const dataPalette = 'data.palette';
}

class AppThemeConfig {
  const AppThemeConfig({required this.values});
  static const specializedParamsKey = 'theme.specialized_screens.v1';

  factory AppThemeConfig.withSpecializedDefaults({
    required Map<String, AppThemePaint> values,
  }) => AppThemeConfig(
    values: {
      AppThemeKey.dialplanModuleStandard: AppThemePaint.solid(
        kColorOfficialLight.withAlpha(255),
      ),
      AppThemeKey.dialplanModuleCommunication: AppThemePaint.solid(
        kColorPeterPanLight.withAlpha(255),
      ),
      AppThemeKey.dialplanModuleCondition: AppThemePaint.solid(
        kColorTinkyLight.withAlpha(255),
      ),
      AppThemeKey.dialplanModuleWaiting: AppThemePaint.solid(kColorPostalDark),
      AppThemeKey.dialplanModuleExit: AppThemePaint.solid(
        kColorCarminLight.withAlpha(255),
      ),
      AppThemeKey.softphoneHomeBackground: values[AppThemeKey.authBackground]!,
      AppThemeKey.softphoneKeypadBackground:
          values[AppThemeKey.cardBackground]!,
      AppThemeKey.softphoneKeyBackground: values[AppThemeKey.inputBackground]!,
      AppThemeKey.softphoneKeyForeground: values[AppThemeKey.brandAccent]!,
      AppThemeKey.softphoneKeySecondaryForeground:
          values[AppThemeKey.textSecondary]!,
      AppThemeKey.softphoneKeyBorder: values[AppThemeKey.borderDivider]!,
      AppThemeKey.softphoneNumberBackground:
          values[AppThemeKey.inputBackground]!,
      AppThemeKey.softphoneNumberForeground: values[AppThemeKey.brandAccent]!,
      AppThemeKey.softphoneNumberBorder: values[AppThemeKey.inputBorder]!,
      AppThemeKey.softphoneCallBackground: values[AppThemeKey.success]!,
      AppThemeKey.softphoneCallForeground:
          values[AppThemeKey.primaryActionForeground]!,
      AppThemeKey.softphoneDeleteForeground: values[AppThemeKey.brandAccent]!,
      AppThemeKey.softphoneUserAvatarBackground: const AppThemePaint(
        type: AppThemePaintType.linear,
        colors: [kColorSilentNight, kColorOfficial],
        direction: AppThemeGradientDirection.diagonalUp,
      ),
      AppThemeKey.softphoneUserAvatarForeground: AppThemePaint.solid(
        kColorSurface,
      ),
      ...values,
    },
  );

  final Map<String, AppThemePaint> values;

  static AppThemeConfig defaults() {
    // Connectiva's identity with dark navigation, light content surfaces and
    // blue accents. Container/table/dialog headers share one tonal blue gradient.
    // Derive a brighter main blue from Official with restrained saturation.
    const primary = kColorOfficialMuted;
    const navigation = kColorSilentNight;
    const dark = kColorInk;
    const pale = kColorWorkspace;
    const white = kColorSurface;
    const muted = kColorTextMuted;
    const networkHeader = AppThemePaint(
      type: AppThemePaintType.linear,
      colors: [kColorOfficialMutedDeep, kColorOfficialHeaderBright],
      direction: AppThemeGradientDirection.horizontal,
    );
    const navigationAccent = AppThemePaint(
      type: AppThemePaintType.linear,
      colors: [kColorOfficialMutedDeep, kColorOfficialMutedBright],
      direction: AppThemeGradientDirection.horizontal,
    );
    AppThemePaint solid(Color color) => AppThemePaint.solid(color);

    return AppThemeConfig.withSpecializedDefaults(
      values: {
        AppThemeKey.brandAccent: solid(primary),
        AppThemeKey.appBackground: solid(pale),
        AppThemeKey.contentSurface: solid(white),
        AppThemeKey.cardBackground: solid(white),
        AppThemeKey.textPrimary: solid(dark),
        AppThemeKey.textSecondary: solid(muted),
        AppThemeKey.borderDivider: solid(kColorOutline),
        AppThemeKey.link: solid(primary),
        AppThemeKey.menuBackground: solid(navigation),
        AppThemeKey.menuForeground: solid(white),
        AppThemeKey.menuCategoryForeground: solid(kColorWinterSky),
        AppThemeKey.menuActiveBackground: navigationAccent,
        AppThemeKey.menuActiveForeground: solid(white),
        AppThemeKey.menuLogoBackground: solid(navigation),
        AppThemeKey.menuFooterBackground: solid(navigation),
        AppThemeKey.topbarBackground: solid(navigation),
        AppThemeKey.topbarForeground: solid(white),
        AppThemeKey.tabsBackground: networkHeader,
        AppThemeKey.tabsForeground: solid(white),
        AppThemeKey.tabsActiveForeground: solid(white),
        AppThemeKey.tabsIndicator: solid(white),
        AppThemeKey.sectionHeaderBackground: networkHeader,
        AppThemeKey.sectionHeaderForeground: solid(white),
        AppThemeKey.dialogHeaderBackground: networkHeader,
        AppThemeKey.dialogHeaderForeground: solid(white),
        AppThemeKey.tableHeaderBackground: networkHeader,
        AppThemeKey.tableHeaderForeground: solid(white),
        AppThemeKey.tableSelectedBackground: solid(kColorSelection),
        AppThemeKey.inputBackground: solid(white),
        AppThemeKey.inputForeground: solid(dark),
        AppThemeKey.inputBorder: solid(kColorOutline),
        AppThemeKey.inputFocusedBorder: solid(kColorOfficial),
        AppThemeKey.primaryActionBackground: solid(kColorOfficialHeaderBright),
        AppThemeKey.primaryActionForeground: solid(white),
        AppThemeKey.secondaryActionBackground: solid(white),
        AppThemeKey.secondaryActionForeground: solid(primary),
        AppThemeKey.authBackground: const AppThemePaint(
          type: AppThemePaintType.linear,
          colors: [kColorSilentNight, kColorOfficialHeaderBright],
          direction: AppThemeGradientDirection.diagonalDown,
        ),
        AppThemeKey.authForeground: solid(white),
        AppThemeKey.dialplanCanvasBackground: solid(pale),
        AppThemeKey.success: solid(kColorPeterPan),
        AppThemeKey.warning: solid(kColorPostalDark),
        AppThemeKey.error: solid(kColorCarmin),
        AppThemeKey.dataPalette: const AppThemePaint(
          type: AppThemePaintType.palette,
          colors: [
            kColorOfficial,
            kColorPeterPan,
            kColorPostalDark,
            kColorTinky,
            kColorCarmin,
          ],
        ),
      },
    );
  }

  /// Builds every semantic theme value from one to three identity colors.
  ///
  /// Status colors deliberately keep their semantic color families. Text and
  /// icon colors are selected or adjusted to remain readable on the generated
  /// surfaces.
  factory AppThemeConfig.fromSeedColors(List<Color> seedColors) {
    if (seedColors.isEmpty || seedColors.length > 3) {
      throw ArgumentError.value(
        seedColors,
        'seedColors',
        'A theme requires between one and three colors.',
      );
    }

    final seeds = seedColors.map(_opaqueThemeColor).toList(growable: false);
    final primary = seeds.first;
    final secondary = seeds.length >= 2
        ? seeds[1]
        : _rotateThemeHue(primary, 48, lightnessDelta: 0.08);
    final tertiary = seeds.length >= 3
        ? seeds[2]
        : _rotateThemeHue(primary, -72, lightnessDelta: -0.04);
    final white = const Color(0xFFFFFFFF);
    final appBackground = _mixThemeColor(primary, white, 0.93);
    final contentSurface = _mixThemeColor(secondary, white, 0.975);
    final cardBackground = _mixThemeColor(tertiary, white, 0.985);
    final textPrimary = _themeTone(primary, 0.14, maximumSaturation: 0.22);
    final textSecondary = _themeTone(secondary, 0.36, maximumSaturation: 0.3);
    final border = _mixThemeColor(primary, white, 0.72);
    final link = _ensureThemeContrast(primary, contentSurface);
    final chrome = _themePaint(seeds);
    final chromeForeground = _readableThemeColor(seeds);
    final menuColors = seeds
        .map((color) => _themeTone(color, 0.2, maximumSaturation: 0.65))
        .toList(growable: false);
    final menu = _themePaint(menuColors);
    final menuForeground = _readableThemeColor(menuColors);
    final mutedMenuForeground = _mixThemeColor(
      menuColors.first,
      menuForeground,
      0.7,
    );
    final activeColors = seeds.length == 1
        ? [primary]
        : seeds.toList(growable: false);
    final activeForeground = _readableThemeColor(activeColors);
    final primaryActionForeground = _readableThemeColor([primary]);
    final secondaryActionForeground = _ensureThemeContrast(
      primary,
      contentSurface,
    );
    final selectedBackground = _mixThemeColor(primary, white, 0.8);
    final dialplanBackground = _mixThemeColor(tertiary, white, 0.92);
    final success = const Color(0xFF008E72);
    final warning = const Color(0xFFD68100);
    final error = const Color(0xFFC92A2A);

    AppThemePaint solid(Color color) => AppThemePaint.solid(color);

    return AppThemeConfig.withSpecializedDefaults(
      values: {
        AppThemeKey.brandAccent: solid(primary),
        AppThemeKey.appBackground: solid(appBackground),
        AppThemeKey.contentSurface: solid(contentSurface),
        AppThemeKey.cardBackground: solid(cardBackground),
        AppThemeKey.textPrimary: solid(textPrimary),
        AppThemeKey.textSecondary: solid(textSecondary),
        AppThemeKey.borderDivider: solid(border),
        AppThemeKey.link: solid(link),
        AppThemeKey.menuBackground: menu,
        AppThemeKey.menuForeground: solid(menuForeground),
        AppThemeKey.menuCategoryForeground: solid(mutedMenuForeground),
        AppThemeKey.menuActiveBackground: _themePaint(activeColors),
        AppThemeKey.menuActiveForeground: solid(activeForeground),
        AppThemeKey.menuLogoBackground: menu,
        AppThemeKey.menuFooterBackground: menu,
        AppThemeKey.topbarBackground: chrome,
        AppThemeKey.topbarForeground: solid(chromeForeground),
        AppThemeKey.tabsBackground: chrome,
        AppThemeKey.tabsForeground: solid(
          _mixThemeColor(seeds.first, chromeForeground, 0.72),
        ),
        AppThemeKey.tabsActiveForeground: solid(chromeForeground),
        AppThemeKey.tabsIndicator: solid(chromeForeground),
        AppThemeKey.sectionHeaderBackground: chrome,
        AppThemeKey.sectionHeaderForeground: solid(chromeForeground),
        AppThemeKey.dialogHeaderBackground: chrome,
        AppThemeKey.dialogHeaderForeground: solid(chromeForeground),
        AppThemeKey.tableHeaderBackground: chrome,
        AppThemeKey.tableHeaderForeground: solid(chromeForeground),
        AppThemeKey.tableSelectedBackground: solid(selectedBackground),
        AppThemeKey.inputBackground: solid(contentSurface),
        AppThemeKey.inputForeground: solid(textPrimary),
        AppThemeKey.inputBorder: solid(border),
        AppThemeKey.inputFocusedBorder: solid(
          _ensureThemeContrast(primary, contentSurface, minimumRatio: 3),
        ),
        AppThemeKey.primaryActionBackground: solid(primary),
        AppThemeKey.primaryActionForeground: solid(primaryActionForeground),
        AppThemeKey.secondaryActionBackground: solid(contentSurface),
        AppThemeKey.secondaryActionForeground: solid(secondaryActionForeground),
        AppThemeKey.authBackground: _themePaint([
          menuColors.first,
          ...seeds.skip(1),
        ]),
        AppThemeKey.authForeground: solid(
          _readableThemeColor([menuColors.first, ...seeds.skip(1)]),
        ),
        AppThemeKey.dialplanCanvasBackground: solid(dialplanBackground),
        AppThemeKey.success: solid(success),
        AppThemeKey.warning: solid(warning),
        AppThemeKey.error: solid(error),
        AppThemeKey.dataPalette: AppThemePaint(
          type: AppThemePaintType.palette,
          colors: [primary, secondary, tertiary, success, warning, error],
        ),
      },
    );
  }

  AppThemePaint paint(String key) =>
      values[key] ?? AppThemeConfig.defaults().values[key]!;

  Color color(String key) => paint(key).color;

  AppThemeConfig withPaint(String key, AppThemePaint paint) =>
      AppThemeConfig(values: {...values, key: paint});

  Map<String, dynamic> toJson() => {
    'version': 2,
    'values': {
      for (final entry in values.entries)
        if (!AppThemeKey.specializedKeys.contains(entry.key))
          entry.key: entry.value.toJson(),
    },
    if (values.keys.any(AppThemeKey.specializedKeys.contains))
      'params': [
        {
          'key': specializedParamsKey,
          'val': jsonEncode({
            'version': 1,
            'values': {
              for (final entry in values.entries)
                if (AppThemeKey.specializedKeys.contains(entry.key))
                  entry.key: entry.value.toJson(),
            },
          }),
        },
      ],
  };

  static Map<String, dynamic> _readValues(Map<String, dynamic> document) {
    final result = Map<String, dynamic>.from(document['values'] as Map);
    final params = document['params'];
    if (params is! List) return result;
    var found = false;
    for (final param in params) {
      if (param is! Map || param['key'] != specializedParamsKey) continue;
      if (found || param['val'] is! String)
        throw const FormatException('Invalid specialized theme parameters');
      found = true;
      final extension = jsonDecode(param['val'] as String);
      if (extension is! Map ||
          extension['version'] != 1 ||
          extension['values'] is! Map)
        throw const FormatException('Unsupported specialized theme document');
      final paints = Map<String, dynamic>.from(extension['values'] as Map);
      if (!AppThemeKey.specializedKeys.containsAll(paints.keys))
        throw const FormatException('Unknown specialized theme role');
      for (final entry in paints.entries) {
        if (entry.value is! Map)
          throw const FormatException('Invalid specialized theme paint');
        _parseCompleteThemePaint(
          entry.key,
          Map<String, dynamic>.from(entry.value as Map),
        );
      }
      result.addAll(paints);
    }
    return result;
  }

  factory AppThemeConfig.fromJson(Map<String, dynamic> json) {
    final defaults = AppThemeConfig.defaults();
    if (json['values'] == null) return defaults;
    final rawValues = _readValues(json);
    return AppThemeConfig.withSpecializedDefaults(
      values: {
        for (final entry in defaults.values.entries)
          if (!AppThemeKey.specializedKeys.contains(entry.key))
            entry.key: entry.value,
        ...rawValues.map(
          (key, value) => MapEntry(
            key,
            AppThemePaint.fromJson(Map<String, dynamic>.from(value as Map)),
          ),
        ),
      },
    );
  }

  /// Parses the complete version 2 contract returned by a theme extraction
  /// service. Unlike [AppThemeConfig.fromJson], this does not silently fill in
  /// missing semantic values with defaults.
  factory AppThemeConfig.fromCompleteJson(
    Map<String, dynamic> json, {
    bool requireSpecializedValues = false,
  }) {
    if (json['version'] != 2) {
      throw const FormatException('Unsupported theme version');
    }

    if (json['values'] is! Map) {
      throw const FormatException('Missing theme values');
    }
    final rawValues = _readValues(json);

    final expectedKeys = AppThemeConfig.defaults().values.keys.toSet();
    final requiredKeys = requireSpecializedValues
        ? expectedKeys
        : expectedKeys.difference(AppThemeKey.specializedKeys);
    final receivedKeys = rawValues.keys.map((key) => key.toString()).toSet();
    if (!receivedKeys.containsAll(requiredKeys) ||
        !expectedKeys.containsAll(receivedKeys)) {
      throw const FormatException('Incomplete theme values');
    }

    return AppThemeConfig.withSpecializedDefaults(
      values: {
        for (final key in receivedKeys)
          key: _parseCompleteThemePaint(
            key,
            Map<String, dynamic>.from(rawValues[key] as Map),
          ),
      },
    );
  }
}

AppThemePaint _parseCompleteThemePaint(String key, Map<String, dynamic> json) {
  final typeName = json['type'];
  if (typeName is! String ||
      !AppThemePaintType.values.any((type) => type.name == typeName)) {
    throw const FormatException('Invalid theme paint type');
  }

  final rawColors = json['colors'];
  if (rawColors is! List) {
    throw const FormatException('Invalid theme paint colors');
  }
  if (rawColors.any(
    (color) =>
        color is! String || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(color),
  )) {
    throw const FormatException('Invalid theme paint color');
  }

  final direction = json['direction'];
  if (direction != null &&
      (direction is! String ||
          !const {
            'horizontal',
            'vertical',
            'diagonal_down',
            'diagonal_up',
            'center',
          }.contains(direction))) {
    throw const FormatException('Invalid theme paint direction');
  }

  final type = AppThemePaintType.values.byName(typeName);
  if (AppThemeKey.specializedKeys.contains(key) &&
      !key.endsWith('.background') &&
      type != AppThemePaintType.solid) {
    throw const FormatException(
      'Specialized foregrounds and module families must be solid',
    );
  }
  final colorCount = rawColors.length;
  final validShape = switch (type) {
    AppThemePaintType.solid => colorCount == 1 && direction == null,
    AppThemePaintType.linear =>
      colorCount >= 2 &&
          colorCount <= 3 &&
          direction != null &&
          direction != 'center',
    AppThemePaintType.radial =>
      colorCount >= 2 &&
          colorCount <= 3 &&
          (direction == null || direction == 'center'),
    AppThemePaintType.palette =>
      key == AppThemeKey.dataPalette &&
          colorCount >= 3 &&
          colorCount <= 8 &&
          direction == null,
  };
  if (!validShape) throw const FormatException('Invalid theme paint shape');

  return AppThemePaint.fromJson(json);
}

AppThemePaint _themePaint(List<Color> colors) => colors.length == 1
    ? AppThemePaint.solid(colors.first)
    : AppThemePaint(
        type: AppThemePaintType.linear,
        colors: colors,
        direction: AppThemeGradientDirection.horizontal,
      );

Color _opaqueThemeColor(Color color) =>
    Color(0xFF000000 | (color.toARGB32() & 0xFFFFFF));

Color _mixThemeColor(Color first, Color second, double amount) =>
    _opaqueThemeColor(Color.lerp(first, second, amount)!);

Color _themeTone(Color color, double lightness, {double? maximumSaturation}) {
  final hsl = HSLColor.fromColor(color);
  return hsl
      .withSaturation(
        maximumSaturation == null
            ? hsl.saturation
            : hsl.saturation.clamp(0, maximumSaturation),
      )
      .withLightness(lightness.clamp(0.02, 0.98))
      .toColor();
}

Color _rotateThemeHue(
  Color color,
  double degrees, {
  double lightnessDelta = 0,
}) {
  final hsl = HSLColor.fromColor(color);
  return hsl
      .withHue((hsl.hue + degrees) % 360)
      .withLightness((hsl.lightness + lightnessDelta).clamp(0.12, 0.88))
      .toColor();
}

Color _readableThemeColor(Iterable<Color> backgrounds) {
  const light = Color(0xFFF9FBFC);
  const dark = Color(0xFF172126);
  final colors = backgrounds.toList(growable: false);
  final lightRatio = colors
      .map((color) => _themeContrastRatio(light, color))
      .reduce((a, b) => a < b ? a : b);
  final darkRatio = colors
      .map((color) => _themeContrastRatio(dark, color))
      .reduce((a, b) => a < b ? a : b);
  return lightRatio >= darkRatio ? light : dark;
}

Color _ensureThemeContrast(
  Color foreground,
  Color background, {
  double minimumRatio = 4.5,
}) {
  if (_themeContrastRatio(foreground, background) >= minimumRatio) {
    return foreground;
  }
  final hsl = HSLColor.fromColor(foreground);
  final lighten = background.computeLuminance() < 0.45;
  for (var step = 1; step <= 20; step++) {
    final amount = step / 20;
    final lightness = lighten
        ? hsl.lightness + ((0.98 - hsl.lightness) * amount)
        : hsl.lightness * (1 - amount);
    final candidate = hsl.withLightness(lightness).toColor();
    if (_themeContrastRatio(candidate, background) >= minimumRatio) {
      return candidate;
    }
  }
  return _readableThemeColor([background]);
}

double _themeContrastRatio(Color first, Color second) {
  final firstLuminance = first.computeLuminance();
  final secondLuminance = second.computeLuminance();
  final lighter = firstLuminance > secondLuminance
      ? firstLuminance
      : secondLuminance;
  final darker = firstLuminance > secondLuminance
      ? secondLuminance
      : firstLuminance;
  return (lighter + 0.05) / (darker + 0.05);
}

class AppThemeCache {
  const AppThemeCache({
    required this.theme,
    required this.domain,
    required this.context,
    required this.updatedAt,
    this.sourceContext,
    this.inherited = false,
  });

  final AppThemeConfig theme;
  final String domain;
  final String context;
  final DateTime updatedAt;
  final String? sourceContext;
  final bool inherited;

  Map<String, dynamic> toJson() => {
    'theme': theme.toJson(),
    'domain': domain,
    'context': context,
    'updated_at': updatedAt.toUtc().toIso8601String(),
    if (sourceContext != null) 'source_context': sourceContext,
    'inherited': inherited,
  };

  factory AppThemeCache.fromJson(Map<String, dynamic> json) => AppThemeCache(
    theme: AppThemeConfig.fromJson(
      Map<String, dynamic>.from(json['theme'] as Map),
    ),
    domain: json['domain'] as String,
    context: json['context'] as String? ?? 'default',
    updatedAt: DateTime.parse(json['updated_at'] as String),
    sourceContext: json['source_context'] as String?,
    inherited: json['inherited'] as bool? ?? false,
  );
}
