import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:wireguard_bridge/wireguard_bridge.dart';

import 'bridge_controller.dart';
import 'dev_relaunch.dart';
import 'conversation_editor.dart';
import 'design/bridge_theme.dart';
import 'design/appearance.dart';
import 'bridge_enrollment.dart';
import 'models.dart';
import 'project_page.dart';
import 'conversation_markdown.dart';
import 'project_store.dart';
import 'secure_storage.dart';
import 'push_notifications.dart';
import 'localization/bridge_language.dart';
import 'preferences/codex_update_preferences.dart';
import 'preferences/general_preferences.dart';
import 'preferences/preferences_workspace.dart';
import 'documentation/documentation_panel.dart';

class CodexBridgeApp extends StatefulWidget {
  const CodexBridgeApp({
    super.key,
    this.controller,
    this.initialDarkMode,
    this.initialLanguage,
    this.initialPreferencesTab,
    this.navigatorKey,
  });

  final GlobalKey<NavigatorState>? navigatorKey;
  final BridgeController? controller;
  final bool? initialDarkMode;
  final String? initialLanguage;
  final PreferenceTab? initialPreferencesTab;

  @override
  State<CodexBridgeApp> createState() => _CodexBridgeAppState();
}

class _CodexBridgeAppState extends State<CodexBridgeApp>
    with WidgetsBindingObserver {
  late final BridgeController controller =
      widget.controller ?? BridgeController(ProjectStore());
  late final bool ownsController = widget.controller == null;
  late final localPreferences = LocalUiPreferences.forCurrentApp();
  late final appearance = BridgeAppearance(
    initialDarkMode: widget.initialDarkMode ?? false,
    localPreferences: localPreferences,
  );

  late final language = BridgeLanguage(
    initialLanguage: widget.initialLanguage ?? 'fr',
    localPreferences: localPreferences,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    registerBridgeLicenses();
    if (widget.initialLanguage == null) unawaited(language.load());
    if (widget.initialDarkMode == null) unawaited(appearance.load());
    if (!controller.loaded) unawaited(controller.load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A minimized Mac window still receives alerts via the live stream.
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.macOS &&
        state == AppLifecycleState.hidden) {
      return;
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(PushNotifications.instance.refreshMacPermission());
      unawaited(controller.resume());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(controller.pause());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (ownsController) controller.dispose();
    appearance.dispose();
    language.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([appearance, language]),
    builder: (context, _) => MaterialApp(
      navigatorKey: widget.navigatorKey,
      title: 'Codex Bridge',
      locale: language.locale,
      supportedLocales: bridgeLanguageNames.keys.map((code) => Locale(code)),
      localizationsDelegates: const [
        BridgeStrings.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      debugShowCheckedModeBanner: false,
      theme: bridgeTheme(config: appearance.theme),
      home: DashboardPage(
        controller: controller,
        appearance: appearance,
        language: language,
        initialPreferencesTab: widget.initialPreferencesTab,
      ),
    ),
  );
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({
    super.key,
    required this.controller,
    this.appearance,
    this.language,
    this.initialPreferencesTab,
  });

  final BridgeController controller;
  final BridgeAppearance? appearance;
  final BridgeLanguage? language;
  final PreferenceTab? initialPreferencesTab;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  BridgeController get controller => widget.controller;
  final _shellKey = GlobalKey<ScaffoldState>();
  final _conversationStackKey = GlobalKey();
  final _openedConversations = <String, GlobalKey<ProjectPageState>>{};
  String? _selectedId;
  String? _pendingSelection = DevRelaunch.selected;
  String? _approvalToOpen;
  int _activationVersion = 0;
  bool _mobileDetailOpen = false;
  bool _showArchived = false;
  String? _sendingFromArchive;
  final _search = TextEditingController();
  final _updatingCards = <String>{};

  @override
  void initState() {
    super.initState();
    controller.onUpdateFailure = () {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr('Échec de la mise à jour du serveur Codex.'),
          ),
        ),
      );
    };
    _showArchived = DevRelaunch.archived;
    if (widget.initialPreferencesTab != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _editConnection(
          context,
          controller.connections.firstOrNull,
          widget.initialPreferencesTab,
        );
      });
    }
  }

  @override
  void dispose() {
    controller.onUpdateFailure = null;
    _search.dispose();
    super.dispose();
  }

  Future<void> _editConnection(
    BuildContext context, [
    ProjectConfig? existing,
    PreferenceTab? initialTab,
  ]) async {
    final project = await Navigator.of(context).push<ProjectConfig>(
      MaterialPageRoute(
        builder: (_) => ProjectEditor(
          initialTab: initialTab,
          appearance: widget.appearance,
          language: widget.language,
          initial: existing,
          liveController: controller,
          sleepSettings: existing == null
              ? null
              : controller.sleepSettings(existing.id),
          pushStatus: existing == null
              ? null
              : controller.pushStatus(existing.id),
          onPreventSleepChanged: existing == null
              ? null
              : (enabled) => controller.setPreventSleep(existing.id, enabled),
          onSilentModeChanged: existing == null
              ? null
              : (enabled) => controller.setSilentMode(existing.id, enabled),
          onPhoneNotificationsChanged: existing == null
              ? null
              : (enabled) =>
                    controller.setPhoneNotifications(existing.id, enabled),
          onRestartBackend: existing == null
              ? null
              : () => controller.restartBackend(existing.id),
          onShutdownFrontend: defaultTargetPlatform == TargetPlatform.android
              ? controller.shutdownApplication
              : null,
          onDelete: existing == null
              ? null
              : () => controller.removeProject(existing.id),
        ),
      ),
    );
    if (project != null) await controller.saveProject(project);
  }

  Future<void> _createConversation(ProjectConfig connection) async {
    final id = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ConversationEditor(
        controller: controller,
        connectionId: connection.id,
      ),
    );
    if (!mounted || id == null) return;
    final runtime = controller.runtime(id);
    _search.clear();
    setState(() => _showArchived = false);
    if (runtime != null) _openConversation(runtime);
  }

  Future<void> _updateConversation(
    ProjectRuntime runtime,
    ConversationAction action,
  ) async {
    if (_updatingCards.contains(runtime.runtimeId)) return;
    void startUpdate() => setState(() => _updatingCards.add(runtime.runtimeId));
    try {
      if (action == ConversationAction.favorite) {
        startUpdate();
        await controller.setConversationFavorite(
          runtime.runtimeId,
          !runtime.favorite,
        );
      } else if (action == ConversationAction.archive) {
        await toggleConversationArchive(
          context,
          controller,
          runtime,
          onStart: startUpdate,
        );
      }
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
    } finally {
      if (mounted) setState(() => _updatingCards.remove(runtime.runtimeId));
    }
  }

  int _openRequest = 0;
  Future<void> _openConversation(ProjectRuntime runtime) async {
    if (_updatingCards.contains(runtime.runtimeId)) return;
    final ticket = ++_openRequest;
    if (controller.canReopen(runtime)) {
      final previous = runtime.runtimeId;
      setState(() => _updatingCards.add(previous));
      try {
        final opened = await controller.reopen(runtime);
        if (!mounted || ticket != _openRequest) return;
        final target = controller.runtime(opened);
        if (target == null) return;
        runtime = target;
      } on Object {
        if (mounted) {
          showBridgeError(context, context.tr('Conversation indisponible'));
        }
        return;
      } finally {
        if (mounted) setState(() => _updatingCards.remove(previous));
      }
    }
    if (!mounted) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _shellKey.currentState?.closeDrawer();
    setState(() {
      _pendingSelection = null;
      _selectedId = runtime.runtimeId;
      _openedConversations.putIfAbsent(
        runtime.runtimeId,
        GlobalKey<ProjectPageState>.new,
      );
      _mobileDetailOpen = true;
      _approvalToOpen = _oldestApprovalId(runtime);
      _activationVersion++;
    });
  }

  void _showConversationList() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _mobileDetailOpen = false);
  }

  void _conversationClosed(String id) {
    setState(() {
      _openedConversations.remove(id);
      if (_selectedId == id) _selectedId = null;
      _mobileDetailOpen = false;
      _approvalToOpen = null;
    });
  }

  AppBar _appBar(
    ProjectConfig? primaryConnection, {
    bool tablet = false,
    double? sidebarWidth,
    ProjectRuntime? conversation,
  }) {
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    // Reserve room for the context gauge without moving the title when the
    // first usage notification arrives or the selected conversation changes.
    final narrow = tablet && MediaQuery.sizeOf(context).width < 840 * scale;
    final divider = VerticalDivider(
      width: 1,
      thickness: 1,
      color: context
          .cakeColor(AppThemeKey.topbarForeground)
          .withValues(alpha: .2),
    );
    return AppBar(
      toolbarHeight: conversation == null
          ? bridgeToolbarHeight
          : (44 * scale + 16).clamp(bridgeToolbarHeight, double.infinity),
      titleSpacing: conversation == null ? null : 0,
      title: conversation == null
          ? const CodexBridgeBrand()
          : Row(
              children: [
                SizedBox(
                  width: sidebarWidth,
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: tablet ? 4 : 20,
                      right: tablet ? 16 : 20,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      widthFactor: 1,
                      child: narrow
                          ? Image.asset(
                              CodexBridgeBrand.iconAsset,
                              width: 31,
                              height: 31,
                              semanticLabel: 'Codex Bridge by Connectiva',
                            )
                          : const CodexBridgeBrand(),
                    ),
                  ),
                ),
                SizedBox(height: 32, child: divider),
                SizedBox(width: tablet ? 14 : 20),
                Expanded(
                  child: ConversationHeading(
                    runtime: conversation,
                    weeklyReserve:
                        controller.weeklyReserve(conversation.connectionId) ??
                        0,
                    weeklyLimit: controller.weeklyLimit(
                      conversation.connectionId,
                    ),
                    canResume:
                        conversation.canResumeOnSend &&
                        controller.connectionOnline(conversation.connectionId),
                    inline: true,
                    compact: tablet,
                  ),
                ),
                const SizedBox(width: 8),
              ],
            ),
      leading: tablet
          ? IconButton(
              tooltip: context.tr('Afficher les conversations'),
              onPressed: () => _shellKey.currentState?.openDrawer(),
              icon: const Icon(Icons.menu_rounded),
            )
          : null,
      actions: [
        if (conversation != null) ...[
          ConversationActionsMenu(
            key: ValueKey(conversation.runtimeId),
            runtime: conversation,
            onSelected: (action) => _openedConversations[conversation.runtimeId]
                ?.currentState
                ?.handleConversationAction(action, conversation),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: SizedBox(height: 24, child: divider),
          ),
        ],
        IconButton(
          tooltip: context.tr('Préférences'),
          onPressed: () => _editConnection(context, primaryConnection),
          icon: const Icon(Icons.settings_outlined),
        ),
        const SizedBox(width: 8),
      ],
    );
  }

  void _toggleArchives() {
    setState(() {
      _pendingSelection = null;
      _showArchived = !_showArchived;
      _selectedId = null;
      _mobileDetailOpen = false;
    });
  }

  Widget _conversationSearch({required bool compact}) {
    final accent = context.cakeColor(AppThemeKey.brandAccent);
    return TextField(
      key: const Key('conversation-search'),
      controller: _search,
      onChanged: (_) => setState(() {}),
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        labelText: _showArchived ? context.tr('Archives') : null,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        hintText: context.tr(
          compact
              ? 'Rechercher…'
              : _showArchived
              ? 'Rechercher dans les archives'
              : 'Rechercher une conversation',
        ),
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_search.text.isNotEmpty)
              IconButton(
                tooltip: context.tr('Effacer la recherche'),
                onPressed: () => setState(_search.clear),
                icon: const Icon(Icons.close_rounded, size: 20),
              ),
            SizedBox(
              height: 20,
              child: VerticalDivider(
                width: 1,
                color: context.cakeColor(AppThemeKey.borderDivider),
              ),
            ),
            IconButton(
              key: const Key('archived-conversations-toggle'),
              tooltip: context.tr(
                _showArchived
                    ? 'Quitter les archives'
                    : 'Afficher les archives',
              ),
              isSelected: _showArchived,
              onPressed: _toggleArchives,
              style: IconButton.styleFrom(
                minimumSize: const Size.square(44),
                foregroundColor: _showArchived
                    ? accent
                    : context.cakeColor(AppThemeKey.textSecondary),
              ),
              icon: const Icon(Icons.archive_outlined, size: 21),
              selectedIcon: const Icon(Icons.archive_rounded, size: 21),
            ),
          ],
        ),
      ),
    );
  }

  Widget _conversationList(
    ProjectConfig? connection,
    List<ProjectRuntime> candidates, {
    required List<ProjectRuntime> allConversations,
    required bool mobile,
    required bool compact,
  }) {
    final query = normalizeSearchText(_search.text.trim());
    final terms = query.split(RegExp(r'\s+'));
    final conversations = query.isEmpty
        ? candidates
        : candidates.where((item) {
            final text = normalizeSearchText(
              '${item.dashboardName} ${item.projectName} ${item.projectDirectory}',
            );
            return terms.every(text.contains);
          }).toList();
    final canCreate =
        connection != null && controller.canCreateConversations(connection.id);
    final online =
        connection != null && controller.connectionOnline(connection.id);
    final VoidCallback? onCreate = online && canCreate
        ? () => _createConversation(connection)
        : null;
    final unarchived = allConversations.where((item) => !item.archived);
    final activeCount = unarchived.where((item) => item.live).length;
    final archivedCount = allConversations.length - unarchived.length;
    final showSections =
        !_showArchived &&
        (conversations.any((item) => item.favorite) ||
            conversations.any(
              (item) =>
                  !item.live &&
                  (item.indexedOnly || controller.canReopen(item)),
            ));
    String section(ProjectRuntime item) => item.favorite
        ? 'Favoris'
        : item.live
        ? 'Conversations actives'
        : 'Conversations inactives';
    final header = connection == null
        ? null
        : Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _BridgeStatusCard(
                  compact: compact,
                  enabled: connection.enabled,
                  online: online,
                  loading: controller.connectionLoading(connection.id),
                  active: activeCount,
                  inactive:
                      allConversations.length - archivedCount - activeCount,
                  archived: archivedCount,
                  pending: unarchived.fold(
                    0,
                    (total, item) => total + item.approvals.length,
                  ),
                  onCreate: onCreate,
                  onRefresh: () => controller.refresh(connection.id),
                ),
                const SizedBox(height: 12),
                _conversationSearch(compact: compact),
              ],
            ),
          );
    final list = RefreshIndicator(
      onRefresh: () async {
        for (final config in controller.connections) {
          await controller.refresh(config.id);
        }
      },
      child: CustomScrollView(
        key: const PageStorageKey('bridge-conversation-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (connection == null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _BridgeSetup(onConfigure: () => _editConnection(context)),
            )
          else ...[
            if (mobile && header != null) SliverToBoxAdapter(child: header),
            if (controller.historyFailed(connection.id) || !canCreate)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (controller.historyFailed(connection.id))
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            context.tr(
                              'Historique indisponible. Actualisez pour réessayer.',
                            ),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      if (!canCreate)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                          child: Text(
                            context.tr(
                              'Le serveur Codex de la machine doit être disponible pour créer une conversation.',
                            ),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            if ((_showArchived || query.isNotEmpty) && conversations.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      context.tr(
                        query.isEmpty
                            ? 'Aucune conversation archivée.'
                            : 'Aucune conversation trouvée.',
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              )
            else if (conversations.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _WaitingForConversations(
                  bridgeOnline: controller.connectionOnline(connection.id),
                  loading: controller.connectionLoading(connection.id),
                  error: controller.connectionError(connection.id),
                  onRefresh: () => controller.refresh(connection.id),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverList.separated(
                  itemCount: conversations.length,
                  findItemIndexCallback: (key) {
                    final index = conversations.indexWhere(
                      (runtime) =>
                          key ==
                          ValueKey('conversation-card-${runtime.runtimeId}'),
                    );
                    return index < 0 ? null : index;
                  },
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    final runtime = conversations[index];
                    final heading =
                        showSections &&
                        (index == 0 ||
                            section(runtime) !=
                                section(conversations[index - 1]));
                    return Column(
                      key: ValueKey('conversation-card-${runtime.runtimeId}'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (heading)
                          Row(
                            children: [
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 7,
                                  ),
                                  child: Semantics(
                                    header: true,
                                    child: Text(
                                      context.tr(section(runtime)),
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                              if (runtime.live && !runtime.favorite)
                                IconButton(
                                  key: const Key('active-conversations-add'),
                                  tooltip: context.tr('Nouvelle conversation'),
                                  onPressed: onCreate,
                                  color: context.cakeColor(
                                    AppThemeKey.brandAccent,
                                  ),
                                  icon: const Icon(Icons.add_rounded, size: 20),
                                  style: IconButton.styleFrom(
                                    fixedSize: Size.square(mobile ? 44 : 36),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    padding: EdgeInsets.zero,
                                  ),
                                ),
                            ],
                          ),
                        _ConversationCard(
                          runtime: runtime,
                          selected: !mobile && _selectedId == runtime.runtimeId,
                          onOpen: () => _openConversation(runtime),
                          onAction: (action) =>
                              _updateConversation(runtime, action),
                          updating: _updatingCards.contains(runtime.runtimeId),
                        ),
                      ],
                    );
                  },
                ),
              ),
          ],
        ],
      ),
    );
    if (mobile || header == null) return list;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Expanded(child: list),
      ],
    );
  }

  // The archive event can reach the app before the prompt response.
  void _followResumedConversation() {
    final id = _sendingFromArchive;
    if (id != null &&
        id == _selectedId &&
        _showArchived &&
        controller.runtime(id)?.archived == false) {
      _showArchived = false;
    }
  }

  Widget _conversationPane({required bool mobile, required bool visible}) {
    final ids = _openedConversations.keys.toList();
    return IndexedStack(
      key: _conversationStackKey,
      index: _selectedId == null ? 0 : ids.indexOf(_selectedId!) + 1,
      sizing: StackFit.expand,
      children: [
        const _SelectConversation(),
        for (final id in ids)
          ExcludeFocus(
            key: ValueKey(id),
            excluding: !visible || id != _selectedId,
            child: ProjectPage(
              key: _openedConversations[id],
              controller: controller,
              projectId: id,
              embedded: !mobile,
              active: visible && id == _selectedId,
              activationVersion: id == _selectedId ? _activationVersion : 0,
              initialApprovalId: id == _selectedId ? _approvalToOpen : null,
              onBack: mobile ? _showConversationList : null,
              onClosed: () => _conversationClosed(id),
              onArchiveSendChanged: (sending) {
                if (sending) {
                  _sendingFromArchive = id;
                } else if (_sendingFromArchive == id) {
                  setState(() {
                    _followResumedConversation();
                    _sendingFromArchive = null;
                  });
                }
              },
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final width = constraints.maxWidth;
        final mobile = width < 600;
        final desktop = width >= 1100;
        final tablet = !mobile && !desktop;
        final sidebarWidth = desktop ? (width * .3).clamp(340.0, 420.0) : null;
        final connections = controller.connections;
        final allConversations = controller.conversations;
        _followResumedConversation();
        final conversations = allConversations
            .where((item) => item.archived == _showArchived)
            .toList();
        final primary = connections.isEmpty ? null : connections.first;
        final availableIds = allConversations
            .map((item) => item.runtimeId)
            .toSet();
        _openedConversations.removeWhere((id, _) => !availableIds.contains(id));
        if (_pendingSelection != null &&
            conversations.any((item) => item.runtimeId == _pendingSelection)) {
          _selectedId = _pendingSelection;
          _pendingSelection = null;
          _mobileDetailOpen = true;
        }
        if (!conversations.any((item) => item.runtimeId == _selectedId)) {
          _mobileDetailOpen = false;
          final selectable = conversations.where(
            (c) => !c.indexedOnly && !controller.canReopen(c),
          );
          _selectedId = selectable.isEmpty
              ? null
              : (selectable.where((item) => item.turnInProgress).firstOrNull ??
                        selectable.where((item) => item.live).firstOrNull ??
                        selectable.first)
                    .runtimeId;
          _approvalToOpen = null;
        }
        if (controller.loaded && DevRelaunch.enabled) {
          DevRelaunch.selected = _pendingSelection ?? _selectedId;
          DevRelaunch.archived = _showArchived;
        }
        if (!mobile && _selectedId != null) _mobileDetailOpen = true;
        final detailVisible = !mobile || _mobileDetailOpen;
        if (detailVisible && _selectedId != null) {
          _openedConversations.putIfAbsent(
            _selectedId!,
            GlobalKey<ProjectPageState>.new,
          );
        }
        final detail = _conversationPane(
          mobile: mobile,
          visible: detailVisible,
        );
        final list = _conversationList(
          primary,
          conversations,
          allConversations: allConversations,
          mobile: mobile,
          compact: (sidebarWidth ?? width) < 360,
        );

        if (mobile) {
          return PopScope(
            canPop: !_mobileDetailOpen,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) _showConversationList();
            },
            child: IndexedStack(
              index: _mobileDetailOpen && _selectedId != null ? 1 : 0,
              sizing: StackFit.expand,
              children: [
                Scaffold(
                  key: _shellKey,
                  appBar: _appBar(primary),
                  body: !controller.loaded
                      ? const Center(child: CircularProgressIndicator())
                      : list,
                ),
                detail,
              ],
            ),
          );
        }
        return Scaffold(
          key: _shellKey,
          resizeToAvoidBottomInset: false,
          appBar: _appBar(
            primary,
            tablet: tablet,
            sidebarWidth: sidebarWidth,
            conversation: _selectedId == null || !controller.loaded
                ? null
                : controller.runtime(_selectedId!),
          ),
          drawer: tablet
              ? Drawer(
                  width: 380,
                  backgroundColor: context.cakeColor(AppThemeKey.appBackground),
                  child: SafeArea(
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  context.tr('Votre Bridge'),
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                              ),
                              IconButton(
                                tooltip: context.tr(
                                  'Masquer les conversations',
                                ),
                                onPressed: () =>
                                    _shellKey.currentState?.closeDrawer(),
                                icon: const Icon(Icons.close_rounded),
                              ),
                            ],
                          ),
                        ),
                        Expanded(child: list),
                      ],
                    ),
                  ),
                )
              : null,
          body: !controller.loaded
              ? const Center(child: CircularProgressIndicator())
              : desktop
              ? Row(
                  children: [
                    SizedBox(
                      key: const Key('desktop-conversation-sidebar'),
                      width: sidebarWidth,
                      child: list,
                    ),
                    VerticalDivider(
                      width: 1,
                      thickness: 1,
                      color: context.cakeColor(AppThemeKey.borderDivider),
                    ),
                    Expanded(child: detail),
                  ],
                )
              : detail,
        );
      },
    ),
  );
}

class _SelectConversation extends StatelessWidget {
  const _SelectConversation();
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CakeIconTitle(
            icon: Icons.forum_outlined,
            iconColor: context.cakeColor(AppThemeKey.brandAccent),
            title: context.tr('Vos conversations, au même endroit'),
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text(
            context.tr(
              'Sélectionnez une conversation pour suivre son avancement et échanger avec Codex.',
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ),
  );
}

String? _oldestApprovalId(ProjectRuntime runtime) {
  if (runtime.approvals.isEmpty) return null;
  final approvals = [...runtime.approvals]
    ..sort((left, right) => left.createdAt.compareTo(right.createdAt));
  return approvals.first.id;
}

class _BridgePulsePainter extends CustomPainter {
  const _BridgePulsePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide / 19;
    final pulse = Path()
      ..moveTo(unit, 10 * unit)
      ..lineTo(5 * unit, 10 * unit)
      ..lineTo(7.5 * unit, 3 * unit)
      ..lineTo(11.5 * unit, 16 * unit)
      ..lineTo(14 * unit, 10 * unit)
      ..lineTo(18 * unit, 10 * unit);
    canvas.drawPath(
      pulse,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8 * unit
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_BridgePulsePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _BridgeStatusCard extends StatelessWidget {
  const _BridgeStatusCard({
    required this.compact,
    required this.enabled,
    required this.online,
    required this.loading,
    required this.active,
    required this.inactive,
    required this.archived,
    required this.pending,
    required this.onCreate,
    required this.onRefresh,
  });

  final bool compact;
  final bool enabled;
  final bool online;
  final bool loading;
  final int active, inactive, archived;
  final int pending;
  final VoidCallback? onCreate;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final available = online && enabled;
    final status = !enabled
        ? context.tr('Surveillance désactivée')
        : loading
        ? context.tr('Connexion en cours…')
        : available
        ? context.tr('Disponible')
        : context.tr('Hors ligne');
    final paint = available
        ? context.cakeTheme.values[AppThemeKey.sectionHeaderBackground]!
        : const AppThemePaint(
            type: AppThemePaintType.linear,
            colors: [Color(0xFF45525A), Color(0xFF68757D)],
            direction: AppThemeGradientDirection.horizontal,
          );
    final foreground = context.cakeColor(AppThemeKey.sectionHeaderForeground);
    const rowGap = 6.0;
    final iconColumn = compact ? 24.0 : 28.0;
    final metricStyle = TextStyle(
      color: foreground,
      fontSize: compact ? 12.5 : 15,
      fontWeight: FontWeight.w700,
    );
    TableRow metric(IconData icon, String label, int value, String id) =>
        TableRow(
          children: [
            SizedBox(
              height: 25,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Icon(icon, size: 19, color: foreground),
              ),
            ),
            Text(context.tr(label), style: metricStyle),
            Padding(
              padding: EdgeInsetsDirectional.only(start: compact ? 8 : 10),
              child: Text(
                '$value',
                key: Key('bridge-$id-count'),
                textAlign: TextAlign.left,
                style: metricStyle.copyWith(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        );
    final actionStyle = IconButton.styleFrom(
      fixedSize: const Size.square(44),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      foregroundColor: foreground,
      disabledForegroundColor: foreground.withValues(alpha: .45),
      overlayColor: foreground,
      shape: const CircleBorder(),
    );
    return Container(
      key: const Key('bridge-status-card'),
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 10, vertical: 12)
          : const EdgeInsetsDirectional.fromSTEB(16, 12, 14, 12),
      decoration: paint.decoration(borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                MergeSemantics(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: compact ? 6 : 10,
                      runSpacing: 4,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CustomPaint(
                              key: const Key('bridge-status-pulse'),
                              size: const Size.square(19),
                              painter: _BridgePulsePainter(foreground),
                            ),
                            SizedBox(width: iconColumn - 19),
                            Flexible(
                              child: Text(
                                context.tr('Statut du bridge'),
                                style: metricStyle,
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: compact ? 6 : 10,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: foreground.withValues(alpha: .16),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Text(
                            status,
                            style: metricStyle.copyWith(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: rowGap),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: IntrinsicWidth(
                    child: Table(
                      defaultVerticalAlignment:
                          TableCellVerticalAlignment.middle,
                      columnWidths: {
                        0: FixedColumnWidth(iconColumn),
                        1: const IntrinsicColumnWidth(flex: 1),
                        2: const IntrinsicColumnWidth(),
                      },
                      children: [
                        metric(
                          Icons.forum_outlined,
                          'Conversations actives',
                          active,
                          'conversations',
                        ),
                        const TableRow(
                          children: [
                            SizedBox(height: rowGap),
                            SizedBox.shrink(),
                            SizedBox.shrink(),
                          ],
                        ),
                        metric(
                          Icons.pause_circle_outline_rounded,
                          'Conversations inactives',
                          inactive,
                          'inactive',
                        ),
                        const TableRow(
                          children: [
                            SizedBox(height: rowGap),
                            SizedBox.shrink(),
                            SizedBox.shrink(),
                          ],
                        ),
                        metric(
                          Icons.archive_outlined,
                          'Conversations archivées',
                          archived,
                          'archived',
                        ),
                        const TableRow(
                          children: [
                            SizedBox(height: rowGap),
                            SizedBox.shrink(),
                            SizedBox.shrink(),
                          ],
                        ),
                        metric(
                          Icons.shield_outlined,
                          'Actions requises',
                          pending,
                          'actions',
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: foreground.withValues(alpha: .14),
            shape: const StadiumBorder(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (loading)
                  SizedBox.square(
                    dimension: 44,
                    child: Center(
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: foreground,
                        ),
                      ),
                    ),
                  )
                else
                  IconButton(
                    tooltip: context.tr('Actualiser'),
                    onPressed: onRefresh,
                    style: actionStyle,
                    icon: const Icon(Icons.refresh_rounded, size: 22),
                  ),
                SizedBox(
                  width: 20,
                  child: Divider(
                    height: 1,
                    color: foreground.withValues(alpha: .32),
                  ),
                ),
                IconButton(
                  key: const Key('new-conversation-button'),
                  tooltip: context.tr('Nouvelle conversation'),
                  onPressed: onCreate,
                  style: actionStyle,
                  icon: const Icon(Icons.add_rounded, size: 24),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BridgeSetup extends StatelessWidget {
  const _BridgeSetup({required this.onConfigure});
  final VoidCallback onConfigure;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(32),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        CakeIconTitle(
          icon: Icons.laptop_mac_rounded,
          iconColor: context.cakeColor(AppThemeKey.brandAccent),
          title: context.tr('Connecter cette machine'),
          style: Theme.of(context).textTheme.headlineSmall
              ?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          context.tr(
            'Configurez une seule connexion. Les projets et conversations seront ensuite détectés automatiquement.',
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: onConfigure,
          icon: const Icon(Icons.vpn_key_outlined),
          label: Text(context.tr('Configurer le Bridge')),
        ),
      ],
    ),
  );
}

class _WaitingForConversations extends StatelessWidget {
  const _WaitingForConversations({
    required this.bridgeOnline,
    required this.loading,
    required this.error,
    required this.onRefresh,
  });

  final bool bridgeOnline;
  final bool loading;
  final String? error;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final title = loading
        ? context.tr('Recherche du Bridge…')
        : bridgeOnline
        ? context.tr('En attente d’une conversation')
        : context.tr('Bridge indisponible');
    final message = loading
        ? context.tr('La connexion sécurisée est en cours d’établissement.')
        : bridgeOnline
        ? context.tr(
            'Ouvrez une conversation Codex dans IntelliJ ou un terminal. Elle apparaîtra ici automatiquement.',
          )
        : context.tr(
            'Vérifiez le tunnel WireGuard intégré et le backend, puis actualisez la connexion.',
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 20, 32, 64),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          CakeIconTitle(
            icon: bridgeOnline
                ? Icons.radar_rounded
                : Icons.portable_wifi_off_rounded,
            iconColor: context.cakeColor(AppThemeKey.brandAccent),
            title: title,
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: context.cakeColor(AppThemeKey.textSecondary),
              height: 1.4,
            ),
          ),
          if (!bridgeOnline && !loading) ...[
            if (error != null) ...[
              const SizedBox(height: 10),
              Text(
                error!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 12,
                ),
              ),
            ],
            const SizedBox(height: 18),
            OutlinedButton.icon(
              onPressed: onRefresh,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(context.tr('Réessayer')),
            ),
          ],
        ],
      ),
    );
  }
}

class _CardStatus {
  const _CardStatus(
    this.label,
    this.color, {
    this.icon,
    this.preview,
    this.progress,
  });
  final String label;
  final Color color;
  final IconData? icon;
  final String? preview;
  final String? progress;
}

class _ConversationCard extends StatelessWidget {
  const _ConversationCard({
    required this.runtime,
    required this.onOpen,
    this.selected = false,
    required this.onAction,
    this.updating = false,
  });

  final ProjectRuntime runtime;
  final VoidCallback onOpen;
  final bool selected;
  final ValueChanged<ConversationAction> onAction;
  final bool updating;
  static const gold = Color(0xFFFFBD28);

  _CardStatus _status(BuildContext context) {
    final muted = context.cakeColor(AppThemeKey.textSecondary);
    final accent = context.cakeColor(AppThemeKey.brandAccent);
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (runtime.archived) return _CardStatus('Archivée', muted);

    final pending = runtime.approvals;
    if (pending.isNotEmpty) {
      final questions = pending.where((request) => request.isQuestion);
      final question = questions
          .expand((request) {
            final values = request.questions;
            return values is List ? values.whereType<Map>() : const <Map>[];
          })
          .map((q) => q['question'])
          .whereType<String>()
          .where((text) => text.trim().isNotEmpty)
          .firstOrNull;
      final permission = pending.any(
        (request) => request.method.endsWith('/requestApproval'),
      );
      final count = context.counted(
        pending.length == 1
            ? '{n} demande en attente'
            : '{n} demandes en attente',
        pending.length,
      );
      if (question != null && !permission) {
        return _CardStatus(
          'Question',
          dark ? const Color(0xffd0b5ff) : const Color(0xff65439a),
          icon: Icons.help_outline_rounded,
          preview: pending.length == 1 ? question : count,
        );
      }
      final warning = dark
          ? context.cakeColor(AppThemeKey.warning)
          : const Color(0xff895000);
      if (permission && question == null) {
        final reason = pending.first.reason.trim();
        return _CardStatus(
          'Autorisation',
          warning,
          icon: Icons.shield_outlined,
          preview: pending.length == 1 && reason.isNotEmpty ? reason : count,
        );
      }
      return _CardStatus(
        'Action requise',
        warning,
        icon: Icons.pending_actions_rounded,
        preview: permission && question != null
            ? context.tr('Question et autorisation en attente')
            : count,
      );
    }
    if (runtime.indexedOnly) return _CardStatus('Inactive', muted);
    if (!runtime.connected) return _CardStatus('Hors ligne', muted);
    if (!runtime.turnInProgress && runtime.planId.isNotEmpty) {
      return _CardStatus(
        'Plan à valider',
        dark ? context.cakeColor(AppThemeKey.warning) : const Color(0xff895000),
        icon: Icons.fact_check_outlined,
        preview: context.tr('Affiner le plan ou lancer son implémentation'),
      );
    }
    if (runtime.implementing) {
      return _CardStatus(
        'Implémentation en cours',
        accent,
        icon: Icons.play_arrow_rounded,
      );
    }
    if (runtime.turnInProgress && runtime.planning) {
      return _CardStatus(
        'Planification en cours',
        dark ? const Color(0xffcebcff) : const Color(0xff6241a4),
        icon: Icons.fact_check_outlined,
      );
    }
    if (runtime.turnInProgress) {
      final plan = latestConversationPlan(
        runtime.events,
        turnId: runtime.turnId,
      );
      final step = plan?.currentStep;
      if (plan != null &&
          step != null &&
          step.status == ConversationPlanStepStatus.inProgress) {
        return _CardStatus(
          'Étape',
          accent,
          icon: Icons.checklist_rounded,
          progress: '${plan.steps.indexOf(step) + 1}/${plan.steps.length}',
          preview: step.step,
        );
      }
      return _CardStatus(
        runtime.source == 'console' ? 'Console en cours' : 'En cours',
        accent,
        icon: Icons.bolt_rounded,
        preview: context.tr('Codex travaille…'),
      );
    }
    switch (runtime.turnOutcome) {
      case TurnOutcome.completed:
        return _CardStatus(
          'Terminée',
          dark
              ? context.cakeColor(AppThemeKey.success)
              : const Color(0xff13654f),
          icon: Icons.check_circle_outline_rounded,
          preview: runtime.lastTurnReply ?? context.tr('Tâche terminée'),
        );
      case TurnOutcome.failed:
        return _CardStatus(
          'Échec',
          dark ? context.cakeColor(AppThemeKey.error) : const Color(0xffa13240),
          icon: Icons.error_outline_rounded,
          preview: context.tr('La tâche a échoué.'),
        );
      case TurnOutcome.interrupted:
        return _CardStatus(
          'Interrompue',
          muted,
          icon: Icons.pause_circle_outline_rounded,
          preview: context.tr('La tâche a été interrompue.'),
        );
      case null:
        return _CardStatus(
          runtime.source == 'console'
              ? runtime.canPrompt
                    ? 'Console prête'
                    : 'Connexion console…'
              : 'Prête',
          accent,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status(context);
    final previewStyle = DefaultTextStyle.of(context).style
        .merge(TextStyle(color: context.cakeColor(AppThemeKey.textSecondary)));
    final previewMetrics = TextPainter(
      text: TextSpan(text: ' ', style: previewStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    final previewHeight = previewMetrics.preferredLineHeight;
    previewMetrics.dispose();
    final preview = runtime.indexedOnly
        ? '${MaterialLocalizations.of(context).formatShortDate(runtime.lastActivity.toLocal())} · ${runtime.projectDirectory}'
        : status.preview ??
              (runtime.events.any(
                    (event) =>
                        event.kind != 'connection' &&
                        event.text.trim().isNotEmpty,
                  )
                  ? runtime.latestText
                  : context.tr(runtime.latestText));
    final accent = context.cakeColor(AppThemeKey.brandAccent);
    final surface = context.cakeColor(AppThemeKey.cardBackground);
    return Semantics(
      selected: selected,
      child: Card(
        color: selected
            ? context.cakeColor(AppThemeKey.tableSelectedBackground)
            : surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected
                ? accent
                : runtime.favorite
                ? Color.alphaBlend(gold.withValues(alpha: .55), surface)
                : context.cakeColor(AppThemeKey.borderDivider),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onOpen,
          hoverColor: accent.withValues(alpha: .08),
          focusColor: accent.withValues(alpha: .12),
          highlightColor: accent.withValues(alpha: .08),
          splashColor: accent.withValues(alpha: .12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        12,
                        12,
                        0,
                        0,
                      ),
                      child: _header(context, status),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 4, top: 2),
                    child: _actions(context),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(minHeight: previewHeight),
                      child: Text(
                        conversationPreview(preview),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: previewStyle,
                      ),
                    ),
                    if (runtime.error != null) ...[
                      const SizedBox(height: 5),
                      Text(
                        context.tr(runtime.error!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, _CardStatus status) {
    final color = status.color;
    final label = [context.tr(status.label), ?status.progress].join(' ');
    final project = runtime.projectLabel;
    final showProject = project.isNotEmpty && project != runtime.dashboardName;
    return Row(
      children: [
        _ConversationFavorite(
          id: runtime.runtimeId,
          favorite: runtime.favorite,
          updating: updating,
          onToggle: () => onAction(ConversationAction.favorite),
          color: runtime.connected
              ? context.cakeColor(AppThemeKey.brandAccent)
              : context.cakeColor(AppThemeKey.textSecondary),
          icon: runtime.source == 'console'
              ? Icons.terminal_rounded
              : Icons.code_rounded,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Tooltip(
                message: runtime.dashboardName,
                child: Text(
                  runtime.dashboardName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                    height: 1.3,
                  ),
                ),
              ),
              const SizedBox(height: 5),
              LayoutBuilder(
                builder: (context, constraints) => Row(
                  children: [
                    Container(
                      constraints: BoxConstraints(
                        maxWidth:
                            constraints.maxWidth * (showProject ? .68 : 1),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Tooltip(
                        message: label,
                        excludeFromSemantics: true,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (status.icon case final icon?) ...[
                              Icon(icon, size: 14, color: color),
                              const SizedBox(width: 4),
                            ],
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: color,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (showProject) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Tooltip(
                          message: runtime.projectDirectory.isEmpty
                              ? project
                              : runtime.projectDirectory,
                          child: Text(
                            project,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: context.cakeColor(
                                AppThemeKey.textSecondary,
                              ),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _actions(BuildContext context) => SizedBox.square(
    dimension: 44,
    child: updating
        ? const Center(
            child: SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        : ConversationActionsMenu(
            runtime: runtime,
            card: true,
            onSelected: onAction,
          ),
  );
}

class _ConversationFavorite extends StatefulWidget {
  const _ConversationFavorite({
    required this.id,
    required this.favorite,
    required this.updating,
    required this.onToggle,
    required this.color,
    required this.icon,
  });

  final String id;
  final bool favorite;
  final bool updating;
  final VoidCallback onToggle;
  final Color color;
  final IconData icon;

  @override
  State<_ConversationFavorite> createState() => _ConversationFavoriteState();
}

class _ConversationFavoriteState extends State<_ConversationFavorite> {
  // A reordered card under a stationary mouse must not preview a second toggle.
  bool _preview = false;
  bool _clicked = false;

  void _toggle() {
    if (widget.updating) return;
    if (_preview) {
      setState(() {
        _preview = false;
        _clicked = true;
      });
    }
    widget.onToggle();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    toggled: widget.favorite,
    enabled: !widget.updating,
    label: context.tr(
      widget.favorite ? 'Retirer des favoris' : 'Ajouter aux favoris',
    ),
    child: MouseRegion(
      onHover: (_) {
        if (!_preview && !_clicked && !widget.updating) {
          setState(() => _preview = true);
        }
      },
      onExit: (_) {
        _clicked = false;
        if (_preview) setState(() => _preview = false);
      },
      child: InkWell(
        key: Key('conversation-favorite-button-${widget.id}'),
        onTap: _toggle,
        borderRadius: BorderRadius.circular(12),
        hoverColor: Colors.transparent,
        child: SizedBox.square(
          dimension: 44,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: widget.color.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(widget.icon, color: widget.color, size: 20),
              ),
              if (widget.favorite != _preview)
                PositionedDirectional(
                  top: -1,
                  end: -1,
                  child: Icon(
                    Icons.star_rounded,
                    key: Key('favorite-star-${widget.id}'),
                    size: 19,
                    color: _ConversationCard.gold,
                    shadows: const [
                      Shadow(
                        color: Color(0x99755200),
                        blurRadius: 1.5,
                        offset: Offset(0, .5),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class ProjectEditor extends StatefulWidget {
  const ProjectEditor({
    super.key,
    this.initial,
    this.appearance,
    this.language,
    this.sleepSettings,
    this.liveController,
    this.pushStatus,
    this.onPreventSleepChanged,
    this.onSilentModeChanged,
    this.onPhoneNotificationsChanged,
    this.onRestartBackend,
    this.onShutdownFrontend,
    this.onDelete,
    this.scanEnrollment,
    this.wireGuard = const WireGuardBridge(),
    this.initialTab,
  });
  final ProjectConfig? initial;
  final BridgeAppearance? appearance;
  final BridgeLanguage? language;
  final BrokerSleepSettings? sleepSettings;
  final BridgeController? liveController;
  final BrokerPushStatus? pushStatus;
  final Future<BrokerSleepSettings> Function(bool enabled)?
  onPreventSleepChanged;
  final Future<BrokerSleepSettings> Function(bool enabled)? onSilentModeChanged;
  final Future<BrokerSleepSettings> Function(bool enabled)?
  onPhoneNotificationsChanged;
  final Future<void> Function()? onRestartBackend;
  final Future<void> Function()? onShutdownFrontend;
  final Future<void> Function()? onDelete;
  final Future<BridgeEnrollment?> Function(BuildContext context)?
  scanEnrollment;
  final WireGuardBridge wireGuard;
  final PreferenceTab? initialTab;

  @override
  State<ProjectEditor> createState() => _ProjectEditorState();
}

class _ProjectEditorState extends State<ProjectEditor> {
  final formKey = GlobalKey<FormState>();
  final workspaceKey = GlobalKey<PreferencesWorkspaceState>();
  late String connectionName = widget.initial?.name ?? 'Codex Bridge';
  late final TextEditingController baseUrl = TextEditingController(
    text:
        widget.initial?.baseUrl ??
        (defaultTargetPlatform == TargetPlatform.android
            ? 'http://10.14.0.1:8787'
            : 'http://127.0.0.1:8786'),
  );
  late final TextEditingController token = TextEditingController(
    text: widget.initial?.token ?? '',
  );
  late final TextEditingController wireGuardEndpoint = TextEditingController(
    text: widget.initial?.wireGuardEndpoint ?? '',
  );
  late final TextEditingController wireGuardAddress = TextEditingController(
    text: widget.initial?.wireGuardAddress ?? '10.14.0.2/32',
  );
  late final TextEditingController wireGuardPrivateKey = TextEditingController(
    text: widget.initial?.wireGuardPrivateKey ?? '',
  );
  late final TextEditingController wireGuardPublicKey = TextEditingController(
    text: widget.initial?.wireGuardPublicKey ?? '',
  );
  late final TextEditingController wireGuardPeerPublicKey =
      TextEditingController(text: widget.initial?.wireGuardPeerPublicKey ?? '');
  late bool enabled = widget.initial?.enabled ?? true;
  late bool wireGuardEnabled = widget.initial?.wireGuardEnabled ?? false;
  bool obscureToken = true;
  bool obscureWireGuardPrivateKey = true;
  bool saving = false;
  bool updatingPreventSleep = false;
  bool updatingSilentMode = false;
  bool updatingPhoneNotifications = false;
  bool restartingBackend = false;
  bool shuttingDownFrontend = false;
  late BrokerSleepSettings? sleepSettings = widget.sleepSettings;

  @override
  void initState() {
    super.initState();
    widget.liveController?.addListener(_syncSettings);
  }

  void _syncSettings() {
    final current = widget.liveController?.sleepSettings(
      widget.initial?.id ?? '',
    );
    if (current != null && current != sleepSettings) {
      setState(() => sleepSettings = current);
    }
  }

  @override
  void dispose() {
    widget.liveController?.removeListener(_syncSettings);
    baseUrl.dispose();
    token.dispose();
    wireGuardEndpoint.dispose();
    wireGuardAddress.dispose();
    wireGuardPrivateKey.dispose();
    wireGuardPublicKey.dispose();
    wireGuardPeerPublicKey.dispose();
    super.dispose();
  }

  Future<void> _save({String? derivedWireGuardPublicKey}) async {
    if (!formKey.currentState!.validate()) return;
    setState(() => saving = true);
    if (wireGuardEnabled) {
      try {
        wireGuardPublicKey.text =
            derivedWireGuardPublicKey ??
            await widget.wireGuard.derivePublicKey(
              wireGuardPrivateKey.text.trim(),
            );
      } on PlatformException catch (error) {
        if (!mounted) return;
        setState(() => saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error.message ?? context.tr('La clé privée est invalide.'),
            ),
          ),
        );
        return;
      }
    }
    if (!mounted) return;
    workspaceKey.currentState!.close(
      ProjectConfig(
        id:
            widget.initial?.id ??
            'bridge-${DateTime.now().microsecondsSinceEpoch}',
        name: connectionName.trim().isEmpty ? 'Codex Bridge' : connectionName,
        baseUrl: baseUrl.text.trim().replaceFirst(RegExp(r'/$'), ''),
        token: token.text.trim(),
        enabled: enabled,
        wireGuardEnabled: wireGuardEnabled,
        wireGuardAddress: wireGuardAddress.text.trim(),
        wireGuardEndpoint: wireGuardEndpoint.text.trim(),
        wireGuardPrivateKey: wireGuardPrivateKey.text.trim(),
        wireGuardPublicKey: wireGuardPublicKey.text.trim(),
        wireGuardPeerPublicKey: wireGuardPeerPublicKey.text.trim(),
      ),
    );
  }

  Future<void> _generateWireGuardKeys() async {
    try {
      final pair = await widget.wireGuard.generateKeyPair();
      if (!mounted) return;
      setState(() {
        wireGuardPrivateKey.text = pair.privateKey;
        wireGuardPublicKey.text = pair.publicKey;
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.message ?? context.tr('Génération impossible.')),
        ),
      );
    }
  }

  Future<void> _scanEnrollment() async {
    final scan = widget.scanEnrollment ?? scanBridgeEnrollment;
    final enrollment = await scan(context);
    if (enrollment == null || !mounted) return;
    late final String derivedPublicKey;
    try {
      derivedPublicKey = await widget.wireGuard.derivePublicKey(
        enrollment.wireGuardPrivateKey,
      );
      if (!mounted) return;
      if (enrollment.wireGuardPublicKey.isNotEmpty &&
          derivedPublicKey != enrollment.wireGuardPublicKey) {
        throw FormatException(
          context.tr('Les clés WireGuard du QR code ne correspondent pas.'),
        );
      }
    } on Object catch (error) {
      if (!mounted) return;
      final message = error is FormatException
          ? error.message.toString()
          : context.tr('La paire de clés WireGuard du QR code est invalide.');
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    if (!mounted) return;
    setState(() {
      connectionName = enrollment.name;
      baseUrl.text = enrollment.baseUrl;
      token.text = enrollment.token;
      wireGuardAddress.text = enrollment.wireGuardAddress;
      wireGuardEndpoint.text = enrollment.wireGuardEndpoint;
      wireGuardPrivateKey.text = enrollment.wireGuardPrivateKey;
      wireGuardPublicKey.text = derivedPublicKey;
      wireGuardPeerPublicKey.text = enrollment.wireGuardPeerPublicKey;
      enabled = true;
      wireGuardEnabled = true;
      obscureToken = true;
      obscureWireGuardPrivateKey = true;
    });
    await _save(derivedWireGuardPublicKey: derivedPublicKey);
  }

  Future<void> _setPreventSleep(bool enabled) async {
    final update = widget.onPreventSleepChanged;
    if (update == null || updatingPreventSleep) return;
    setState(() => updatingPreventSleep = true);
    try {
      final updated = await update(enabled);
      if (!mounted) return;
      setState(() => sleepSettings = updated);
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
    } finally {
      if (mounted) setState(() => updatingPreventSleep = false);
    }
  }

  Future<void> _setSilentMode(bool enabled) async {
    final update = widget.onSilentModeChanged;
    if (update == null || updatingSilentMode) return;
    setState(() => updatingSilentMode = true);
    try {
      final updated = await update(enabled);
      if (!mounted) return;
      setState(() => sleepSettings = updated);
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
    } finally {
      if (mounted) setState(() => updatingSilentMode = false);
    }
  }

  Future<void> _setPhoneNotifications(bool enabled) async {
    final update = widget.onPhoneNotificationsChanged;
    if (update == null || updatingPhoneNotifications) return;
    setState(() => updatingPhoneNotifications = true);
    try {
      final updated = await update(enabled);
      if (!mounted) return;
      setState(() => sleepSettings = updated);
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
    } finally {
      if (mounted) setState(() => updatingPhoneNotifications = false);
    }
  }

  Future<bool?> _confirmPreferenceAction({
    required IconData icon,
    required String title,
    required String message,
    required String action,
    bool destructive = false,
  }) => showDialog<bool>(
    context: context,
    builder: (context) => Dialog(
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: context.cakeColor(AppThemeKey.cardBackground),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CakeDialogHeader(
                icon: icon,
                title: context.tr(title),
                closeTooltip: context.tr('Fermer'),
                onClose: () => Navigator.pop(context, false),
              ),
              Padding(
                padding: PreferenceSection.inset(context),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 20,
                  children: [
                    Text(
                      context.tr(message),
                      style: const TextStyle(height: 1.45),
                    ),
                    Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: Text(context.tr('Annuler')),
                        ),
                        FilledButton.icon(
                          onPressed: () => Navigator.pop(context, true),
                          style: destructive
                              ? FilledButton.styleFrom(
                                  backgroundColor: Theme.of(context)
                                      .colorScheme
                                      .error,
                                  foregroundColor: Theme.of(context)
                                      .colorScheme
                                      .onError,
                                )
                              : null,
                          icon: Icon(icon, size: 20),
                          label: Text(context.tr(action)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Future<void> _restartBackend() async {
    final restart = widget.onRestartBackend;
    if (restart == null || restartingBackend) return;
    final confirmed = await _confirmPreferenceAction(
      icon: Icons.restart_alt_rounded,
      title: 'Relancer le backend ?',
      message:
          'Les conversations IntelliJ resteront ouvertes et l’application '
          'attendra leur reconnexion. Évitez de relancer pendant une demande '
          'd’autorisation en attente.',
      action: 'Relancer',
    );
    if (confirmed != true || !mounted) return;
    setState(() => restartingBackend = true);
    try {
      await restart();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr('Backend relancé, conversations reconnectées.'),
          ),
        ),
      );
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
    } finally {
      if (mounted) setState(() => restartingBackend = false);
    }
  }

  Future<void> _shutdownFrontend() async {
    final shutdown = widget.onShutdownFrontend;
    if (shutdown == null || shuttingDownFrontend) return;
    final confirmed = await _confirmPreferenceAction(
      icon: Icons.power_settings_new_rounded,
      title: 'Éteindre Codex Bridge ?',
      message:
          'L’application et son tunnel privé seront arrêtés, et cet appareil '
          'sera retiré des notifications push. Il sera automatiquement '
          'réinscrit lorsque vous ouvrirez de nouveau l’application.',
      action: 'Éteindre',
    );
    if (confirmed != true || !mounted) return;
    setState(() => shuttingDownFrontend = true);
    try {
      await shutdown();
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
    } finally {
      if (mounted) setState(() => shuttingDownFrontend = false);
    }
  }

  String get _preventSleepSubtitle {
    final settings = sleepSettings;
    if (settings == null) {
      return context.tr(
        'État indisponible : actualisez le Bridge puis rouvrez cet écran.',
      );
    }
    if (!settings.supported) {
      return settings.error.isEmpty
          ? context.tr('Fonction non prise en charge sur cette machine.')
          : settings.error;
    }
    if (settings.error.isNotEmpty) return settings.error;
    if (!settings.preventSleep) {
      return context.tr(
        'La machine peut suivre ses réglages de veille habituels.',
      );
    }
    return settings.active
        ? context.tr('Active tant que le backend Codex Bridge fonctionne.')
        : context.tr('Activation de l’inhibition de veille…');
  }

  String? _validateWireGuardKey(String? value) {
    if (!wireGuardEnabled) return null;
    final key = value?.trim() ?? '';
    if (!RegExp(r'^[A-Za-z0-9+/]{43}=$').hasMatch(key)) {
      return context.tr('Saisissez une clé WireGuard valide.');
    }
    return null;
  }

  String? _validateEndpoint(String? value) {
    if (!wireGuardEnabled) return null;
    final endpoint = value?.trim() ?? '';
    final separator = endpoint.lastIndexOf(':');
    final port = separator < 0
        ? null
        : int.tryParse(endpoint.substring(separator + 1));
    if (separator <= 0 || port == null || port < 1 || port > 65535) {
      return context.tr('Utilisez le format nom-ou-ip:port.');
    }
    return null;
  }

  String? _validateWireGuardAddress(String? value) {
    if (!wireGuardEnabled) return null;
    final match = RegExp(r'^10\.14\.0\.(\d{1,3})/32$')
        .firstMatch(value?.trim() ?? '');
    final host = match == null ? null : int.tryParse(match.group(1)!);
    if (host == null || host < 2 || host > 254) {
      return context.tr(
        'Utilisez une adresse de 10.14.0.2/32 à 10.14.0.254/32.',
      );
    }
    return null;
  }

  bool get _wireGuardEndpointIsLocalOnly {
    final endpoint = wireGuardEndpoint.text.trim();
    final separator = endpoint.lastIndexOf(':');
    if (separator <= 0) return false;
    final host = endpoint
        .substring(0, separator)
        .replaceAll(RegExp(r'^\[|\]$'), '');
    if (host == 'localhost' || host == '::1') return true;
    final octets = host.split('.').map(int.tryParse).toList();
    if (octets.length != 4 || octets.any((value) => value == null)) {
      return false;
    }
    final first = octets[0]!;
    final second = octets[1]!;
    return first == 10 ||
        first == 127 ||
        (first == 172 && second >= 16 && second <= 31) ||
        (first == 192 && second == 168) ||
        (first == 169 && second == 254);
  }

  Future<void> _delete() async {
    final confirmed = await _confirmPreferenceAction(
      icon: Icons.delete_outline_rounded,
      title: 'Supprimer cette connexion ?',
      message: 'La configuration du Bridge et son jeton seront retirés de cet appareil.',
      action: 'Supprimer',
      destructive: true,
    );
    if (confirmed != true || widget.onDelete == null) return;
    await widget.onDelete!();
    if (mounted) workspaceKey.currentState!.close();
  }

  Widget _saveAction() => PreferenceAction(
    child: FilledButton.icon(
      key: const Key('preferences-save'),
      onPressed: saving ? null : _save,
      icon: const Icon(Icons.save_outlined),
      label: Text(
        saving ? context.tr('Validation…') : context.tr('Enregistrer'),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Form(
    key: formKey,
    child: PreferencesWorkspace(
      key: workspaceKey,
      initialTab: widget.initialTab ?? PreferenceTab.general,
      openInitialTab: widget.initialTab != null,
      children: {
        PreferenceTab.general: GeneralPreferences(
          controller: widget.liveController,
          connectionId: widget.initial?.id,
          appearance: widget.appearance,
          language: widget.language,
        ),
        PreferenceTab.connection: PreferencePage(
          'connection',
          children: [
            if (defaultTargetPlatform == TargetPlatform.android) ...[
              PreferenceSection(
                key: const Key('preferences-enrollment-section'),
                icon: Icons.qr_code_scanner_rounded,
                title: context.tr('Configuration par QR code'),
                description: context.tr(
                  'Import automatique de la connexion et des clés de l’appareil',
                ),
                children: [
                  Text(
                    context.tr(
                      'Dans le tableau de bord du backend, utilisez [a] Ajouter un appareil. '
                      'Le QR code enregistre la connexion et active immédiatement le tunnel, sans saisie manuelle.',
                    ),
                    style: TextStyle(
                      color: context.cakeColor(AppThemeKey.textSecondary),
                      height: 1.35,
                    ),
                  ),

                  PreferenceAction(
                    child: FilledButton.tonalIcon(
                      key: const Key('scan-enrollment-button'),
                      onPressed: _scanEnrollment,
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      label: Text(context.tr('Scanner la configuration')),
                    ),
                  ),
                ],
              ),
            ],
            PreferenceSection(
              key: const Key('preferences-connection-section'),
              icon: Icons.link_rounded,
              title: context.tr('Connexion'),
              description: context.tr('Identité et accès sécurisé au Bridge'),
              children: [
                TextFormField(
                  controller: baseUrl,
                  decoration: InputDecoration(
                    labelText: context.tr('URL du bridge'),
                    hintText: defaultTargetPlatform == TargetPlatform.android
                        ? 'http://10.14.0.1:8787'
                        : 'http://127.0.0.1:8786',
                    prefixIcon: Icon(Icons.vpn_lock_outlined),
                  ),
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.next,
                  validator: (value) {
                    final uri = Uri.tryParse(value?.trim() ?? '');
                    if (uri == null ||
                        !uri.hasAuthority ||
                        (uri.scheme != 'http' && uri.scheme != 'https')) {
                      return context.tr('Saisissez une URL HTTP(S) valide.');
                    }
                    return null;
                  },
                ),
                TextFormField(
                  controller: token,
                  obscureText: obscureToken,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: context.tr('Jeton partagé'),
                    prefixIcon: const Icon(Icons.key_rounded),
                    suffixIcon: IconButton(
                      onPressed: () =>
                          setState(() => obscureToken = !obscureToken),
                      icon: Icon(
                        obscureToken
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                  validator: (value) => (value?.trim().length ?? 0) < 32
                      ? context.tr(
                          'Le jeton doit contenir au moins 32 caractères.',
                        )
                      : null,
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.link_rounded),
                  value: enabled,
                  onChanged: (value) => setState(() => enabled = value),
                  title: Text(context.tr('Connexion active')),
                  subtitle: Text(
                    context.tr(
                      'Le direct fonctionne avec une connexion active au Bridge.',
                    ),
                  ),
                ),
                if (defaultTargetPlatform != TargetPlatform.android)
                  _saveAction(),
              ],
            ),
            if (defaultTargetPlatform == TargetPlatform.android) ...[
              PreferenceSection(
                key: const Key('preferences-wireguard-section'),
                icon: Icons.shield_outlined,
                title: context.tr('Accès à distance'),
                description: context.tr(
                  'Tunnel privé réservé à cette application',
                ),
                children: [
                  SwitchListTile(
                    value: wireGuardEnabled,
                    onChanged: (value) =>
                        setState(() => wireGuardEnabled = value),
                    title: Text(context.tr('Tunnel WireGuard intégré')),
                    subtitle: Text(
                      context.tr(
                        'Réservé à Codex Bridge et à 10.14.0.1 uniquement',
                      ),
                    ),
                    secondary: const Icon(Icons.vpn_lock_rounded),
                  ),
                  if (wireGuardEnabled) ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: context.cakeColor(
                          AppThemeKey.tableSelectedBackground,
                        ),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        context.tr(
                          'Les autres applications et le reste d’Internet restent hors du tunnel. Android demandera une autorisation VPN à la première activation.',
                        ),
                        style: TextStyle(
                          color: context.cakeColor(AppThemeKey.brandAccent),
                          height: 1.35,
                        ),
                      ),
                    ),
                    TextFormField(
                      controller: wireGuardAddress,
                      decoration: InputDecoration(
                        labelText: context.tr(
                          'Adresse WireGuard de cet appareil',
                        ),
                        hintText: '10.14.0.2/32',
                        helperMaxLines: 3,
                        helperText: context.tr(
                          'Utilisez une adresse différente sur chaque appareil.',
                        ),
                        prefixIcon: Icon(Icons.phone_android_rounded),
                      ),
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.next,
                      validator: _validateWireGuardAddress,
                    ),
                    TextFormField(
                      controller: wireGuardEndpoint,
                      decoration: InputDecoration(
                        labelText: context.tr(
                          'Endpoint WireGuard de la machine',
                        ),
                        hintText: 'ma-machine.example.net:51820',
                        prefixIcon: Icon(Icons.dns_outlined),
                      ),
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.next,
                      validator: _validateEndpoint,
                      onChanged: (_) => setState(() {}),
                    ),
                    if (_wireGuardEndpointIsLocalOnly) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: context.cakeColor(
                            AppThemeKey.tableSelectedBackground,
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.public_off_rounded,
                              color: context.cakeColor(AppThemeKey.warning),
                            ),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                context.tr(
                                  'Cette adresse est privée : elle fonctionne sur le réseau local, mais pas depuis l’extérieur. Utilisez ici le nom DNS public ou l’adresse IP publique du routeur, avec UDP 51820 redirigé vers cette machine.',
                                ),
                                style: TextStyle(
                                  color: context.cakeColor(
                                    AppThemeKey.textPrimary,
                                  ),
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    TextFormField(
                      controller: wireGuardPeerPublicKey,
                      decoration: InputDecoration(
                        labelText: context.tr(
                          'Clé publique WireGuard de la machine',
                        ),
                        prefixIcon: Icon(Icons.key_outlined),
                      ),
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.next,
                      validator: _validateWireGuardKey,
                    ),
                    TextFormField(
                      controller: wireGuardPrivateKey,
                      decoration: InputDecoration(
                        labelText: context.tr(
                          'Clé privée WireGuard de l’appareil',
                        ),
                        prefixIcon: const Icon(Icons.password_rounded),
                        suffixIcon: IconButton(
                          tooltip: obscureWireGuardPrivateKey
                              ? context.tr('Afficher la clé')
                              : context.tr('Masquer la clé'),
                          onPressed: () => setState(
                            () => obscureWireGuardPrivateKey =
                                !obscureWireGuardPrivateKey,
                          ),
                          icon: Icon(
                            obscureWireGuardPrivateKey
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ),
                      obscureText: obscureWireGuardPrivateKey,
                      autocorrect: false,
                      enableSuggestions: false,
                      validator: _validateWireGuardKey,
                    ),
                    PreferenceAction(
                      child: OutlinedButton.icon(
                        onPressed: _generateWireGuardKeys,
                        icon: const Icon(Icons.autorenew_rounded),
                        label: Text(
                          wireGuardPrivateKey.text.trim().isEmpty
                              ? context.tr('Générer les clés de l’appareil')
                              : context.tr('Générer de nouvelles clés'),
                        ),
                      ),
                    ),
                    if (wireGuardPublicKey.text.trim().isNotEmpty) ...[
                      TextFormField(
                        controller: wireGuardPublicKey,
                        readOnly: true,
                        decoration: InputDecoration(
                          labelText: context.tr('Clé publique de cet appareil'),
                          prefixIcon: const Icon(Icons.phonelink_lock_outlined),
                          suffixIcon: IconButton(
                            tooltip: context.tr('Copier'),
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: wireGuardPublicKey.text),
                              );
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    context.tr('Clé publique copiée.'),
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy_rounded),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        context.tr(
                          'Autorisez cette clé sur le backend avec « codex-bridge phone add ».',
                        ),
                        style: TextStyle(
                          color: context.cakeColor(AppThemeKey.textSecondary),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ],
              ),
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: PreferenceSection.inset(context).left,
                ),
                child: _saveAction(),
              ),
            ],
          ],
        ),
        if (widget.initial != null)
          PreferenceTab.activity: PreferencePage(
            'activity',
            children: [
              PreferenceSection(
                key: const Key('preferences-behavior-section'),
                icon: Icons.settings_suggest_outlined,
                title: context.tr('Fonctionnement'),
                description: context.tr(
                  'Activité en arrière-plan et veille de la machine',
                ),
                children: [
                  Column(
                    children: [
                      if (!kIsWeb &&
                          defaultTargetPlatform == TargetPlatform.macOS) ...[
                        ValueListenableBuilder<bool?>(
                          valueListenable:
                              PushNotifications.instance.macPermission,
                          builder: (context, allowed, _) => ListTile(
                            leading: Icon(
                              allowed == false
                                  ? Icons.notifications_off_outlined
                                  : Icons.desktop_mac_outlined,
                            ),
                            title: Text(context.tr('Notifications système')),
                            subtitle: Text(
                              context.tr(
                                allowed == false
                                    ? 'Autorisez Codex Bridge dans Réglages Système → Notifications.'
                                    : 'Gardez l’application ouverte, même réduite. Firebase n’est pas nécessaire.',
                              ),
                            ),
                          ),
                        ),
                        const Divider(height: 16),
                      ] else if (defaultTargetPlatform ==
                          TargetPlatform.android) ...[
                        ListTile(
                          leading: Icon(
                            firebasePushConfigured &&
                                    widget.pushStatus?.enabled == true
                                ? Icons.notifications_active_outlined
                                : Icons.notifications_off_outlined,
                          ),
                          title: Text(
                            context.tr('Notifications en arrière-plan'),
                          ),
                          subtitle: Text(_pushStatusSubtitle),
                        ),
                        const Divider(height: 16),
                      ],
                      SwitchListTile(
                        key: const Key('phone-notifications-toggle'),
                        value: sleepSettings?.phoneNotifications ?? true,
                        onChanged:
                            sleepSettings != null &&
                                widget.onPhoneNotificationsChanged != null &&
                                !updatingPhoneNotifications
                            ? _setPhoneNotifications
                            : null,
                        title: Text(context.tr('Notifications du Bridge')),
                        subtitle: Text(
                          context.tr(
                            'Ce réglage s’applique à tous les appareils compatibles associés au Bridge. Les alertes Eilik restent indépendantes.',
                          ),
                        ),
                        secondary: updatingPhoneNotifications
                            ? const SizedBox.square(
                                dimension: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                ),
                              )
                            : Icon(
                                sleepSettings?.phoneNotifications != false
                                    ? Icons.notifications_active_outlined
                                    : Icons.notifications_off_outlined,
                              ),
                      ),
                      const Divider(height: 16),
                      SwitchListTile(
                        value: sleepSettings?.preventSleep ?? true,
                        onChanged:
                            sleepSettings?.supported == true &&
                                !updatingPreventSleep
                            ? _setPreventSleep
                            : null,
                        title: Text(
                          context.tr('Empêcher la veille de la machine'),
                        ),
                        subtitle: Text(_preventSleepSubtitle),
                        secondary: updatingPreventSleep
                            ? const SizedBox.square(
                                dimension: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                ),
                              )
                            : Icon(
                                sleepSettings?.active == true
                                    ? Icons.bedtime_off_rounded
                                    : Icons.bedtime_outlined,
                              ),
                      ),
                      const Divider(height: 16),
                      SwitchListTile(
                        key: const Key('silent-mode-toggle'),
                        value: sleepSettings?.silentMode ?? false,
                        onChanged:
                            widget.onSilentModeChanged != null &&
                                !updatingSilentMode
                            ? _setSilentMode
                            : null,
                        title: Text(context.tr('Mode silencieux')),
                        subtitle: Text(
                          context.tr(
                            'Coupe les sons de Codex sur la machine hôte sans désactiver les notifications.',
                          ),
                        ),
                        secondary: updatingSilentMode
                            ? const SizedBox.square(
                                dimension: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                ),
                              )
                            : Icon(
                                sleepSettings?.silentMode == true
                                    ? Icons.volume_off_rounded
                                    : Icons.volume_up_outlined,
                              ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        if (widget.initial != null)
          PreferenceTab.maintenance: PreferencePage(
            'maintenance',
            children: [
              PreferenceSection(
                key: const Key('preferences-maintenance-section'),
                icon: Icons.build_circle_outlined,
                title: context.tr('Relancer le backend'),
                description: context.tr(
                  'Les conversations se reconnectent après le redémarrage du Bridge.',
                ),
                action: OutlinedButton.icon(
                  key: const Key('restart-backend-button'),
                  onPressed: restartingBackend ? null : _restartBackend,
                  icon: restartingBackend
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        )
                      : const Icon(Icons.restart_alt_rounded),
                  label: Text(
                    context.tr(
                      restartingBackend ? 'Reconnexion en cours…' : 'Relancer',
                    ),
                  ),
                ),
              ),
              if (widget.liveController case final controller?)
                CodexUpdatePreferences(
                  controller: controller,
                  connectionId: widget.initial!.id,
                ),
              if (widget.onShutdownFrontend != null)
                PreferenceSection(
                  icon: Icons.power_settings_new_rounded,
                  title: context.tr('Éteindre l’application'),
                  description: context.tr(
                    'Arrête le tunnel. Les alertes push ne maintiennent aucun service ni connexion permanente.',
                  ),
                  action: OutlinedButton.icon(
                    key: const Key('shutdown-frontend-button'),
                    onPressed: shuttingDownFrontend ? null : _shutdownFrontend,
                    icon: shuttingDownFrontend
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          )
                        : const Icon(Icons.power_settings_new_rounded),
                    label: Text(
                      context.tr(
                        shuttingDownFrontend ? 'Arrêt en cours…' : 'Éteindre',
                      ),
                    ),
                  ),
                ),
              if (widget.onDelete != null)
                PreferenceSection(
                  key: const Key('preferences-danger-section'),
                  danger: true,
                  icon: Icons.link_off_rounded,
                  title: context.tr('Supprimer cette connexion'),
                  description: context.tr(
                    'Retire sa configuration de cet appareil.',
                  ),
                  action: TextButton.icon(
                    onPressed: _delete,
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: Text(context.tr('Supprimer')),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      backgroundColor: Theme.of(context).colorScheme.error
                          .withValues(alpha: .08),
                      foregroundColor: PreferenceSection.dangerForeground(
                        context,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        PreferenceTab.documentation: const DocumentationPanel(),
      },
    ),
  );

  String get _pushStatusSubtitle {
    final projectId = widget.initial?.id ?? '';
    return firebasePushStatusSubtitle(
      configured: firebasePushConfigured,
      clientAvailable: PushNotifications.instance.available,
      clientError: PushNotifications.instance.errorFor(projectId),
      push: widget.pushStatus,
      english: context.bridgeEnglish,
      translate: context.tr,
    );
  }
}

String firebasePushStatusSubtitle({
  required bool configured,
  required bool clientAvailable,
  required String? clientError,
  required BrokerPushStatus? push,
  bool english = false,
  String Function(String)? translate,
}) {
  String text(String fr, String en) =>
      translate?.call(fr) ?? (english ? en : fr);
  if (!configured) {
    return text(
      'Mode direct · alertes disponibles lorsque l’application est ouverte',
      'Live mode · alerts available while the app is open',
    );
  }
  if (clientError?.trim().isNotEmpty == true) {
    return '${text('Erreur sur l’appareil : ', 'Device error: ')}${clientError!.trim()}';
  }
  if (!clientAvailable) {
    return text(
      'Firebase indisponible sur cet appareil',
      'Firebase unavailable on this device',
    );
  }
  if (push == null) {
    return text(
      'État Firebase en cours de chargement',
      'Loading Firebase status',
    );
  }
  if (push.error.isNotEmpty) {
    return '${text('Erreur backend : ', 'Backend error: ')}${push.error}';
  }
  if (!push.enabled) {
    return text(
      'Ajoutez firebase-service-account.json sur la machine hôte',
      'Add firebase-service-account.json on the host workstation',
    );
  }
  if (push.devices == 0) {
    return text(
      'Firebase actif · inscription de cet appareil en cours',
      'Firebase enabled · registering this device',
    );
  }
  if (translate != null) {
    return translate(
      push.devices == 1
          ? 'Firebase actif · {n} appareil inscrit'
          : 'Firebase actif · {n} appareils inscrits',
    ).replaceAll('{n}', push.devices.toString());
  }
  if (english) {
    return 'Firebase enabled · ${push.devices} registered device${push.devices > 1 ? 's' : ''}';
  }
  return 'Firebase actif · ${push.devices} appareil${push.devices > 1 ? 's' : ''} inscrit${push.devices > 1 ? 's' : ''}';
}
