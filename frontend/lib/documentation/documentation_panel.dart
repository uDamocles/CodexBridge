import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

import '../design/bridge_theme.dart';
import '../localization/bridge_language.dart';
import 'guide_content.dart';
import '../preferences/preferences_workspace.dart';

bool _licensesRegistered = false;
void registerBridgeLicenses() {
  if (_licensesRegistered) return;
  _licensesRegistered = true;
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Codex Bridge',
    ], await rootBundle.loadString('assets/documentation/gpl-3.0.txt'));
    yield LicenseEntryWithLineBreaks([
      'Nunito Sans',
    ], await rootBundle.loadString('assets/documentation/nunito-ofl.txt'));
  });
}

class DocumentationPanel extends StatefulWidget {
  const DocumentationPanel({super.key});

  @override
  State<DocumentationPanel> createState() => _DocumentationPanelState();
}

class _DocumentationPanelState extends State<DocumentationPanel> {
  final search = TextEditingController();
  final articleScroll = ScrollController();
  String selectedId = 'overview';

  @override
  void dispose() {
    search.dispose();
    articleScroll.dispose();
    super.dispose();
  }

  void _select(String id) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      selectedId = id;
      search.clear();
    });
    if (articleScroll.hasClients) articleScroll.jumpTo(0);
  }

  Widget _search() => TextField(
    key: const Key('documentation-search'),
    controller: search,
    onChanged: (_) => setState(() {}),
    decoration: InputDecoration(
      labelText: context.tr('Rechercher dans le guide'),
      prefixIcon: const Icon(Icons.search_rounded),
      suffixIcon: search.text.isEmpty
          ? null
          : IconButton(
              tooltip: context.tr('Effacer la recherche'),
              onPressed: () => setState(search.clear),
              icon: const Icon(Icons.close_rounded),
            ),
    ),
  );

  Widget _contents(String language) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
        child: Text(
          context.tr('Sommaire'),
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w800),
        ),
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
          children: [
            for (final chapter in guideChapters)
              ListTile(
                key: Key('guide-topic-${chapter.id}'),
                selected: selectedId == chapter.id,
                selectedTileColor: context.cakeColor(
                  AppThemeKey.tableSelectedBackground,
                ),
                selectedColor: context.cakeColor(AppThemeKey.brandAccent),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                title: Text(
                  chapter.title.inLanguage(language),
                  style: const TextStyle(fontSize: 13),
                ),
                onTap: () => _select(chapter.id),
              ),
          ],
        ),
      ),
    ],
  );

  Widget _code(String code) => Container(
    margin: const EdgeInsets.only(top: 16),
    decoration: BoxDecoration(
      color: context.cakeColor(AppThemeKey.tableSelectedBackground),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Stack(
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 56),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
            child: SelectableText(
              code,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                height: 1.65,
              ),
            ),
          ),
        ),
        PositionedDirectional(
          top: 4,
          end: 4,
          child: IconButton(
            tooltip: context.tr('Copier la commande'),
            icon: const Icon(Icons.copy_rounded, size: 18),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: code));
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(context.tr('Commande copiée.'))),
              );
            },
          ),
        ),
      ],
    ),
  );

  List<Widget> _article(GuideChapter chapter, String language) => [
    Container(
      padding: PreferenceSection.inset(context),
      decoration: context.cakeTheme.values[AppThemeKey.sectionHeaderBackground]!
          .decoration(borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CakeIconTitle(
            icon: Icons.menu_book_outlined,
            iconColor: context.cakeColor(AppThemeKey.sectionHeaderForeground),
            title: chapter.title.inLanguage(language),
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: context.cakeColor(AppThemeKey.sectionHeaderForeground),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            chapter.summary.inLanguage(language),
            style: TextStyle(
              color: context.cakeColor(AppThemeKey.sectionHeaderForeground),
              height: 1.5,
            ),
          ),
        ],
      ),
    ),
    for (final block in chapter.blocks)
      Card(
        child: Padding(
          padding: PreferenceSection.inset(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SelectableText(
                block.heading.inLanguage(language),
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              SelectableText(
                block.body.inLanguage(language),
                style: const TextStyle(height: 1.65),
              ),
              if (block.code != null) _code(block.code!),
            ],
          ),
        ),
      ),
    if (chapter.id == 'overview')
      PreferenceAction(
        child: FilledButton.icon(
          key: const Key('guide-getting-started'),
          onPressed: () => _select('start'),
          icon: const Icon(Icons.arrow_forward_rounded),
          label: Text(context.tr('Associer un appareil')),
        ),
      ),
    if (chapter.id == 'license')
      PreferenceAction(
        child: OutlinedButton.icon(
          onPressed: () => showLicensePage(
            context: context,
            applicationName: 'Codex Bridge',
            applicationLegalese: 'GPL-3.0-only',
          ),
          icon: const Icon(Icons.balance_outlined),
          label: Text(context.tr('Consulter les licences')),
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final language = context.bridgeLanguage;
      final wide =
          constraints.maxWidth >=
          820 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
      final query = normalizeSearchText(search.text.trim());
      final words = query
          .split(RegExp(r'\s+'))
          .where((word) => word.isNotEmpty);
      final results = guideChapters.where((chapter) {
        final text = normalizeSearchText(chapter.searchable(language));
        return words.every(text.contains);
      }).toList();
      final chapter = guideChapters.firstWhere(
        (chapter) => chapter.id == selectedId,
      );
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (wide) SizedBox(width: 224, child: _contents(language)),
          Expanded(
            child: Scrollbar(
              controller: articleScroll,
              child: PreferencePage(
                'documentation',
                key: const Key('documentation-article-scroll'),
                controller: articleScroll,
                children: [
                  _search(),
                  if (!wide) ...[
                    DropdownButtonFormField<String>(
                      borderRadius: BorderRadius.circular(14),
                      key: ValueKey('guide-topic-selector-$selectedId'),
                      isExpanded: true,
                      initialValue: selectedId,
                      decoration: InputDecoration(
                        labelText: context.tr('Sommaire'),
                        prefixIcon: const Icon(Icons.list_alt_rounded),
                      ),
                      items: [
                        for (final item in guideChapters)
                          DropdownMenuItem(
                            value: item.id,
                            child: Text(
                              item.title.inLanguage(language),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (id) {
                        if (id != null) _select(id);
                      },
                    ),
                  ],
                  if (query.isEmpty)
                    ..._article(chapter, language)
                  else ...[
                    Text(
                      context.tr('Résultats de recherche'),
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    if (results.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                          context.tr(
                            'Aucun chapitre trouvé. Essayez un autre mot.',
                          ),
                        ),
                      ),
                    for (final result in results)
                      Card(
                        child: ListTile(
                          contentPadding: PreferenceSection.inset(context),
                          title: Text(result.title.inLanguage(language)),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(result.summary.inLanguage(language)),
                          ),
                          trailing: const Icon(Icons.arrow_forward_rounded),
                          onTap: () => _select(result.id),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}
