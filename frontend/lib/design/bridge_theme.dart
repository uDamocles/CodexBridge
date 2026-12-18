import 'package:flutter/material.dart';

import 'app_theme.dart';

export 'app_theme.dart';
export 'cake_colors.dart';

const bridgeToolbarHeight = 60.0;

// Shares Cake's semantic paints; no dependency on a neighbouring checkout.
ThemeData bridgeTheme({AppThemeConfig? config}) {
  final paints = config ?? AppThemeConfig.defaults();
  Color color(String key) => paints.values[key]!.color;
  final surface = color(AppThemeKey.contentSurface);
  final ink = color(AppThemeKey.textPrimary);
  final outline = color(AppThemeKey.borderDivider);
  final primary = color(AppThemeKey.primaryActionBackground);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: color(AppThemeKey.brandAccent),
        brightness: surface.computeLuminance() < 0.3
            ? Brightness.dark
            : Brightness.light,
      ).copyWith(
        primary: primary,
        onPrimary: color(AppThemeKey.primaryActionForeground),
        surface: surface,
        onSurface: ink,
        onSurfaceVariant: color(AppThemeKey.textSecondary),
        surfaceContainerLow: color(AppThemeKey.cardBackground),
        outline: outline,
        outlineVariant: outline,
        error: color(AppThemeKey.error),
      );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  return ThemeData(
    useMaterial3: true,
    fontFamily: 'Nunito',
    colorScheme: scheme,
    extensions: [AppThemeData(paints)],
    scaffoldBackgroundColor: color(AppThemeKey.appBackground),
    appBarTheme: AppBarTheme(
      backgroundColor: color(AppThemeKey.topbarBackground),
      foregroundColor: color(AppThemeKey.topbarForeground),
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      toolbarHeight: bridgeToolbarHeight,
      titleSpacing: 20,
    ),
    cardTheme: CardThemeData(
      color: color(AppThemeKey.cardBackground),
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: shape.copyWith(side: BorderSide(color: outline)),
      clipBehavior: Clip.antiAlias,
    ),
    listTileTheme: ListTileThemeData(
      shape: shape,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: color(AppThemeKey.appBackground),
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 720),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: color(AppThemeKey.inputBackground),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: color(AppThemeKey.inputBorder)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(
          color: color(AppThemeKey.inputFocusedBorder),
          width: 2,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        shape: shape,
        textStyle: const TextStyle(
          fontFamily: 'Nunito',
          fontWeight: FontWeight.w800,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: shape,
      ),
    ),
    dividerTheme: DividerThemeData(color: outline, thickness: 1),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: shape,
    ),
  );
}

extension CakeThemeContext on BuildContext {
  AppThemeConfig get cakeTheme =>
      Theme.of(this).extension<AppThemeData>()?.config ??
      AppThemeConfig.defaults();
  Color cakeColor(String key) => cakeTheme.values[key]!.color;
}

ButtonStyle cakeMenuItemStyle(BuildContext context) => MenuItemButton.styleFrom(
  minimumSize: const Size(0, 48),
  padding: const EdgeInsets.symmetric(horizontal: 12),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
  overlayColor: context.cakeColor(AppThemeKey.brandAccent),
);

MenuStyle cakeDropdownMenuStyle(BuildContext context) => MenuStyle(
  padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
  backgroundColor: WidgetStatePropertyAll(
    context.cakeColor(AppThemeKey.cardBackground),
  ),
  surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
  elevation: const WidgetStatePropertyAll(5),
  shadowColor: const WidgetStatePropertyAll(Color(0x30233648)),
  side: WidgetStatePropertyAll(
    BorderSide(color: context.cakeColor(AppThemeKey.borderDivider)),
  ),
  shape: WidgetStatePropertyAll(
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
  ),
);

class CakeIconTitle extends StatelessWidget {
  const CakeIconTitle({
    super.key,
    required this.icon,
    required this.title,
    this.style,
    this.iconColor,
    this.iconSize = 28,
  });

  final IconData icon;
  final String title;
  final TextStyle? style;
  final Color? iconColor;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(
        text: title,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    final lineHeight = painter.preferredLineHeight;
    painter.dispose();
    // Center on the first text line, including when a long title wraps.
    final iconTop = ((lineHeight - iconSize) / 2).clamp(0.0, double.infinity);
    final textTop = ((iconSize - lineHeight) / 2).clamp(0.0, double.infinity);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: iconTop),
          child: Icon(icon, size: iconSize, color: iconColor),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Padding(
            padding: EdgeInsets.only(top: textTop),
            child: Text(title, style: style),
          ),
        ),
      ],
    );
  }
}

class CakeDialogHeader extends StatelessWidget {
  const CakeDialogHeader({
    super.key,
    required this.title,
    required this.icon,
    required this.onClose,
    required this.closeTooltip,
  });

  final String title;
  final IconData icon;
  final VoidCallback? onClose;
  final String closeTooltip;

  @override
  Widget build(BuildContext context) {
    final foreground = context.cakeColor(AppThemeKey.dialogHeaderForeground);
    return Ink(
      decoration: context.cakeTheme.values[AppThemeKey.dialogHeaderBackground]!
          .decoration(),
      padding: const EdgeInsets.fromLTRB(20, 10, 10, 10),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: CakeIconTitle(
                title: title,
                icon: icon,
                iconSize: 22,
                iconColor: foreground,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: foreground,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: closeTooltip,
            color: foreground,
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}

/// Cake's icon landmark adapted to Material icons used by Bridge.
class CakeIconBadge extends StatelessWidget {
  const CakeIconBadge({
    super.key,
    required this.icon,
    this.foreground,
    this.background,
  });

  final IconData icon;
  final Color? foreground;
  final Color? background;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color:
            background ??
            context.cakeColor(AppThemeKey.tableSelectedBackground),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        icon,
        size: 22,
        color: foreground ?? context.cakeColor(AppThemeKey.brandAccent),
      ),
    ),
  );
}

class CodexBridgeBrand extends StatelessWidget {
  const CodexBridgeBrand({super.key});

  static const iconAsset = 'assets/branding/codex_bridge_icon.png';

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: 'Codex Bridge by Connectiva',
    image: true,
    excludeSemantics: true,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset(
            iconAsset,
            width: 31,
            height: 31,
            filterQuality: FilterQuality.medium,
          ),
          const SizedBox(width: 10),
          const Text.rich(
            TextSpan(
              style: TextStyle(
                inherit: false,
                fontFamily: 'Nunito',
                color: Colors.white,
                height: 1,
              ),
              children: [
                TextSpan(
                  text: 'Codex Bridge\n',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    fontVariations: [FontVariation('wght', 850)],
                  ),
                ),
                TextSpan(
                  text: 'by Connectiva',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    fontVariations: [FontVariation('wght', 750)],
                  ),
                ),
              ],
            ),
            textScaler: TextScaler.noScaling,
            maxLines: 2,
          ),
        ],
      ),
    ),
  );
}
