import 'package:flutter/material.dart';

import 'bridge_controller.dart';
import 'design/bridge_theme.dart';
import 'localization/bridge_language.dart';
import 'models.dart';
import 'preferences/preferences_workspace.dart';

Future<String?> chooseHostFolder(
  BuildContext context,
  BridgeController controller,
  String connectionId, {
  bool addingRoot = false,
}) => showDialog<String>(
  context: context,
  builder: (_) => _FolderBrowser(controller, connectionId, addingRoot),
);

class _FolderBrowser extends StatefulWidget {
  const _FolderBrowser(this.controller, this.id, this.addingRoot);
  final BridgeController controller;
  final String id;
  final bool addingRoot;
  @override
  State<_FolderBrowser> createState() => _FolderBrowserState();
}

class _FolderBrowserState extends State<_FolderBrowser> {
  final filter = TextEditingController();
  final custom = TextEditingController();
  FolderListing? listing;
  String path = '';
  bool busy = false, failed = false, manual = false;
  @override
  void initState() {
    super.initState();
    _open('');
  }

  @override
  void dispose() {
    filter.dispose();
    custom.dispose();
    super.dispose();
  }

  Future<void> _open(String next) async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final data = await widget.controller.browseFolders(widget.id, next);
      if (!mounted) return;
      setState(() {
        listing = data;
        path = next;
        filter.clear();
      });
    } on Object {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = filter.text.trim().toLowerCase();
    final entries =
        listing?.folders
            .where((f) => f.name.toLowerCase().contains(query))
            .toList() ??
        [];
    final selected = manual ? custom.text.trim() : path;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      backgroundColor: context.cakeColor(AppThemeKey.cardBackground),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SizedBox(
        width: 560,
        height: 540,
        child: Column(
          children: [
            CakeDialogHeader(
              title: context.tr('Choisir un dossier'),
              icon: Icons.folder_open_outlined,
              onClose: () => Navigator.pop(context),
              closeTooltip: context.tr('Fermer'),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (manual)
                      Expanded(
                        child: SingleChildScrollView(
                          child: TextField(
                            controller: custom,
                            autofocus: true,
                            autocorrect: false,
                            enableSuggestions: false,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: context.tr('Chemin absolu'),
                            ),
                          ),
                        ),
                      )
                    else ...[
                      Row(
                        children: [
                          IconButton(
                            tooltip: context.tr('Emplacements'),
                            onPressed: busy ? null : () => _open(''),
                            icon: const Icon(Icons.home_outlined),
                          ),
                          if (path.isNotEmpty)
                            IconButton(
                              tooltip: context.tr('Dossier parent'),
                              onPressed: busy
                                  ? null
                                  : () => _open(listing!.parent),
                              icon: const Icon(Icons.arrow_upward),
                            ),
                          Expanded(
                            child: Tooltip(
                              message: path,
                              child: Text(
                                path.isEmpty
                                    ? context.tr('Emplacements')
                                    : path,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textDirection: TextDirection.ltr,
                                textAlign: TextAlign.left,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        key: const Key('folder-filter'),
                        controller: filter,
                        enabled: !busy,
                        autocorrect: false,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: context.tr('Rechercher un dossier'),
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: query.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.clear),
                                  tooltip: context.tr('Effacer'),
                                  onPressed: () => setState(filter.clear),
                                ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (failed)
                        Text(
                          context.tr('Dossier inaccessible.'),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      Expanded(
                        child: busy
                            ? const Center(child: CircularProgressIndicator())
                            : listing == null
                            ? Center(
                                child: TextButton(
                                  onPressed: () => _open(''),
                                  child: Text(context.tr('Réessayer')),
                                ),
                              )
                            : entries.isEmpty
                            ? Center(child: Text(context.tr('Aucun dossier')))
                            : ListView.builder(
                                key: ValueKey(path),
                                itemCount: entries.length,
                                itemBuilder: (context, index) {
                                  final item = entries[index];
                                  return ListTile(
                                    key: ValueKey(item.path),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    leading: Icon(
                                      Icons.folder_outlined,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary,
                                    ),
                                    trailing: const Icon(Icons.chevron_right),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    title: Text(
                                      item.name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: path.isEmpty
                                        ? Text(
                                            item.path,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          )
                                        : null,
                                    onTap: () => _open(item.path),
                                  );
                                },
                              ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    OverflowBar(
                      alignment: MainAxisAlignment.end,
                      spacing: 8,
                      overflowSpacing: 6,
                      children: [
                        if (widget.addingRoot)
                          TextButton(
                            onPressed: () => setState(() => manual = !manual),
                            child: Text(
                              context.tr(
                                manual ? 'Parcourir' : 'Saisir un chemin',
                              ),
                            ),
                          ),
                        FilledButton(
                          onPressed: busy || selected.isEmpty
                              ? null
                              : () => Navigator.pop(context, selected),
                          child: Text(context.tr('Choisir ce dossier')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ProjectRootPreferences extends StatefulWidget {
  const ProjectRootPreferences({
    super.key,
    required this.controller,
    required this.connectionId,
  });
  final BridgeController controller;
  final String connectionId;
  @override
  State<ProjectRootPreferences> createState() => _ProjectRootPreferencesState();
}

class _ProjectRootPreferencesState extends State<ProjectRootPreferences> {
  List<String>? roots;
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load([List<String>? values]) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.controller.projectRoots(
        widget.connectionId,
        values,
      );
      if (mounted) setState(() => roots = result);
    } on Object {
      if (mounted) {
        setState(
          () => error = values == null
              ? 'Dossiers indisponibles.'
              : 'Enregistrement impossible. Vérifiez le chemin.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _add() async {
    final dir = await chooseHostFolder(
      context,
      widget.controller,
      widget.connectionId,
      addingRoot: true,
    );
    if (dir != null && mounted && !roots!.contains(dir)) {
      await _load([...roots!, dir]);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        context.tr(
          'Seuls les projets du premier niveau sont proposés. Les conversations sont recherchées à tous les niveaux.',
        ),
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: context.cakeColor(AppThemeKey.textSecondary)),
      ),
      const SizedBox(height: 12),
      if (busy) const LinearProgressIndicator(),
      if (error != null)
        Text(
          context.tr(error!),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      if (roots == null && !busy)
        TextButton(
          onPressed: () => _load(),
          child: Text(context.tr('Réessayer')),
        ),
      for (final path in roots ?? const <String>[])
        Row(
          children: [
            const Icon(Icons.folder_outlined, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Tooltip(
                message: path,
                child: Text(path, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            ),
            IconButton(
              tooltip: context.tr('Retirer de la liste'),
              onPressed: busy
                  ? null
                  : () => _load(roots!.where((p) => p != path).toList()),
              icon: const Icon(Icons.remove_circle_outline),
            ),
          ],
        ),
      if (roots != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: PreferenceAction(
            child: OutlinedButton.icon(
              onPressed: busy ? null : _add,
              icon: const Icon(Icons.create_new_folder_outlined),
              label: Text(context.tr('Ajouter un dossier')),
            ),
          ),
        ),
    ],
  );
}

class ArchivePreferences extends StatefulWidget {
  const ArchivePreferences({
    super.key,
    required this.controller,
    required this.connectionId,
  });
  final BridgeController controller;
  final String connectionId;
  @override
  State<ArchivePreferences> createState() => _ArchivePreferencesState();
}

class _ArchivePreferencesState extends State<ArchivePreferences> {
  final delay = TextEditingController();
  ArchivePolicy? saved;
  ArchiveMode mode = ArchiveMode.automatic;
  bool busy = true;
  String? error;
  int? result;

  @override
  void initState() {
    super.initState();
    _request();
  }

  @override
  void dispose() {
    delay.dispose();
    super.dispose();
  }

  Future<void> _request({bool save = false, bool run = false}) async {
    setState(() {
      busy = true;
      error = null;
      result = null;
    });
    try {
      final policy = await widget.controller.archivePolicy(
        widget.connectionId,
        mode: save ? mode : null,
        days: save
            ? (mode == ArchiveMode.never ? saved!.days : int.parse(delay.text))
            : null,
        run: run,
      );
      if (!mounted) return;
      setState(() {
        saved = policy;
        mode = policy.mode;
        delay.text = policy.days.toString();
        if (run) result = policy.count;
      });
    } on Object {
      if (mounted) setState(() => error = 'Réglage d’archivage indisponible.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = int.tryParse(delay.text);
    final valid =
        mode == ArchiveMode.never || (n != null && n >= 1 && n <= 3650);
    final dirty =
        mode != saved?.mode || (mode != ArchiveMode.never && saved?.days != n);
    final labels = {
      ArchiveMode.automatic: 'Automatique',
      ArchiveMode.manual: 'Manuel',
      ArchiveMode.never: 'Jamais',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (saved != null) ...[
          LayoutBuilder(
            builder: (context, box) {
              final selector = DropdownMenu<ArchiveMode>(
                key: const Key('archive-mode'),
                initialSelection: mode,
                enabled: !busy,
                expandedInsets: EdgeInsets.zero,
                selectOnly: true,
                inputDecorationTheme: Theme.of(context).inputDecorationTheme,
                menuStyle: cakeDropdownMenuStyle(context),
                label: Text(context.tr('Mode')),
                leadingIcon: const Icon(Icons.archive_outlined),
                dropdownMenuEntries: [
                  for (final option in ArchiveMode.values)
                    DropdownMenuEntry(
                      value: option,
                      label: context.tr(labels[option]!),
                      style: cakeMenuItemStyle(context),
                    ),
                ],
                onSelected: (value) {
                  if (value != null) {
                    setState(() {
                      mode = value;
                      result = null;
                    });
                  }
                },
              );
              if (mode == ArchiveMode.never) return selector;
              final days = TextField(
                key: const Key('archive-delay'),
                enabled: !busy,
                controller: delay,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {
                  result = null;
                }),
                onSubmitted: (_) {
                  if (valid && dirty && !busy) _request(save: true);
                },
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.schedule_rounded),
                  labelText: context.tr('Délai en jours'),
                  errorText: valid ? null : context.tr('De 1 à 3 650 jours'),
                ),
              );
              if (box.maxWidth <
                  440 * MediaQuery.textScalerOf(context).scale(1)) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [selector, const SizedBox(height: 16), days],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: selector),
                  const SizedBox(width: 16),
                  Expanded(child: days),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          Text(
            context.tr(switch (mode) {
              ArchiveMode.automatic => 'Chaque heure, le Bridge archive les conversations qui dépassent ce délai d’inactivité.',
              ArchiveMode.manual =>
                'Lancez le classement à la demande avec le délai choisi.',
              ArchiveMode.never =>
                'Seul le menu de chaque conversation permet de l’archiver.',
            }),
          ),
          if (mode != ArchiveMode.never) ...[
            const SizedBox(height: 6),
            Text(
              context.tr(
                'Les favoris, tâches en cours et demandes en attente sont conservés. Aucun message n’est supprimé.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (dirty || mode == ArchiveMode.manual)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: PreferenceAction(
                child: FilledButton.icon(
                  key: Key(dirty ? 'archive-save' : 'archive-run'),
                  onPressed: busy || !valid
                      ? null
                      : () => _request(save: dirty, run: !dirty),
                  icon: Icon(
                    dirty ? Icons.check_rounded : Icons.archive_outlined,
                  ),
                  label: Text(
                    context.tr(dirty ? 'Enregistrer' : 'Archiver maintenant'),
                  ),
                ),
              ),
            ),
          if (result != null)
            Semantics(
              liveRegion: true,
              child: Text(
                context.counted(
                  'Conversations archivées lors du contrôle : {n}',
                  result!,
                ),
              ),
            ),
        ],
        if (busy) const LinearProgressIndicator(),
        if (error != null) ...[
          Text(
            context.tr(error!),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          TextButton(
            onPressed: () => _request(),
            child: Text(context.tr('Actualiser')),
          ),
        ],
      ],
    );
  }
}
