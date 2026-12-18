import 'package:flutter/material.dart';

import '../design/bridge_theme.dart';
import '../localization/bridge_language.dart';

enum PreferenceTab {
  general('Général', Icons.tune_rounded),
  connection('Connexion', Icons.link_rounded),
  activity('Notifications et activité', Icons.notifications_outlined),
  maintenance('Maintenance', Icons.build_circle_outlined),
  documentation('Documentation', Icons.menu_book_outlined);

  const PreferenceTab(this.title, this.icon);
  final String title;
  final IconData icon;
}

/// Cake-style sidebar on wide screens; a section list and back navigation on
/// compact screens. The documentation entry stays at the bottom of the menu.
class PreferencesWorkspace extends StatefulWidget {
  const PreferencesWorkspace({
    super.key,
    required this.initialTab,
    required this.children,
    this.openInitialTab = false,
  });

  final PreferenceTab initialTab;
  final Map<PreferenceTab, Widget> children;
  final bool openInitialTab;

  @override
  State<PreferencesWorkspace> createState() => PreferencesWorkspaceState();
}

class PreferencesWorkspaceState extends State<PreferencesWorkspace> {
  late PreferenceTab selected = widget.children.containsKey(widget.initialTab)
      ? widget.initialTab
      : PreferenceTab.general;
  late bool compactDetail = widget.openInitialTab;
  LocalHistoryEntry? detailHistory;

  void close<T>([T? result]) {
    detailHistory?.remove();
    Navigator.of(context).pop(result);
  }

  void _select(PreferenceTab tab, bool wide) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      selected = tab;
      compactDetail = true;
    });
    if (!wide && detailHistory == null) {
      detailHistory = LocalHistoryEntry(
        onRemove: () {
          detailHistory = null;
          if (mounted) setState(() => compactDetail = false);
        },
      );
      ModalRoute.of(context)?.addLocalHistoryEntry(detailHistory!);
    }
  }

  Widget _item(PreferenceTab tab, bool wide) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
    child: ListTile(
      key: Key('preferences-tab-${tab.name}'),
      selected: wide && selected == tab,
      textColor: context.cakeColor(AppThemeKey.menuForeground),
      iconColor: context.cakeColor(AppThemeKey.menuForeground),
      selectedTileColor: context.cakeColor(AppThemeKey.tableSelectedBackground),
      selectedColor: context.cakeColor(AppThemeKey.brandAccent),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      horizontalTitleGap: 12,
      minLeadingWidth: 24,
      leading: Icon(tab.icon, size: 22),
      title: Text(context.tr(tab.title)),
      trailing: wide ? null : const Icon(Icons.chevron_right_rounded),
      onTap: () => _select(tab, wide),
    ),
  );

  Widget _menu(bool wide) => Material(
    color: context.cakeColor(AppThemeKey.menuBackground),
    child: SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.only(top: wide ? 22 : 14),
              children: [
                for (final tab in widget.children.keys)
                  if (tab != PreferenceTab.documentation) _item(tab, wide),
              ],
            ),
          ),
          const Divider(indent: 24, endIndent: 24),
          _item(PreferenceTab.documentation, wide),
          const SizedBox(height: 12),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
      final wide = constraints.maxWidth >= 860 * scale;
      final detail = wide || compactDetail;
      return Scaffold(
        appBar: AppBar(
          titleSpacing: 8,
          title: Text(
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
            context.tr(detail ? selected.title : 'Préférences'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          leading: BackButton(
            key: const Key('preferences-back-button'),
            onPressed: () {
              if (!wide && compactDetail) {
                if (detailHistory != null) {
                  detailHistory!.remove();
                } else {
                  setState(() => compactDetail = false);
                }
              } else {
                Navigator.maybePop(context);
              }
            },
          ),
          actions: [
            if (detail && !wide)
              IconButton(
                tooltip: context.tr('Fermer les préférences'),
                icon: const Icon(Icons.close_rounded),
                onPressed: close,
              ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide) SizedBox(width: 268 * scale, child: _menu(true)),
              Expanded(
                child: Stack(
                  children: [
                    Offstage(
                      offstage: !detail,
                      child: IndexedStack(
                        index: widget.children.keys.toList().indexOf(selected),
                        sizing: StackFit.expand,
                        children: [
                          for (final entry in widget.children.entries)
                            TickerMode(
                              enabled: detail && entry.key == selected,
                              child: ExcludeFocus(
                                excluding: !detail || entry.key != selected,
                                child: entry.value,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (!detail) Positioned.fill(child: _menu(false)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Each tab keeps its own scroll position, but shares the same content column.
class PreferencePage extends StatelessWidget {
  const PreferencePage(
    this.id, {
    super.key,
    required this.children,
    this.controller,
  });
  final String id;
  final List<Widget> children;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final compact = box.maxWidth < 600;
      final theme = Theme.of(context);
      return OutlinedButtonTheme(
        data: OutlinedButtonThemeData(
          style: (theme.outlinedButtonTheme.style ?? const ButtonStyle()).merge(
            OutlinedButton.styleFrom(
              foregroundColor: context.cakeColor(AppThemeKey.brandAccent),
              textStyle: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        child: SingleChildScrollView(
          controller: controller,
          key: PageStorageKey('preferences-$id-scroll'),
          padding: EdgeInsets.fromLTRB(
            compact ? 12 : 24,
            compact ? 16 : 24,
            compact ? 12 : 24,
            24,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: compact ? 16 : 20,
                children: children,
              ),
            ),
          ),
        ),
      );
    },
  );
}

class PreferenceSection extends StatelessWidget {
  const PreferenceSection({
    super.key,
    required this.icon,
    required this.title,
    this.description,
    this.children = const [],
    this.action,
    this.danger = false,
  });

  final IconData icon;
  final String title;
  final String? description;
  final List<Widget> children;
  final Widget? action;
  final bool danger;

  static EdgeInsets inset(BuildContext context) =>
      EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 16 : 20);

  static Color dangerForeground(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const Color(0xffffb4ab)
      : kColorCakeRed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Semantics(
          header: true,
          child: CakeIconTitle(
            icon: icon,
            title: title,
            iconSize: 22,
            iconColor: danger
                ? dangerForeground(context)
                : context.cakeColor(AppThemeKey.brandAccent),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        if (description != null)
          Text(
            description!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: context.cakeColor(AppThemeKey.textSecondary),
              height: 1.4,
            ),
          ),
      ],
    );
    return Card(
      shape: danger
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: theme.colorScheme.error.withValues(alpha: .38),
              ),
            )
          : null,
      child: Padding(
        padding: inset(context),
        child: ListTileTheme(
          data: theme.listTileTheme.copyWith(
            minLeadingWidth: 24,
            horizontalTitleGap: 12,
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            minVerticalPadding: 10,
            titleTextStyle: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
            subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(
              height: 1.4,
              color: context.cakeColor(AppThemeKey.textSecondary),
            ),
            iconColor: context.cakeColor(AppThemeKey.textSecondary),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              if (action == null)
                heading
              else
                LayoutBuilder(
                  builder: (context, box) {
                    final scale =
                        MediaQuery.textScalerOf(context).scale(14) / 14;
                    if (box.maxWidth < PreferenceAction.breakpoint * scale) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 16,
                        children: [heading, action!],
                      );
                    }
                    return Row(
                      spacing: 20,
                      children: [
                        Expanded(child: heading),
                        SizedBox(
                          width: PreferenceAction.width * scale,
                          child: action,
                        ),
                      ],
                    );
                  },
                ),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

/// Keep actions on the same trailing edge, with the full touch area on phones.
class PreferenceAction extends StatelessWidget {
  const PreferenceAction({super.key, required this.child});
  static const width = 280.0;
  static const breakpoint = 560.0;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      return Align(
        alignment: AlignmentDirectional.centerEnd,
        child: SizedBox(
          width: box.maxWidth < breakpoint * scale
              ? box.maxWidth
              : width * scale,
          child: child,
        ),
      );
    },
  );
}
