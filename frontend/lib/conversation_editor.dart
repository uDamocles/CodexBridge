import 'package:flutter/material.dart';

import 'bridge_controller.dart';
import 'models.dart';
import 'project_folders.dart';
import 'design/bridge_theme.dart';
import 'localization/bridge_language.dart';

class ConversationEditor extends StatefulWidget {
  const ConversationEditor({
    super.key,
    required this.controller,
    required this.connectionId,
  });
  final BridgeController controller;
  final String connectionId;

  @override
  State<ConversationEditor> createState() => _ConversationEditorState();
}

class _ConversationEditorState extends State<ConversationEditor> {
  final form = GlobalKey<FormState>();
  final directory = TextEditingController();
  final name = TextEditingController();
  final project = TextEditingController();
  ProjectScan? scan;
  bool scanning = false;
  bool scanFailed = false;
  String? selectedId;

  @override
  void initState() {
    super.initState();
    _scan();
    project.addListener(_searchChanged);
    widget.controller.addListener(_changed);
  }

  void _changed() {
    if (mounted && !creating) setState(() {});
  }

  String chosenLabel = '';
  void _searchChanged() {
    if (project.text == chosenLabel || creating || directory.text.isEmpty) {
      return;
    }
    // Editing a previous selection must not submit the old conversation.
    directory.clear();
    setState(() {
      selectedId = null;
      error = null;
    });
  }

  Future<void> _scan() async {
    if (scanning) return;
    setState(() {
      scanning = true;
      scanFailed = false;
    });
    try {
      final result = await widget.controller.scanProjects(widget.connectionId);
      if (mounted) setState(() => scan = result);
    } on Object {
      if (mounted) setState(() => scanFailed = true);
    } finally {
      if (mounted) setState(() => scanning = false);
    }
  }

  Future<void> _browse(Map<String, String> projects) async {
    final path = await chooseHostFolder(
      context,
      widget.controller,
      widget.connectionId,
    );
    if (!mounted || path == null) return;
    directory.text = path;
    _changeFolder(path, projects);
    form.currentState!.validate();
  }

  bool creating = false;
  String? error;

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    project.removeListener(_searchChanged);
    project.dispose();
    directory.dispose();
    name.dispose();
    super.dispose();
  }

  String _folder(String path) {
    final trimmed = path.trim();
    return trimmed.length > 1
        ? trimmed.replaceFirst(RegExp(r'/+$'), '')
        : trimmed;
  }

  bool _matches(ProjectRuntime runtime) =>
      runtime.connectionId == widget.connectionId &&
      runtime.sessionId.isNotEmpty &&
      !runtime.archived &&
      runtime.projectDirectory.isNotEmpty &&
      _folder(runtime.projectDirectory) == _folder(directory.text);

  void _changeFolder(String value, Map<String, String> projects) {
    final folder = _folder(value);
    chosenLabel = projects[folder] ?? '';
    project.text = chosenLabel;
    setState(() {
      if (selectedId != null) {
        final selected = widget.controller.runtime(selectedId!);
        if (selected == null || !_matches(selected)) selectedId = null;
      }
      error = null;
    });
  }

  Future<void> _submit() async {
    if (creating || !form.currentState!.validate()) return;
    if (selectedId case final id?) {
      // The session may have been closed or archived while the dialog was open.
      // Never create a new thread when the requested one has disappeared.
      final current = widget.controller.runtime(id);
      if (current == null || !_matches(current)) {
        setState(() {
          selectedId = null;
          error = context.tr('Conversation indisponible');
        });
        return;
      }
      setState(() {
        creating = true;
        error = null;
      });
      try {
        final opened = await widget.controller.reopen(current);
        if (mounted) Navigator.pop(context, opened);
      } on Object {
        if (mounted) {
          setState(() {
            creating = false;
            error = context.tr('Conversation indisponible');
          });
        }
      }
      return;
    }
    setState(() {
      creating = true;
      error = null;
    });
    try {
      final id = await widget.controller.createConversation(
        widget.connectionId,
        directory.text.trim(),
        name: name.text.trim(),
      );
      if (mounted) Navigator.pop(context, id);
    } on Object catch (failure) {
      if (mounted) {
        setState(() {
          creating = false;
          error = context.tr(failure.toString());
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final projects = <String, String>{};
    final conversations = widget.controller.conversations;
    for (final item in scan?.projects ?? const <HostFolder>[]) {
      projects[_folder(item.path)] = item.name;
    }
    // A conversation in a nested project may give a known folder its
    // display name, but cannot extend the list of immediate children.
    for (final item in conversations) {
      final path = _folder(item.projectDirectory);
      if (item.connectionId == widget.connectionId &&
          projects.containsKey(path) &&
          !item.indexedOnly &&
          item.projectName.isNotEmpty) {
        projects[path] = item.projectName;
      }
    }
    final matches = conversations.where(_matches).toList(growable: false);
    final secondary = context.cakeColor(AppThemeKey.textSecondary);
    final theme = Theme.of(context);
    final close = creating ? null : () => Navigator.pop(context);
    return PopScope(
      canPop: !creating,
      child: Dialog(
        insetPadding: const EdgeInsets.all(16),
        backgroundColor: context.cakeColor(AppThemeKey.cardBackground),
        surfaceTintColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(close),
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          context.tr(
                            projects.isEmpty
                                ? 'Indiquez le chemin du dossier sur la machine qui exécute Codex.'
                                : 'Choisissez un projet ou indiquez le chemin de son dossier sur la machine qui exécute Codex.',
                          ),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: secondary,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 20),
                        if (scanning) const LinearProgressIndicator(),
                        if (scanFailed || scan?.partial == true)
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  context.tr(
                                    scanFailed
                                        ? 'Recherche de projets indisponible.'
                                        : 'Liste de projets partielle.',
                                  ),
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                              IconButton(
                                onPressed: scanning ? null : _scan,
                                tooltip: context.tr('Réessayer'),
                                icon: const Icon(Icons.refresh),
                              ),
                            ],
                          ),
                        if (projects.isNotEmpty) ...[
                          _projectMenu(projects),
                          const SizedBox(height: 16),
                        ],
                        TextFormField(
                          key: const Key('new-conversation-directory'),
                          controller: directory,
                          onChanged: (value) => _changeFolder(value, projects),
                          enabled: !creating,
                          autocorrect: false,
                          enableSuggestions: false,
                          textInputAction: TextInputAction.next,
                          decoration: InputDecoration(
                            labelText: context.tr('Dossier du projet'),
                            prefixIcon: const Icon(Icons.folder_outlined),
                            hintText: context.tr('/chemin/du/projet'),
                            suffixIcon: IconButton(
                              key: const Key('browse-project-directory'),
                              onPressed: creating
                                  ? null
                                  : () => _browse(projects),
                              tooltip: context.tr('Parcourir'),
                              icon: const Icon(Icons.folder_open_outlined),
                            ),
                          ),
                          validator: (value) =>
                              value == null || value.trim().isEmpty
                              ? context.tr('Le dossier du projet est requis.')
                              : null,
                        ),
                        if (matches.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          _conversationMenu(matches),
                        ],
                        if (selectedId == null) ...[
                          const SizedBox(height: 16),
                          TextFormField(
                            key: const Key('new-conversation-name'),
                            controller: name,
                            enabled: !creating,
                            maxLength: 80,
                            decoration: InputDecoration(
                              prefixIcon: const Icon(Icons.edit_outlined),
                              labelText: context.tr('Nom (facultatif)'),
                            ),
                            onFieldSubmitted: (_) => _submit(),
                          ),
                        ],
                        if (error != null)
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              error!,
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                          ),
                        const SizedBox(height: 12),
                        _actions(close),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(VoidCallback? close) => CakeDialogHeader(
    title: context.tr(
      selectedId == null ? 'Nouvelle conversation' : 'Ouvrir la conversation',
    ),
    icon: selectedId == null
        ? Icons.add_comment_outlined
        : Icons.forum_outlined,
    onClose: close,
    closeTooltip: context.tr('Fermer'),
  );

  Widget _actions(VoidCallback? close) => OverflowBar(
    spacing: 12,
    overflowSpacing: 8,
    alignment: MainAxisAlignment.end,
    overflowAlignment: OverflowBarAlignment.end,
    overflowDirection: VerticalDirection.up,
    children: [
      TextButton(onPressed: close, child: Text(context.tr('Annuler'))),
      FilledButton.icon(
        key: const Key('create-conversation-submit'),
        onPressed: creating ? null : _submit,
        icon: creating
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(
                selectedId == null
                    ? Icons.add_rounded
                    : Icons.arrow_forward_rounded,
              ),
        label: Text(
          context.tr(
            selectedId != null
                ? 'Ouvrir la conversation'
                : creating
                ? 'Création en cours…'
                : 'Créer la conversation',
          ),
        ),
      ),
    ],
  );

  Widget _projectMenu(Map<String, String> projects) => _menu(
    key: const Key('new-conversation-project'),
    controller: project,
    searchable: true,
    label: context.tr('Projet existant'),
    icon: Icons.search,
    options: [
      for (final entry in projects.entries)
        (id: entry.key, title: entry.value, subtitle: entry.key),
    ],
    onSelected: (path) {
      directory.text = path;
      _changeFolder(path, projects);
      form.currentState!.validate();
    },
  );

  Widget _conversationMenu(List<ProjectRuntime> matches) => _menu(
    key: const Key('existing-conversation-selector'),
    label: context.tr('Conversation'),
    icon: Icons.forum_outlined,
    initialSelection: selectedId ?? '',
    options: [
      (id: '', title: context.tr('Nouvelle conversation'), subtitle: null),
      for (final item in matches)
        (
          id: item.runtimeId,
          title: item.displayName,
          subtitle: _activity(item),
        ),
    ],
    onSelected: (id) => setState(() {
      selectedId = id.isEmpty ? null : id;
      error = null;
    }),
  );

  String _activity(ProjectRuntime item) {
    final status = context.tr(
      widget.controller.canReopen(item)
          ? 'Inactive'
          : !item.connected
          ? 'Hors ligne'
          : item.turnInProgress
          ? 'En cours'
          : 'Prête',
    );
    if (item.lastActivity.millisecondsSinceEpoch <= 0) return status;
    final at = item.lastActivity.toLocal();
    final date = MaterialLocalizations.of(context).formatShortDate(at);
    final time = TimeOfDay.fromDateTime(at).format(context);
    return '$status · $date · $time';
  }

  Widget _menu({
    required Key key,
    required String label,
    required IconData icon,
    required List<({String id, String title, String? subtitle})> options,
    required ValueChanged<String> onSelected,
    bool searchable = false,
    TextEditingController? controller,
    String? initialSelection,
  }) {
    final theme = Theme.of(context);
    final itemStyle = MenuItemButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      overlayColor: context.cakeColor(AppThemeKey.brandAccent),
    );
    return DropdownMenu<String>(
      key: key,
      controller: controller,
      initialSelection: initialSelection,
      enabled: !creating,
      selectOnly: !searchable,
      requestFocusOnTap: searchable,
      enableFilter: searchable,
      filterCallback: searchable
          ? (entries, text) {
              final parts = text.trim().toLowerCase().split(RegExp(r'\s+'));
              final filtered = entries.where((e) {
                final key = '${e.label} ${e.value}'.toLowerCase();
                return parts.every(key.contains);
              }).toList();
              if (filtered.isEmpty) {
                return [
                  DropdownMenuEntry(
                    value: '',
                    enabled: false,
                    label: context.tr('Aucun projet trouvé'),
                  ),
                ];
              }
              return filtered;
            }
          : null,
      searchCallback: searchable
          ? (entries, text) =>
                text.trim().isNotEmpty &&
                    entries.isNotEmpty &&
                    entries.first.enabled
                ? 0
                : null
          : null,
      hintText: searchable ? context.tr('Nom ou chemin') : null,
      expandedInsets: EdgeInsets.zero,
      leadingIcon: Icon(icon),
      label: Text(label),
      inputDecorationTheme: theme.inputDecorationTheme,
      menuHeight: 320,
      alignmentOffset: const Offset(0, 4),
      menuStyle: cakeDropdownMenuStyle(context),
      dropdownMenuEntries: [
        for (final option in options)
          DropdownMenuEntry(
            value: option.id,
            label: option.title,
            style: itemStyle,
            labelWidget: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  option.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (option.subtitle != null) ...[
                  const SizedBox(height: 2),
                  Tooltip(
                    message: option.subtitle!,
                    waitDuration: const Duration(milliseconds: 650),
                    child: Text(
                      option.subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: context.cakeColor(AppThemeKey.textSecondary),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
      onSelected: (id) {
        if (id != null) onSelected(id);
      },
    );
  }
}
