import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/appearance.dart';
import '../bridge_controller.dart';
import '../project_folders.dart';
import 'preferences_workspace.dart';
import '../design/bridge_theme.dart';
import '../localization/bridge_language.dart';

class GeneralPreferences extends StatefulWidget {
  const GeneralPreferences({
    super.key,
    this.appearance,
    this.language,
    this.controller,
    this.connectionId,
  });
  final BridgeController? controller;
  final String? connectionId;
  final BridgeAppearance? appearance;
  final BridgeLanguage? language;

  @override
  State<GeneralPreferences> createState() => _GeneralPreferencesState();
}

class _GeneralPreferencesState extends State<GeneralPreferences> {
  bool saveError = false;

  Future<void> _apply(Future<void> Function() save) async {
    try {
      await save();
      if (mounted) setState(() => saveError = false);
    } on Object {
      if (mounted) setState(() => saveError = true);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.appearance, widget.language]),
    builder: (context, _) => PreferencePage(
      'general',
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
            final language = PreferenceSection(
              icon: Icons.language_rounded,
              title: context.tr('Langue'),
              children: [
                Flexible(
                  child: Center(
                    child: _LanguagePicker(
                      code: widget.language?.code ?? 'fr',
                      onSelected: widget.language == null
                          ? null
                          : (value) => _apply(
                              () => widget.language!.setLanguage(value),
                            ),
                    ),
                  ),
                ),
              ],
            );
            final appearance = PreferenceSection(
              icon: Icons.contrast_rounded,
              title: context.tr('Apparence'),
              children: [
                Flexible(
                  child: Center(
                    child: _ThemeSwitch(
                      dark: widget.appearance?.darkMode ?? false,
                      onChanged: widget.appearance == null
                          ? null
                          : (dark) => _apply(
                              () => widget.appearance!.setDarkMode(dark),
                            ),
                    ),
                  ),
                ),
              ],
            );
            // Use the space left by the preferences sidebar, including
            // when resizing a desktop window or enlarging the text.
            final factor = scale < 1 ? 1.0 : scale;
            if (constraints.maxWidth >= 580 * factor) {
              return Table(
                defaultVerticalAlignment:
                    TableCellVerticalAlignment.intrinsicHeight,
                columnWidths: {
                  1: const FixedColumnWidth(20),
                  2: FixedColumnWidth(250 * factor),
                },
                children: [
                  TableRow(
                    children: [language, const SizedBox.shrink(), appearance],
                  ),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [language, const SizedBox(height: 16), appearance],
            );
          },
        ),
        if (widget.controller != null && widget.connectionId != null) ...[
          PreferenceSection(
            icon: Icons.archive_outlined,
            title: context.tr('Archivage des conversations'),
            children: [
              ArchivePreferences(
                key: ValueKey(widget.connectionId),
                controller: widget.controller!,
                connectionId: widget.connectionId!,
              ),
            ],
          ),
          ListenableBuilder(
            listenable: widget.controller!,
            builder: (context, _) {
              final percent = widget.controller!.weeklyReserve(
                widget.connectionId!,
              );
              if (percent == null) return const SizedBox.shrink();
              return _WeeklyReserve(
                key: ValueKey(widget.connectionId),
                controller: widget.controller!,
                id: widget.connectionId!,
                initial: percent,
              );
            },
          ),
          PreferenceSection(
            icon: Icons.folder_outlined,
            title: context.tr('Dossiers de projets'),
            children: [
              ProjectRootPreferences(
                key: ValueKey(widget.connectionId),
                controller: widget.controller!,
                connectionId: widget.connectionId!,
              ),
            ],
          ),
        ],
        if (saveError)
          Text(
            context.tr(
              'Le réglage est appliqué mais n’a pas pu être enregistré. Réessayez.',
            ),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
  );
}

class _ThemeSwitch extends StatelessWidget {
  const _ThemeSwitch({required this.dark, required this.onChanged});
  final bool dark;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final accent = context.cakeColor(AppThemeKey.brandAccent);
    Widget label(bool value, String text) => Expanded(
      child: ExcludeSemantics(
        child: TextButton(
          onPressed: onChanged == null ? null : () => onChanged!(value),
          style: TextButton.styleFrom(
            foregroundColor: dark == value
                ? accent
                : context.cakeColor(AppThemeKey.textSecondary),
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 4),
          ),
          child: Text(
            context.tr(text),
            style: TextStyle(
              fontWeight: dark == value ? FontWeight.w800 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
    return Row(
      children: [
        label(false, 'Clair'),
        Semantics(
          label: context.tr('Sombre'),
          child: Switch(
            key: const Key('appearance-switch'),
            value: dark,
            onChanged: onChanged,
            thumbIcon: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected)
                  ? const Icon(
                      CupertinoIcons.moon_stars_fill,
                      size: 16,
                      color: Color(0xffd5ecff),
                    )
                  : const Icon(
                      CupertinoIcons.sun_max_fill,
                      size: 18,
                      color: Color(0xffefb000),
                    ),
            ),
            inactiveTrackColor: context.cakeColor(
              AppThemeKey.tableSelectedBackground,
            ),
            inactiveThumbColor: context.cakeColor(AppThemeKey.cardBackground),
            activeTrackColor: accent,
            activeThumbColor: context.cakeColor(AppThemeKey.topbarBackground),
            trackOutlineColor: WidgetStatePropertyAll(
              dark ? accent : context.cakeColor(AppThemeKey.borderDivider),
            ),
          ),
        ),
        label(true, 'Sombre'),
      ],
    );
  }
}

class _LanguagePicker extends StatelessWidget {
  const _LanguagePicker({required this.code, this.onSelected});

  final String code;
  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context) {
    final labels =
        bridgeLanguageNames.entries
            .map((e) => MapEntry(e.key, context.tr(e.value)))
            .toList()
          ..sort(
            (a, b) =>
                normalizeSearchText(a.value)
                    .compareTo(normalizeSearchText(b.value)),
          );
    Widget indicator(IconData arrow) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [_LanguageFlag(code), const SizedBox(width: 8), Icon(arrow)],
    );
    return DropdownMenu<String>(
      key: ValueKey('language-selector-$code'),
      enabled: onSelected != null,
      initialSelection: code,
      selectOnly: true,
      expandedInsets: EdgeInsets.zero,
      label: Text(context.tr('Langue de l’application')),
      trailingIcon: indicator(Icons.arrow_drop_down),
      selectedTrailingIcon: indicator(Icons.arrow_drop_up),
      inputDecorationTheme: Theme.of(context).inputDecorationTheme,
      menuStyle: cakeDropdownMenuStyle(context),
      alignmentOffset: const Offset(0, 4),
      dropdownMenuEntries: [
        for (final entry in labels)
          DropdownMenuEntry(
            value: entry.key,
            label: entry.value,
            trailingIcon: _LanguageFlag(entry.key),
            style: cakeMenuItemStyle(context),
          ),
      ],
      onSelected: (value) {
        if (value != null && value != code) onSelected?.call(value);
      },
    );
  }
}

class _LanguageFlag extends StatelessWidget {
  const _LanguageFlag(this.code);
  final String code;

  @override
  Widget build(BuildContext context) => ClipRRect(
    key: ValueKey('language-flag-$code'),
    borderRadius: BorderRadius.circular(3),
    child: CustomPaint(size: const Size(32, 24), painter: _FlagPainter(code)),
  );
}

// Draw just the two flags locally, including on platforms without flag emoji.
class _FlagPainter extends CustomPainter {
  const _FlagPainter(this.code);
  final String code;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    canvas.scale(size.width / 32, size.height / 24);
    if (code == 'de' || code == 'nl' || code == 'es') {
      final colors = switch (code) {
        'de' => const [Colors.black, Color(0xffdd0000), Color(0xffffce00)],
        'es' => const [Color(0xffaa151b), Color(0xfff1bf00), Color(0xffaa151b)],
        _ => const [Color(0xffae1c28), Colors.white, Color(0xff21468b)],
      };
      final height = code == 'es' ? 6.0 : 8.0;
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 32, 24),
        paint..color = colors[1],
      );
      canvas.drawRect(
        Rect.fromLTWH(0, 0, 32, height),
        paint..color = colors.first,
      );
      canvas.drawRect(
        Rect.fromLTWH(0, 24 - height, 32, height),
        paint..color = colors.last,
      );
      return;
    }
    if (code == 'fr' || code == 'it') {
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 32, 24),
        paint..color = Colors.white,
      );
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 32 / 3, 24),
        paint
          ..color = code == "it"
              ? const Color(0xff009246)
              : const Color(0xff002654),
      );
      canvas.drawRect(
        const Rect.fromLTWH(64 / 3, 0, 32 / 3, 24),
        paint
          ..color = code == "it"
              ? const Color(0xffce2b37)
              : const Color(0xffed2939),
      );
      return;
    }
    const red = Color(0xffc8102e);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 32, 24),
      paint..color = const Color(0xff012169),
    );
    paint
      ..color = Colors.white
      ..strokeWidth = 5;
    canvas.drawLine(Offset.zero, const Offset(32, 24), paint);
    canvas.drawLine(const Offset(0, 24), const Offset(32, 0), paint);
    paint
      ..color = red
      ..strokeWidth = 1.6;
    for (var i = 0; i < 2; i++) {
      canvas.drawLine(const Offset(-1, -2), const Offset(16, 10.75), paint);
      canvas.drawLine(const Offset(-1, 23.5), const Offset(16, 10.75), paint);
      canvas.translate(32, 24);
      canvas.scale(-1, -1);
    }
    for (final (color, width) in [(Colors.white, 8.0), (red, 4.8)]) {
      paint
        ..color = color
        ..strokeWidth = width;
      canvas.drawLine(const Offset(16, 0), const Offset(16, 24), paint);
      canvas.drawLine(const Offset(0, 12), const Offset(32, 12), paint);
    }
  }

  @override
  bool shouldRepaint(_FlagPainter oldDelegate) => oldDelegate.code != code;
}

class _WeeklyReserve extends StatefulWidget {
  const _WeeklyReserve({
    super.key,
    required this.controller,
    required this.id,
    required this.initial,
  });
  final BridgeController controller;
  final String id;
  final int initial;
  @override
  State<_WeeklyReserve> createState() => _WeeklyReserveState();
}

class _WeeklyReserveState extends State<_WeeklyReserve> {
  String display(int v) => v == 0 ? '' : v.toString();
  late final field = TextEditingController(text: display(widget.initial));
  bool busy = false;
  bool failed = false;

  @override
  void didUpdateWidget(_WeeklyReserve oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initial != oldWidget.initial &&
        field.text == display(oldWidget.initial)) {
      field.text = display(widget.initial);
    }
  }

  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  Future<void> save(int percent) async {
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      await widget.controller.saveWeeklyReserve(widget.id, percent);
      if (mounted) field.text = display(percent);
    } on Object {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = int.tryParse(field.text) ?? 0;
    final valid = value <= 100;
    final changed = value != widget.initial;
    return PreferenceSection(
      icon: Icons.speed_rounded,
      title: context.tr('Réserve hebdomadaire'),
      description: context.tr(
        'Le Bridge suspend les nouveaux envois au seuil choisi ou si le quota est inconnu. Les tours en cours et le terminal restent actifs. Laissez vide pour désactiver.',
      ),
      action: TextField(
        key: const Key('weekly-reserve'),
        controller: field,
        enabled: !busy,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(3),
        ],
        onChanged: (_) => setState(() => failed = false),
        onSubmitted: valid && changed ? (_) => save(value) : null,
        decoration: InputDecoration(
          labelText: context.tr('Minimum restant'),
          hintText: context.tr('Désactivé'),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          suffixText: '%',
          suffixIcon: changed && valid
              ? IconButton(
                  key: const Key('save-weekly-reserve'),
                  tooltip: context.tr('Enregistrer'),
                  icon: const Icon(Icons.check_rounded),
                  onPressed: busy ? null : () => save(value),
                )
              : null,
          errorText: !valid
              ? '0 – 100 %'
              : failed
              ? context.tr('Échec de l’enregistrement du seuil.')
              : null,
        ),
      ),
    );
  }
}
