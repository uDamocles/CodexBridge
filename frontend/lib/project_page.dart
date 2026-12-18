import 'localization/bridge_language.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:local_auth/local_auth.dart';

import 'design/bridge_theme.dart';
import 'bridge_controller.dart';
import 'dev_relaunch.dart';
import 'models.dart';
import 'localization/ui_labels.dart';
import 'prompt_image_picker.dart';
import 'prompt_clipboard.dart';
import 'prompt_input.dart';
import 'terminal_page.dart';
import 'file_changes.dart';
import 'conversation_markdown.dart';
import 'conversation_activity.dart';

Future<void> toggleConversationArchive(
  BuildContext context,
  BridgeController controller,
  ProjectRuntime runtime, {
  VoidCallback? onStart,
}) async {
  final archive = !runtime.archived;
  final removeFavorite = archive && runtime.favorite;
  if (removeFavorite) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        backgroundColor: context.cakeColor(AppThemeKey.cardBackground),
        surfaceTintColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CakeDialogHeader(
                  icon: Icons.archive_outlined,
                  title: context.tr('Archiver ce favori ?'),
                  closeTooltip: context.tr('Fermer'),
                  onClose: () => Navigator.pop(context, false),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                  child: Text(
                    context.tr(
                      'Cette conversation sera retirée de vos favoris si vous l’archivez.',
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(context.tr('Annuler')),
                      ),
                      FilledButton(
                        key: const Key('confirm-archive-favorite'),
                        onPressed: () => Navigator.pop(context, true),
                        child: Text(context.tr('Archiver')),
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
    if (confirmed != true || !context.mounted || runtime.archived) return;
  }
  onStart?.call();
  await controller.setConversationArchived(
    runtime.runtimeId,
    archive,
    removeFavorite: removeFavorite,
  );
}

enum ConversationAction {
  refresh,
  interrupt,
  rename,
  favorite,
  archive,
  terminal,
  close,
}

class ConversationActionsMenu extends StatelessWidget {
  const ConversationActionsMenu({
    super.key,
    required this.runtime,
    required this.onSelected,
    this.card = false,
  });

  final ProjectRuntime runtime;
  final ValueChanged<ConversationAction> onSelected;
  final bool card;

  @override
  Widget build(BuildContext context) {
    Widget action(ConversationAction value, IconData icon, String label) =>
        MenuItemButton(
          key: Key('${value.name}-conversation-${runtime.runtimeId}'),
          style: cakeMenuItemStyle(context),
          leadingIcon: Icon(
            icon,
            size: 20,
            color: context.cakeColor(AppThemeKey.textSecondary),
          ),
          onPressed: () => onSelected(value),
          child: Text(context.tr(label)),
        );
    final width =
        (MediaQuery.textScalerOf(context).scale(14) * (card ? 11 : 15) + 70)
            .clamp(0.0, MediaQuery.sizeOf(context).width - 24);
    return MenuAnchor(
      style: cakeDropdownMenuStyle(context).copyWith(
        alignment: AlignmentDirectional.bottomEnd,
        fixedSize: WidgetStatePropertyAll(Size.fromWidth(width)),
      ),
      alignmentOffset: Offset(-width, 4),
      menuChildren: [
        if (!card) ...[
          action(
            ConversationAction.refresh,
            Icons.refresh_rounded,
            'Actualiser',
          ),
          if (runtime.connected &&
              runtime.turnInProgress &&
              runtime.canInterrupt &&
              !runtime.archived)
            action(
              ConversationAction.interrupt,
              Icons.stop_circle_outlined,
              'Interrompre',
            ),
          if (runtime.canOpenTerminal && !runtime.archived)
            action(
              ConversationAction.terminal,
              Icons.terminal_rounded,
              'Commandes / · Terminal Codex',
            ),
          action(ConversationAction.rename, Icons.edit_outlined, 'Renommer'),
        ],
        action(
          ConversationAction.favorite,
          runtime.favorite ? Icons.star_rounded : Icons.star_outline_rounded,
          runtime.favorite ? 'Retirer des favoris' : 'Ajouter aux favoris',
        ),
        action(
          ConversationAction.archive,
          runtime.archived ? Icons.unarchive_outlined : Icons.archive_outlined,
          runtime.archived ? 'Désarchiver' : 'Archiver',
        ),
        if (!card) ...[
          const Divider(height: 9, indent: 10, endIndent: 10),
          action(ConversationAction.close, Icons.close_rounded, 'Fermer'),
        ],
      ],
      builder: (context, menu, child) => IconButton(
        key: card
            ? Key('conversation-menu-${runtime.runtimeId}')
            : const Key('conversation-detail-menu'),
        tooltip: context.tr('Actions de la conversation'),
        icon: const Icon(Icons.more_vert_rounded),
        color: card ? context.cakeColor(AppThemeKey.textSecondary) : null,
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
}

class ConversationHeading extends StatelessWidget {
  const ConversationHeading({
    super.key,
    required this.runtime,
    required this.canResume,
    required this.inline,
    this.weeklyLimit,
    this.weeklyReserve = 0,
    this.compact = false,
  });
  final ProjectRuntime runtime;
  final bool canResume;
  final bool inline;
  final WeeklyLimit? weeklyLimit;
  final int weeklyReserve;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final title = Tooltip(
      message: runtime.displayName,
      child: Text(
        runtime.displayName,
        key: const Key('conversation-heading'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w800,
          fontSize: compact ? 17 : 20,
        ),
      ),
    );
    final details = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: inline
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        Tooltip(
          message: [
            runtime.projectDirectory,
            if (runtime.model.isNotEmpty)
              '${context.tr('Modèle')} : ${runtime.model} ${runtime.reasoningEffort}',
          ].join('\n'),
          child: Text(
            [
              runtime.projectLabel,
              if (runtime.model.isNotEmpty)
                [
                  runtime.model,
                  runtime.reasoningEffort,
                ].where((value) => value.isNotEmpty).join(' · '),
            ].join(' · '),
            key: const Key('conversation-project-model'),
            textAlign: inline ? TextAlign.end : TextAlign.start,
            maxLines: inline ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: context
                  .cakeColor(AppThemeKey.topbarForeground)
                  .withValues(alpha: .8),
            ),
          ),
        ),
        Text(
          runtime.source == 'console' && runtime.connected
              ? runtime.canPrompt
                    ? context.tr('Console connectée')
                    : context.tr('Connexion au contrôle de la console…')
              : runtime.connected
              ? context.tr('Connecté au bridge')
              : canResume
              ? context.tr('Archivée')
              : context.tr('Bridge hors ligne'),
          maxLines: inline ? 1 : 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            color: Color.lerp(
              context.cakeColor(
                runtime.connected || canResume
                    ? AppThemeKey.brandAccent
                    : AppThemeKey.error,
              ),
              context.cakeColor(AppThemeKey.topbarForeground),
              .55,
            ),
          ),
        ),
      ],
    );
    if (!inline) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [title, details],
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
        final available = constraints.maxWidth / scale;
        return Row(
          children: [
            Expanded(child: title),
            SizedBox(width: compact ? 10 : 20),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth * (compact ? .47 : .42),
              ),
              child: details,
            ),
            if (weeklyLimit case final limit?
                when available >= 400 &&
                    limit.resetsAt.isAfter(DateTime.now())) ...[
              SizedBox(width: compact ? 10 : 18),
              _WeeklyGauge(limit, weeklyReserve),
            ],
          ],
        );
      },
    );
  }
}

class _WeeklyGauge extends StatelessWidget {
  const _WeeklyGauge(this.limit, this.reserve);
  final int reserve;
  final WeeklyLimit limit;

  @override
  Widget build(BuildContext context) {
    final remaining = limit.remainingPercent;
    final fraction = remaining / 100;
    final percent = NumberFormat.percentPattern(context.bridgeLanguage)
        .format(fraction);
    final foreground = context.cakeColor(AppThemeKey.topbarForeground);
    final accent = context.cakeColor(switch (remaining) {
      _ when remaining <= reserve => AppThemeKey.error,
      <= 5 => AppThemeKey.error,
      <= 20 => AppThemeKey.warning,
      _ => AppThemeKey.success,
    });
    final color = Color.lerp(accent, foreground, .26)!;
    final l10n = MaterialLocalizations.of(context);
    final reset = limit.resetsAt.toLocal();
    final date = l10n.formatShortDate(reset);
    final clock = l10n.formatTimeOfDay(
      TimeOfDay.fromDateTime(reset),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final reserveHint = reserve == 0
        ? ''
        : '\n${context.tr("Réserve hebdomadaire")} · ${NumberFormat.percentPattern(context.bridgeLanguage).format(reserve / 100)}';
    return Tooltip(
      key: const Key('weekly-limit-gauge'),
      message:
          "${context.tr('Quota hebdomadaire restant')} · $percent\n"
          "${context.tr('Réinitialisation')} · $date · $clock$reserveHint",
      triggerMode: TooltipTriggerMode.tap,
      preferBelow: true,
      child: ExcludeSemantics(
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 28,
                child: CircularProgressIndicator(
                  value: fraction,
                  strokeWidth: 3.5,
                  strokeAlign: CircularProgressIndicator.strokeAlignInside,
                  strokeCap: StrokeCap.round,
                  backgroundColor: remaining == 0
                      ? color.withValues(alpha: .50)
                      : foreground.withValues(alpha: .2),
                  color: color,
                ),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr('Quota'),
                    style: TextStyle(
                      color: foreground.withValues(alpha: .82),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    percent,
                    style: TextStyle(
                      color: foreground,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ProjectPage extends StatefulWidget {
  const ProjectPage({
    super.key,
    required this.controller,
    required this.projectId,
    this.initialApprovalId,
    this.embedded = false,
    this.active = true,
    this.activationVersion = 0,
    this.onBack,
    this.onClosed,
    this.onArchiveSendChanged,
    this.imagePicker = const PromptImagePicker(),
    this.clipboard = const PromptClipboard(),
  });

  final BridgeController controller;
  final String projectId;
  final String? initialApprovalId;
  final bool embedded;
  final bool active;
  final int activationVersion;
  final VoidCallback? onBack;
  final VoidCallback? onClosed;
  final ValueChanged<bool>? onArchiveSendChanged;
  final PromptImagePicker imagePicker;
  final PromptClipboard clipboard;

  @override
  State<ProjectPage> createState() => ProjectPageState();
}

class ProjectPageState extends State<ProjectPage> {
  final prompt = TextEditingController();
  final _timeline = GlobalKey<_ConversationTimelineState>();
  final _earlier = <BridgeEvent>[];
  String? _cursor = '';
  bool _loadingEarlier = false;

  Future<void> _loadEarlier() async {
    if (_loadingEarlier || _cursor == null) return;
    setState(() => _loadingEarlier = true);
    try {
      // The newest page often overlaps the resume summary. Skip an entire
      // duplicate page so the first click actually brings back older turns.
      for (var i = 0; i < 3 && _cursor != null; i++) {
        final page = await widget.controller.earlierTurns(
          widget.projectId,
          _cursor!,
        );
        if (!mounted) return;
        final runtime = widget.controller.runtime(widget.projectId);
        if (runtime == null) return;
        final known = {
          for (final e in [..._earlier, ...runtime.events])
            (e.turnId, e.itemId, e.method),
        };
        final additions = page.events
            .where(
              (e) => e.replayed && known.add((e.turnId, e.itemId, e.method)),
            )
            .toList();
        _cursor = page.cursor.isEmpty || page.cursor == _cursor
            ? null
            : page.cursor;
        if (additions.isNotEmpty) {
          _earlier.insertAll(0, additions);
          _timeline.currentState?.includeEarlier(buildTimeline(additions));
          break;
        }
      }
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
    } finally {
      if (mounted) setState(() => _loadingEarlier = false);
    }
  }

  final _composerFocus = FocusNode();
  bool sending = false;
  bool changingMode = false;
  bool pickingImage = false;
  bool planExpanded = true;
  List<PromptImage> attachedImages = [];

  @override
  void initState() {
    super.initState();
    final draft = DevRelaunch.drafts.remove(widget.projectId);
    if (draft != null) {
      prompt.text = draft.$1;
      attachedImages = draft.$2;
    }
    DevRelaunch.register(widget.projectId, () => (prompt.text, attachedImages));
    if (widget.active) {
      unawaited(widget.controller.markConversationViewed(widget.projectId));
    }
    _openInitialApproval();
  }

  @override
  void didUpdateWidget(covariant ProjectPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active &&
        (!oldWidget.active ||
            oldWidget.activationVersion != widget.activationVersion)) {
      unawaited(widget.controller.markConversationViewed(widget.projectId));
      _openInitialApproval();
    }
  }

  void _openInitialApproval() {
    if (widget.initialApprovalId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.active) return;
        final runtime = widget.controller.runtime(widget.projectId);
        if (runtime == null) return;
        for (final approval in runtime.approvals) {
          if (approval.id == widget.initialApprovalId) {
            _showApproval(approval);
            return;
          }
        }
      });
    }
  }

  @override
  void dispose() {
    DevRelaunch.unregister(widget.projectId);
    _composerFocus.dispose();
    prompt.dispose();
    super.dispose();
  }

  Future<bool> _switchMode(bool plan) async {
    if (sending || changingMode) return false;
    setState(() => changingMode = true);
    try {
      await widget.controller.setPlanMode(widget.projectId, plan);
      if (!mounted) return false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _composerFocus.requestFocus();
      });
      return true;
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
      return false;
    } finally {
      if (mounted) setState(() => changingMode = false);
    }
  }

  Future<void> _implementPlan(String id) async {
    if (sending || changingMode || pickingImage) return;
    setState(() => sending = true);
    try {
      await widget.controller.implementPlan(
        widget.projectId,
        id,
        context.tr('Implémente le plan suivant.'),
      );
      if (mounted) _timeline.currentState?._followLatest();
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> _send() async {
    var text = prompt.text.trim();
    if ((text.isEmpty && attachedImages.isEmpty) ||
        sending ||
        changingMode ||
        pickingImage) {
      return;
    }
    final runtime = widget.controller.runtime(widget.projectId);
    final slashPlan = RegExp(r'^/plan(?:\s+|$)').firstMatch(text);
    if (slashPlan != null && runtime?.supportsModes == true) {
      if (!await _switchMode(true) || !mounted) return;
      text = text.substring(slashPlan.end);
      if (text.isEmpty && attachedImages.isEmpty) {
        prompt.clear();
        return;
      }
    } else if (text.startsWith('/')) {
      if (runtime?.canOpenTerminal != true || runtime?.archived == true) {
        showBridgeError(
          context,
          context.tr(
            'Les commandes / nécessitent une conversation reliée au serveur Codex partagé.',
          ),
        );
        return;
      }
      await _openTerminal(initialCommand: text);
      return;
    }
    final fromArchive =
        widget.controller.runtime(widget.projectId)?.archived == true;
    if (fromArchive) widget.onArchiveSendChanged?.call(true);
    setState(() => sending = true);
    try {
      await widget.controller.sendPrompt(
        widget.projectId,
        text,
        images: attachedImages,
      );
      if (!mounted) return;
      prompt.clear();
      attachedImages = [];
      _timeline.currentState?._followLatest();
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
    } finally {
      if (mounted) {
        if (fromArchive) widget.onArchiveSendChanged?.call(false);
        setState(() => sending = false);
      }
    }
  }

  static const _batchLimit = 'Limite de 8 images et 8 Mo au total par message.';

  void _appendImages(List<PromptImage> images) {
    if (images.isEmpty || sending) return;
    final next = [...attachedImages, ...images];
    if (next.length > maxPromptImages ||
        next.fold<int>(0, (total, image) => total + image.bytes.length) >
            maxPromptImageBytes) {
      showBridgeError(context, _batchLimit, aboveComposer: true);
      return;
    }
    setState(() => attachedImages = next);
  }

  Future<void> _pickImage() async {
    if (sending || pickingImage) return;
    pickingImage = true;
    final projectId = widget.projectId;
    try {
      final images = await widget.imagePicker.pick();
      if (!mounted || widget.projectId != projectId) return;
      _appendImages(images);
    } on Object catch (error) {
      if (!mounted || widget.projectId != projectId) return;
      showBridgeError(
        context,
        error is PromptImageBatchTooLarge
            ? _batchLimit
            : error is PromptImageTooLarge
            ? 'Cette image dépasse 8 Mo. Choisissez une image plus légère.'
            : 'Impossible de joindre cette image. Choisissez un fichier PNG, JPEG, GIF ou WebP.',
        aboveComposer: true,
      );
    } finally {
      pickingImage = false;
    }
  }

  Future<void> _interrupt() async {
    try {
      await widget.controller.interrupt(widget.projectId);
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
    }
  }

  Future<void> _closeConversation(ProjectRuntime runtime) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('Fermer cette conversation ?')),
        content: Text(
          runtime.turnInProgress || runtime.approvals.isNotEmpty
              ? context.tr(
                  'Elle disparaîtra de la liste. Le travail en cours et les demandes ouvertes resteront disponibles sur la machine.',
                )
              : context.tr(
                  'Elle disparaîtra de la liste, mais restera disponible sur la machine.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.tr('ANNULER')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.tr('FERMER')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.controller.closeConversation(widget.projectId);
      if (mounted) {
        if (widget.onClosed != null) {
          widget.onClosed!();
        } else {
          Navigator.of(context).pop();
        }
      }
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
    }
  }

  Future<void> _renameConversation(ProjectRuntime runtime) async {
    var editedName = runtime.displayName;
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('Renommer la conversation')),
        content: TextFormField(
          initialValue: editedName,
          autofocus: true,
          maxLength: 80,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: context.tr('Nom de la conversation'),
          ),
          onChanged: (value) => editedName = value,
          onFieldSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.tr('ANNULER')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(editedName),
            child: Text(context.tr('ENREGISTRER')),
          ),
        ],
      ),
    );
    if (name == null) return;
    try {
      await widget.controller.renameConversation(widget.projectId, name);
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
    }
  }

  Future<void> _toggleFavorite(ProjectRuntime runtime) async {
    try {
      await widget.controller.setConversationFavorite(
        widget.projectId,
        !runtime.favorite,
      );
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
    }
  }

  Future<void> _archiveConversation(ProjectRuntime runtime) async {
    try {
      await toggleConversationArchive(context, widget.controller, runtime);
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
    }
  }

  Future<void> _openTerminal({String? initialCommand}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CodexTerminalPage(
          controller: widget.controller,
          projectId: widget.projectId,
          initialCommand: initialCommand,
          onInitialCommandSent: () {
            if (mounted) prompt.clear();
          },
        ),
      ),
    );
    if (mounted) await widget.controller.refresh(widget.projectId);
  }

  Future<void> handleConversationAction(
    ConversationAction action,
    ProjectRuntime runtime,
  ) => switch (action) {
    ConversationAction.interrupt => _interrupt(),
    ConversationAction.refresh => widget.controller.refresh(widget.projectId),
    ConversationAction.rename => _renameConversation(runtime),
    ConversationAction.favorite => _toggleFavorite(runtime),
    ConversationAction.archive => _archiveConversation(runtime),
    ConversationAction.terminal => _openTerminal(),
    ConversationAction.close => _closeConversation(runtime),
  };

  Future<void> _showApproval(Approval approval) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ApprovalPanel(
        approval: approval,
        controller: widget.controller,
        projectId: widget.projectId,
        onResolve: ({decision, answers, permissions, scope = 'turn'}) =>
            widget.controller.resolveApproval(
              widget.projectId,
              approval,
              decision: decision,
              answers: answers,
              permissions: permissions,
              scope: scope,
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _buildPane);

  Widget _buildPane(
    BuildContext context,
    BoxConstraints pane,
  ) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final runtime = widget.controller.runtime(widget.projectId);
      if (runtime == null) {
        return Scaffold(
          body: Center(child: Text(context.tr('Conversation indisponible'))),
        );
      }
      final canResume =
          runtime.canResumeOnSend &&
          widget.controller.connectionOnline(runtime.connectionId);
      final entries = buildTimeline(
        _earlier.isEmpty ? runtime.events : [..._earlier, ...runtime.events],
      );
      final earlier =
          runtime.connected && runtime.source == 'console' && _cursor != null
          ? Center(
              child: TextButton.icon(
                onPressed: _loadingEarlier ? null : _loadEarlier,
                icon: _loadingEarlier
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.history),
                label: Text(context.tr('Afficher les messages précédents')),
              ),
            )
          : null;
      final plan = latestConversationPlan(runtime.events);
      final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
      final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
      final inline = pane.maxWidth >= 600 * scale;
      return Scaffold(
        appBar: widget.embedded
            ? null
            : AppBar(
                leading: widget.onBack == null
                    ? null
                    : BackButton(onPressed: widget.onBack),
                toolbarHeight: (inline ? 60.0 : 88.0) * scale,
                title: ConversationHeading(
                  runtime: runtime,
                  canResume: canResume,
                  inline: inline,
                ),
                actions: [
                  ConversationActionsMenu(
                    runtime: runtime,
                    onSelected: (action) =>
                        handleConversationAction(action, runtime),
                  ),
                  const SizedBox(width: 6),
                ],
              ),
        body: Column(
          children: [
            if (runtime.archived)
              MaterialBanner(
                content: Text(
                  context.tr(
                    'L’envoi d’un message désarchivera cette conversation.',
                  ),
                ),
                leading: const Icon(Icons.archive_outlined),
                actions: [
                  TextButton(
                    onPressed: () => _archiveConversation(runtime),
                    child: Text(context.tr('Désarchiver')),
                  ),
                ],
              ),
            if (runtime.error != null)
              MaterialBanner(
                content: Text(context.tr(runtime.error!)),
                leading: const Icon(Icons.cloud_off_outlined),
                actions: [
                  TextButton(
                    onPressed: () =>
                        widget.controller.refresh(widget.projectId),
                    child: Text(context.tr('RÉESSAYER')),
                  ),
                ],
              ),
            if (!runtime.archived &&
                runtime.approvals.isNotEmpty &&
                !keyboardVisible)
              SizedBox(
                height: 98,
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                  scrollDirection: Axis.horizontal,
                  itemCount: runtime.approvals.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, index) {
                    final approval = runtime.approvals[index];
                    return ApprovalNotice(
                      approval: approval,
                      onTap: () => _showApproval(approval),
                    );
                  },
                ),
              ),
            Expanded(
              child: entries.isEmpty && earlier == null
                  ? const EmptyTimeline()
                  : _ConversationTimeline(
                      key: _timeline,
                      earlier: earlier,
                      entries: entries,
                      actionablePlan:
                          runtime.canChangeMode && !sending && !changingMode
                          ? runtime.planId
                          : '',
                      onRefine: () => _switchMode(true),
                      onImplement: _implementPlan,
                      readImage: (reference) => widget.controller
                          .readViewedImage(widget.projectId, reference),
                      readFile: (itemId, path) => widget.controller
                          .readChangedFile(widget.projectId, itemId, path),
                    ),
            ),
            if (plan != null && !(keyboardVisible && attachedImages.isNotEmpty))
              ConversationPlanPanel(
                plan: plan,
                expanded: planExpanded && !keyboardVisible,
                compact: keyboardVisible,
                onToggle: () => setState(() => planExpanded = !planExpanded),
              ),
            if (runtime.connected && runtime.turnInProgress)
              ConversationActivity(
                compact: keyboardVisible,
                runtime: runtime,
                onInterrupt: runtime.canInterrupt && !runtime.archived
                    ? _interrupt
                    : null,
              ),
            PromptComposer(
              controller: prompt,
              focusNode: _composerFocus,
              planning: runtime.supportsModes ? runtime.planning : null,
              onSwitchMode: runtime.canChangeMode && !sending && !changingMode
                  ? () => _switchMode(!runtime.planning)
                  : null,
              clipboard: widget.clipboard,
              sending: sending || changingMode,
              enabled: (runtime.connected && runtime.canPrompt) || canResume,
              disabledHint: runtime.source == 'console'
                  ? context.tr('Contrôle de la console indisponible')
                  : context.tr('Bridge hors ligne'),
              turnInProgress: runtime.turnInProgress,
              images: attachedImages,
              keyboardVisible: keyboardVisible,
              onPickImage: _pickImage,
              onPasteImage: (image) => _appendImages([image]),
              onRemoveImage: (index) =>
                  setState(() => attachedImages.removeAt(index)),
              onSend: _send,
              onTerminal:
                  runtime.canOpenTerminal &&
                      !runtime.archived &&
                      widget.embedded
                  ? () => _openTerminal()
                  : null,
            ),
          ],
        ),
      );
    },
  );
}

class ApprovalNotice extends StatelessWidget {
  const ApprovalNotice({
    super.key,
    required this.approval,
    required this.onTap,
  });

  final Approval approval;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 292,
    child: Card(
      color: context.cakeColor(AppThemeKey.tableSelectedBackground),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Icon(
                Icons.shield_outlined,
                color: context.cakeColor(AppThemeKey.warning),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr('Codex attend votre réponse'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      approvalSummary(context, approval),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ConversationTimeline extends StatefulWidget {
  const _ConversationTimeline({
    super.key,
    this.earlier,
    required this.entries,
    required this.actionablePlan,
    required this.onRefine,
    required this.onImplement,
    required this.readFile,
    required this.readImage,
  });

  final Widget? earlier;
  final List<TimelineEntry> entries;
  final String actionablePlan;
  final VoidCallback onRefine;
  final ValueChanged<String> onImplement;
  final Future<String> Function(String, String) readFile;
  final Future<Uint8List> Function(String) readImage;

  @override
  State<_ConversationTimeline> createState() => _ConversationTimelineState();
}

class _ConversationTimelineState extends State<_ConversationTimeline> {
  final _scroll = ScrollController(keepScrollOffset: false);
  // A reversed list measures offsets from the newest message. Hold the
  // rendered entries while reading, including the text of streaming items.
  // The controller continues receiving live updates in the background.
  List<TimelineEntry>? _reading;

  final _expandedRuns = <String>{};

  // Keep the latest command visible. A burst of shell calls should not
  // displace the preceding reply by an entire screen.
  List<Widget> _rows(BuildContext context, List<TimelineEntry> entries) {
    final rows = <Widget>[];
    for (var i = 0; i < entries.length;) {
      final first = entries[i];
      var end = i;
      if (first.kind == 'command_execution') {
        while (end + 1 < entries.length &&
            entries[end + 1].kind == 'command_execution') {
          end++;
        }
      }
      final count = end - i;
      Widget? toggle;
      if (count >= 3) {
        final id = first.itemId.isEmpty
            ? first.at.toIso8601String()
            : first.itemId;
        final expanded = _expandedRuns.contains(id);
        final failed = entries.getRange(i, end).where(_commandFailed).length;
        final failures = failed == 0
            ? ''
            : ' · ${context.counted(failed == 1 ? '{n} échec' : '{n} échecs', failed)}';
        toggle = Semantics(
          expanded: expanded,
          child: TextButton.icon(
            key: ValueKey('command-history-$id'),
            style: TextButton.styleFrom(
              foregroundColor: failed > 0
                  ? Theme.of(context).colorScheme.error
                  : null,
              alignment: Alignment.centerLeft,
              minimumSize: const Size(44, 44),
            ),
            icon: Icon(
              expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
            ),
            label: Text(
              context.counted('{n} commandes précédentes', count) + failures,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onPressed: () => setState(() {
              if (expanded) {
                _expandedRuns.remove(id);
              } else {
                _expandedRuns.add(id);
              }
            }),
          ),
        );
        if (!expanded) i = end;
      }
      for (; i <= end; i++) {
        if (i == end && toggle != null) rows.add(toggle);
        final entry = entries[i];
        final canReview =
            entry.kind == 'plan' &&
            entry.itemId.isNotEmpty &&
            entry.itemId == widget.actionablePlan;
        rows.add(
          TimelineCard(
            entry: entry,
            onRefine: canReview ? widget.onRefine : null,
            onImplement: canReview
                ? () => widget.onImplement(entry.itemId)
                : null,
            latest:
                i == entries.length - 1 &&
                widget.entries.isNotEmpty &&
                widget.entries.last.kind == entry.kind &&
                (entry.itemId.isEmpty
                    ? entry.at == widget.entries.last.at
                    : entry.itemId == widget.entries.last.itemId),
            readFile: (path) => widget.readFile(entry.itemId, path),
            readImage: widget.readImage,
          ),
        );
      }
    }
    return rows;
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_trackReading);
  }

  void includeEarlier(List<TimelineEntry> additions) {
    if (_reading != null) {
      setState(() => _reading = [...additions, ..._reading!]);
    }
  }

  void _trackReading() {
    final away = _scroll.offset > _scroll.position.minScrollExtent + 1;
    if (away == (_reading != null)) return;
    setState(() => _reading = away ? widget.entries : null);
  }

  void _followLatest() {
    if (_reading == null || !_scroll.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(0);
    } else {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows(context, _reading ?? widget.entries);
    final gutter = MediaQuery.sizeOf(context).width < 600 ? 8.0 : 16.0;
    if (widget.earlier != null) rows.insert(0, widget.earlier!);
    return Stack(
      fit: StackFit.expand,
      children: [
        SelectionArea(
          child: ListView.separated(
            key: const Key('conversation-timeline'),
            controller: _scroll,
            reverse: true,
            padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 16),
            itemCount: rows.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) => rows[rows.length - 1 - index],
          ),
        ),
        if (_reading != null)
          Positioned(
            bottom: 12,
            right: 24,
            child: Material(
              shape: const CircleBorder(),
              elevation: 3,
              child: IconButton.filled(
                key: const Key('follow-latest'),
                tooltip: context.tr(
                  'Revenir au dernier message et reprendre le suivi',
                ),
                onPressed: _followLatest,
                style: IconButton.styleFrom(minimumSize: const Size.square(44)),
                icon: const Icon(Icons.arrow_downward_rounded),
              ),
            ),
          ),
      ],
    );
  }
}

class EmptyTimeline extends StatelessWidget {
  const EmptyTimeline({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CakeIconTitle(
            icon: Icons.forum_outlined,
            iconColor: context.cakeColor(AppThemeKey.textSecondary),
            iconSize: 24,
            title: context.tr('Le flux Codex apparaîtra ici en direct.'),
            style: TextStyle(
              color: context.cakeColor(AppThemeKey.textSecondary),
            ),
          ),
        ],
      ),
    ),
  );
}

Color _planColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xffcebcff)
    : const Color(0xff6241a4);

class _ModeButton extends StatelessWidget {
  const _ModeButton({required this.planning, required this.onPressed});
  final bool planning;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final color = planning
        ? _planColor(context)
        : context.cakeColor(AppThemeKey.brandAccent);
    final label = context.tr(planning ? 'Plan' : 'Exécution');
    final tooltip = context.tr(
      planning ? 'Passer en mode Exécution' : 'Passer en mode Plan',
    );
    final wide = MediaQuery.sizeOf(context).width >= 740;
    return Semantics(
      toggled: planning,
      child: Tooltip(
        message: onPressed == null ? label : tooltip,
        child: TextButton(
          key: const Key('composer-mode'),
          onPressed: onPressed,
          style: TextButton.styleFrom(
            foregroundColor: color,
            disabledForegroundColor: color,
            backgroundColor: color.withValues(alpha: .11),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            padding: EdgeInsets.symmetric(horizontal: wide ? 12 : 8),
            minimumSize: const Size(44, 44),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                planning ? Icons.fact_check_outlined : Icons.bolt_rounded,
                size: 20,
                semanticLabel: wide ? null : label,
              ),
              if (wide) ...[const SizedBox(width: 6), Text(label)],
            ],
          ),
        ),
      ),
    );
  }
}

class PromptComposer extends StatelessWidget {
  const PromptComposer({
    super.key,
    required this.controller,
    required this.sending,
    required this.enabled,
    this.disabledHint = 'Bridge hors ligne',
    required this.turnInProgress,
    required this.images,
    this.keyboardVisible = false,
    required this.onPickImage,
    required this.onRemoveImage,
    required this.onSend,
    this.onTerminal,
    this.focusNode,
    this.planning,
    this.onSwitchMode,
    this.onPasteImage,
    this.clipboard = const PromptClipboard(),
  });

  final TextEditingController controller;
  final bool sending;
  final bool enabled;
  final String disabledHint;
  final bool turnInProgress;
  final List<PromptImage> images;
  final bool keyboardVisible;
  final VoidCallback onPickImage;
  final ValueChanged<int> onRemoveImage;
  final VoidCallback onSend;
  final VoidCallback? onTerminal;
  final FocusNode? focusNode;
  final bool? planning;
  final VoidCallback? onSwitchMode;
  final ValueChanged<PromptImage>? onPasteImage;
  final PromptClipboard clipboard;

  Widget _attachment(BuildContext context, int index) {
    final image = images[index];
    final size = keyboardVisible ? 36.0 : 52.0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: image.name,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.memory(
              image.bytes,
              width: size,
              height: size,
              cacheWidth: 180,
              fit: BoxFit.cover,
              semanticLabel: image.name,
              errorBuilder: (_, _, _) => SizedBox.square(
                dimension: size,
                child: const Icon(Icons.broken_image_outlined),
              ),
            ),
          ),
        ),
        if (images.length == 1) ...[
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              image.name,
              maxLines: keyboardVisible ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
        IconButton(
          tooltip: context.tr('Retirer l’image'),
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          onPressed: sending ? null : () => onRemoveImage(index),
          icon: const Icon(Icons.close_rounded),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final stacked = planning != null && MediaQuery.sizeOf(context).width < 600;
    final actions = [
      if (planning != null)
        _ModeButton(planning: planning!, onPressed: onSwitchMode),
      IconButton(
        tooltip: context.tr('Joindre une image'),
        onPressed: enabled && !sending ? onPickImage : null,
        icon: const Icon(Icons.attach_file_rounded),
      ),
    ];
    return SafeArea(
      top: false,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: stacked
              ? 4
              : keyboardVisible
              ? 6
              : 10,
        ),
        decoration: BoxDecoration(
          color: context.cakeColor(AppThemeKey.cardBackground),
          boxShadow: turnInProgress
              ? null
              : const [
                  BoxShadow(
                    color: Color(0x14000000),
                    blurRadius: 16,
                    offset: Offset(0, -4),
                  ),
                ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (images.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(bottom: keyboardVisible ? 4 : 8),
                child: images.length == 1
                    ? _attachment(context, 0)
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (var i = 0; i < images.length; i++)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: Material(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(12),
                                  child: _attachment(context, i),
                                ),
                              ),
                          ],
                        ),
                      ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (stacked) ...[
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final action in actions)
                        SizedBox.square(dimension: 44, child: action),
                    ],
                  ),
                  const SizedBox(width: 8),
                ] else
                  ...actions,
                Expanded(
                  child: PromptInput(
                    focusNode: focusNode,
                    onSend: onSend,
                    onPasteImage: onPasteImage,
                    clipboard: clipboard,
                    controller: controller,
                    enabled: enabled && !sending,
                    minLines: 1,
                    maxLines: keyboardVisible ? 3 : 5,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      hintMaxLines: stacked ? 2 : null,
                      hintText: enabled
                          ? turnInProgress
                                ? context.tr('Ajouter une instruction…')
                                : planning == true
                                ? context.tr('Décrire le plan à préparer…')
                                : context.tr('Donner une tâche à Codex…')
                          : disabledHint,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (onTerminal != null) ...[
                  IconButton(
                    key: const Key('composer-terminal'),
                    tooltip: context.tr('Commandes / · Terminal Codex'),
                    onPressed: onTerminal,
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(48),
                      foregroundColor: context.cakeColor(
                        AppThemeKey.brandAccent,
                      ),
                      backgroundColor: context.cakeColor(
                        AppThemeKey.tableSelectedBackground,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.terminal_rounded),
                  ),
                  const SizedBox(width: 8),
                ],
                IconButton.filled(
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    disabledBackgroundColor: sending
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                  tooltip: turnInProgress
                      ? context.tr('Guider Codex')
                      : context.tr('Envoyer'),
                  onPressed: enabled && !sending ? onSend : null,
                  icon: sending
                      ? SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Theme.of(context).colorScheme.onPrimary,
                          ),
                        )
                      : const Icon(Icons.arrow_upward_rounded, size: 26),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class TimelineEntry {
  TimelineEntry({
    required this.kind,
    required this.text,
    required this.at,
    required this.method,
    required this.title,
    this.itemId = '',
    this.detail = '',
    this.metadata = '',
    this.fileChanges = const [],
    this.fileChangesApplied = false,
    this.thumbnails = const [],
    this.imageRef = '',
  });

  final String kind;
  String text;
  final DateTime at;
  final String method;
  String title;
  final String itemId;
  String detail;
  String metadata;
  List<ApprovalFileChange> fileChanges;
  bool fileChangesApplied;
  List<String> thumbnails;
  String imageRef;
}

enum ConversationPlanStepStatus { pending, inProgress, completed }

class ConversationPlanStep {
  const ConversationPlanStep({required this.step, required this.status});

  final String step;
  final ConversationPlanStepStatus status;
}

class ConversationPlan {
  const ConversationPlan({
    required this.steps,
    required this.sequence,
    this.explanation = '',
  });

  final List<ConversationPlanStep> steps;
  final int sequence;
  final String explanation;

  int get completedCount => steps
      .where((step) => step.status == ConversationPlanStepStatus.completed)
      .length;

  bool get completed => steps.isNotEmpty && completedCount == steps.length;

  ConversationPlanStep? get currentStep {
    for (final step in steps) {
      if (step.status == ConversationPlanStepStatus.inProgress) return step;
    }
    for (final step in steps) {
      if (step.status == ConversationPlanStepStatus.pending) return step;
    }
    return null;
  }
}

ConversationPlan? latestConversationPlan(
  List<BridgeEvent> events, {
  String? turnId,
}) {
  for (final event in events.reversed) {
    if (turnId != null &&
        turnId.isNotEmpty &&
        event.turnId.isNotEmpty &&
        event.turnId != turnId) {
      continue;
    }
    if (event.method == 'turn/plan/updated') {
      final data = event.data;
      if (data is! Map<Object?, Object?>) continue;
      final rawPlan = data['plan'];
      if (rawPlan is! List<Object?>) continue;
      final steps = <ConversationPlanStep>[];
      for (final rawStep in rawPlan) {
        if (rawStep is! Map<Object?, Object?>) continue;
        final label = rawStep['step']?.toString().trim() ?? '';
        if (label.isEmpty) continue;
        steps.add(
          ConversationPlanStep(
            step: label,
            status: _planStepStatus(rawStep['status']?.toString() ?? ''),
          ),
        );
      }
      if (steps.isEmpty) return null;
      return ConversationPlan(
        steps: List.unmodifiable(steps),
        sequence: event.sequence,
        explanation: data['explanation']?.toString().trim() ?? '',
      );
    }

    // A new turn starts with no plan. Do not keep showing the plan from the
    // preceding turn while Codex is preparing a new one.
    if (event.kind == 'turn_started' || event.method == 'turn/started') {
      return null;
    }
  }
  return null;
}

ConversationPlanStepStatus _planStepStatus(String value) => switch (value) {
  'completed' => ConversationPlanStepStatus.completed,
  'inProgress' || 'in_progress' => ConversationPlanStepStatus.inProgress,
  _ => ConversationPlanStepStatus.pending,
};

class ConversationPlanPanel extends StatelessWidget {
  const ConversationPlanPanel({
    super.key,
    required this.plan,
    required this.expanded,
    required this.onToggle,
    this.compact = false,
  });

  final ConversationPlan plan;
  final bool expanded;
  final VoidCallback onToggle;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final current = plan.currentStep;
    final progress = plan.steps.isEmpty
        ? 0.0
        : plan.completedCount / plan.steps.length;
    final title = plan.completed
        ? context.tr('Plan terminé')
        : context.tr('Plan en cours');
    return Padding(
      key: const Key('conversation-plan-panel'),
      padding: EdgeInsets.fromLTRB(12, compact ? 2 : 4, 12, compact ? 2 : 8),
      child: Material(
        color: context.cakeColor(AppThemeKey.tableSelectedBackground),
        elevation: 2,
        shadowColor: const Color(0x26000000),
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              key: const Key('conversation-plan-toggle'),
              onTap: onToggle,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  14,
                  compact ? 11 : 12,
                  10,
                  compact ? 11 : 10,
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Icon(
                          plan.completed
                              ? Icons.task_alt_rounded
                              : Icons.format_list_bulleted_rounded,
                          color: context.cakeColor(AppThemeKey.brandAccent),
                          size: 22,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$title · ${plan.completedCount}/${plan.steps.length}',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              if (!compact && !expanded && current != null)
                                Text(
                                  current.step,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: context.cakeColor(
                                      AppThemeKey.textSecondary,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        AnimatedRotation(
                          turns: expanded ? 0.5 : 0,
                          duration: const Duration(milliseconds: 180),
                          child: const Icon(Icons.expand_more_rounded),
                        ),
                      ],
                    ),
                    if (!compact) ...[
                      const SizedBox(height: 9),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 4,
                          backgroundColor: context.cakeColor(
                            AppThemeKey.tableSelectedBackground,
                          ),
                          color: context.cakeColor(AppThemeKey.brandAccent),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              child: expanded
                  ? Container(
                      key: const Key('conversation-plan-steps'),
                      constraints: BoxConstraints(
                        maxHeight: (MediaQuery.sizeOf(context).height * 0.34)
                            .clamp(180.0, 320.0)
                            .toDouble(),
                      ),
                      decoration: BoxDecoration(
                        color: context.cakeColor(AppThemeKey.cardBackground),
                        border: Border(
                          top: BorderSide(
                            color: context.cakeColor(AppThemeKey.borderDivider),
                          ),
                        ),
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (plan.explanation.isNotEmpty) ...[
                              Text(
                                plan.explanation,
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.35,
                                  color: context.cakeColor(
                                    AppThemeKey.textSecondary,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                            ],
                            for (
                              var index = 0;
                              index < plan.steps.length;
                              index++
                            )
                              _PlanStepRow(
                                step: plan.steps[index],
                                isLast: index == plan.steps.length - 1,
                              ),
                          ],
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlanStepRow extends StatelessWidget {
  const _PlanStepRow({required this.step, required this.isLast});

  final ConversationPlanStep step;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final (icon, color, status) = switch (step.status) {
      ConversationPlanStepStatus.completed => (
        Icons.check_circle_rounded,
        context.cakeColor(AppThemeKey.brandAccent),
        context.tr('Terminée'),
      ),
      ConversationPlanStepStatus.inProgress => (
        Icons.adjust_rounded,
        context.cakeColor(AppThemeKey.brandAccent),
        context.tr('En cours'),
      ),
      ConversationPlanStepStatus.pending => (
        Icons.radio_button_unchecked_rounded,
        context.cakeColor(AppThemeKey.textSecondary),
        context.tr('À faire'),
      ),
    };
    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              step.step,
              style: TextStyle(
                fontSize: 13,
                height: 1.3,
                color: step.status == ConversationPlanStepStatus.completed
                    ? context.cakeColor(AppThemeKey.textSecondary)
                    : context.cakeColor(AppThemeKey.textPrimary),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            status,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

List<TimelineEntry> buildTimeline(List<BridgeEvent> events) {
  final result = <TimelineEntry>[];
  final entriesByItemId = <String, TimelineEntry>{};
  for (final event in events) {
    if (event.kind == 'session_metadata' ||
        event.kind == 'collaboration' ||
        (event.kind == 'turn_completed' && event.planId.isNotEmpty) ||
        event.method == 'thread/status/changed' ||
        event.method.startsWith('item/autoApprovalReview/') ||
        event.kind == 'connection' ||
        event.kind == 'approval' ||
        event.kind == 'approval_resolved') {
      continue;
    }

    final item = _eventItem(event);
    final itemType = item?['type'] as String? ?? '';
    if (event.method == 'turn/plan/updated') continue;
    if ((event.method == 'item/started' || event.method == 'item/completed') &&
        item != null) {
      final itemId = item['id'] as String? ?? event.itemId;
      final existing = entriesByItemId[itemId];
      if (existing == null) {
        final entry = _entryFromItem(event, item, itemId);
        result.add(entry);
        if (itemId.isNotEmpty) entriesByItemId[itemId] = entry;
      } else {
        _updateEntryFromItem(existing, event, item);
      }
      continue;
    }

    if (_isDetailedDelta(event)) {
      final itemId = event.itemId;
      final existing = entriesByItemId[itemId];
      if (existing != null) {
        if (event.method == 'item/commandExecution/outputDelta') {
          existing.detail += event.text;
        } else {
          existing.text += event.text;
        }
        continue;
      }

      final entry = TimelineEntry(
        kind: event.method == 'item/commandExecution/outputDelta'
            ? 'command_execution'
            : itemType.isEmpty
            ? _deltaKind(event.method)
            : itemType,
        text: event.method == 'item/commandExecution/outputDelta'
            ? ''
            : event.text,
        detail: event.method == 'item/commandExecution/outputDelta'
            ? event.text
            : '',
        at: event.at,
        method: event.method,
        title: event.method == 'item/commandExecution/outputDelta'
            ? 'Sortie de commande'
            : _deltaTitle(event.method),
        itemId: itemId,
      );
      result.add(entry);
      if (itemId.isNotEmpty) entriesByItemId[itemId] = entry;
      continue;
    }

    if (event.text.isEmpty && event.kind == 'event') continue;
    final canMerge =
        result.isNotEmpty &&
        (event.kind == 'message_delta' || event.kind == 'activity') &&
        result.last.kind == event.kind &&
        result.last.method == event.method;
    if (canMerge) {
      result.last.text += event.text;
    } else {
      result.add(
        TimelineEntry(
          kind: event.kind,
          text: event.text.isEmpty ? event.method : event.text,
          at: event.at,
          method: event.method,
          title: _eventTitle(event),
          itemId: event.itemId,
        ),
      );
    }
  }
  // A completion can be empty even after useful streamed summary deltas.
  result.removeWhere(
    (entry) =>
        (entry.kind == 'reasoning' || entry.kind == 'plan') &&
        entry.text.trim().isEmpty,
  );
  return result;
}

Map<String, Object?>? _eventItem(BridgeEvent event) {
  final data = event.data;
  if (data is! Map<Object?, Object?>) return null;
  final rawItem = data['item'];
  if (rawItem is! Map<Object?, Object?>) return null;
  return rawItem.map((key, value) => MapEntry(key.toString(), value));
}

bool _isDetailedDelta(BridgeEvent event) =>
    event.method == 'item/agentMessage/delta' ||
    event.method == 'item/plan/delta' ||
    event.method == 'item/reasoning/summaryTextDelta' ||
    event.method == 'item/reasoning/textDelta' ||
    event.method == 'item/commandExecution/outputDelta';

String _deltaKind(String method) {
  if (method == 'item/agentMessage/delta') return 'message_delta';
  if (method == 'item/plan/delta') return 'plan';
  return 'reasoning';
}

String _deltaTitle(String method) => switch (method) {
  'item/agentMessage/delta' => 'Codex',
  'item/plan/delta' => 'Planification en cours',
  _ => 'Raisonnement',
};

bool _fileChangesApplied(Map<String, Object?> item, bool completed) =>
    completed &&
    item['type'] == 'fileChange' &&
    const {null, '', 'completed'}.contains(item['status']);

TimelineEntry _entryFromItem(
  BridgeEvent event,
  Map<String, Object?> item,
  String itemId,
) {
  final type = item['type'] as String? ?? '';
  final completed = event.method == 'item/completed';
  if (type == 'commandExecution') {
    return TimelineEntry(
      kind: 'command_execution',
      text: item['command'] as String? ?? '',
      detail: item['aggregatedOutput'] as String? ?? '',
      metadata: _commandMetadata(item, completed: completed),
      at: event.at,
      method: event.method,
      title: completed ? _completedCommandTitle(item) : 'Commande en cours',
      itemId: itemId,
    );
  }

  final details = _itemPresentation(item, completed: completed);
  return TimelineEntry(
    kind: details.kind,
    thumbnails: _messageThumbnails(item),
    imageRef: _stringValue(item['imageRef']),
    fileChangesApplied: _fileChangesApplied(item, completed),
    fileChanges: item['type'] == 'fileChange'
        ? _maps(item['changes'])
              .map(ApprovalFileChange.fromJson)
              .toList(growable: false)
        : const [],
    text: details.text,
    detail: details.detail,
    metadata: details.metadata,
    at: event.at,
    method: event.method,
    title: details.title,
    itemId: itemId,
  );
}

void _updateEntryFromItem(
  TimelineEntry entry,
  BridgeEvent event,
  Map<String, Object?> item,
) {
  final completed = event.method == 'item/completed';
  if (item['type'] == 'commandExecution') {
    final command = item['command'] as String? ?? '';
    final output = item['aggregatedOutput'] as String? ?? '';
    if (command.isNotEmpty) entry.text = command;
    if (output.isNotEmpty) entry.detail = output;
    entry.title = completed
        ? _completedCommandTitle(item)
        : 'Commande en cours';
    entry.metadata = _commandMetadata(item, completed: completed);
    return;
  }

  final details = _itemPresentation(item, completed: completed);
  if (item['type'] == 'fileChange') {
    entry.fileChangesApplied = _fileChangesApplied(item, completed);
    final changes = _maps(item['changes'])
        .map(ApprovalFileChange.fromJson)
        .toList(growable: false);
    if (changes.isNotEmpty) entry.fileChanges = changes;
  }
  final thumbnails = _messageThumbnails(item);
  if (thumbnails.isNotEmpty) {
    entry.thumbnails = thumbnails;
    entry.imageRef = _stringValue(item['imageRef']);
  }
  if (details.text.isNotEmpty) entry.text = details.text;
  if (details.detail.isNotEmpty) entry.detail = details.detail;
  entry.title = details.title;
  entry.metadata = details.metadata;
}

typedef _ItemPresentation = ({
  String kind,
  String title,
  String text,
  String detail,
  String metadata,
});

_ItemPresentation _itemPresentation(
  Map<String, Object?> item, {
  required bool completed,
}) {
  final type = item['type'] as String? ?? '';
  final status = item['status'] as String? ?? '';
  final metadata = _itemMetadata(item, completed: completed);
  switch (type) {
    case 'reasoning':
      return (
        kind: 'reasoning',
        title: completed ? 'Raisonnement terminé' : 'Raisonnement',
        text: _reasoningText(item),
        detail: '',
        metadata: metadata,
      );
    case 'agentMessage':
      return (
        kind: 'message_delta',
        title: 'Codex',
        text: _stringValue(item['text']),
        detail: '',
        metadata: metadata,
      );
    case 'userMessage':
      return (
        kind: 'user_message',
        title: 'Vous',
        text: _messageContent(item['content']).trimRight(),
        detail: '',
        metadata: metadata,
      );
    case 'plan':
      return (
        kind: 'plan',
        title: completed ? 'Plan proposé' : 'Planification en cours',
        text: _stringValue(item['text']),
        detail: '',
        metadata: '',
      );
    case 'fileChange':
      final changes = _maps(item['changes']);
      return (
        kind: 'file_change',
        title: completed ? 'Fichiers modifiés' : 'Modification de fichiers',
        text: changes.isEmpty
            ? 'Détails des fichiers en attente'
            : '${changes.length} fichier${changes.length > 1 ? 's' : ''} concerné${changes.length > 1 ? 's' : ''}',
        detail: changes.map(_fileChangeDetail).join('\n\n'),
        metadata: metadata,
      );
    case 'mcpToolCall':
      final server = _stringValue(item['server']);
      final tool = _stringValue(item['tool']);
      return (
        kind: 'tool_call',
        title: _stringValue(item['actionName']).isNotEmpty
            ? _stringValue(item['actionName'])
            : 'Outil externe',
        text: [server, tool].where((value) => value.isNotEmpty).join(' · '),
        detail: _sections(item, const [
          ('Arguments', 'arguments'),
          ('Résultat', 'result'),
          ('Erreur', 'error'),
        ]),
        metadata: metadata,
      );
    case 'dynamicToolCall':
      return (
        kind: 'tool_call',
        title:
            'Outil ${_stringValue(item['tool']).isEmpty ? 'dynamique' : _stringValue(item['tool'])}',
        text: _stringValue(item['tool']),
        detail: _sections(item, const [
          ('Arguments', 'arguments'),
          ('Contenu', 'contentItems'),
        ]),
        metadata: metadata,
      );
    case 'collabToolCall':
      return (
        kind: 'collaboration',
        title: 'Collaboration avec un agent',
        text: _stringValue(item['prompt']).isNotEmpty
            ? _stringValue(item['prompt'])
            : _stringValue(item['tool']),
        detail: _sections(item, const [
          ('Agent', 'agentStatus'),
          ('Thread source', 'senderThreadId'),
          ('Thread cible', 'receiverThreadId'),
          ('Nouveau thread', 'newThreadId'),
        ]),
        metadata: metadata,
      );
    case 'webSearch':
      return (
        kind: 'web_search',
        title: 'Recherche web',
        text: _stringValue(item['query']),
        detail: _sections(item, const [('Action', 'action')]),
        metadata: metadata,
      );
    case 'imageView':
      return (
        kind: 'image_view',
        title: 'Image consultée',
        text: _stringValue(item['path']),
        detail: '',
        metadata: metadata,
      );
    case 'enteredReviewMode':
      return (
        kind: 'review',
        title: 'Revue démarrée',
        text: _stringValue(item['review']),
        detail: '',
        metadata: metadata,
      );
    case 'exitedReviewMode':
      return (
        kind: 'review',
        title: 'Revue terminée',
        text: _stringValue(item['review']),
        detail: '',
        metadata: metadata,
      );
    case 'contextCompaction':
      return (
        kind: 'context_compaction',
        title: completed
            ? 'Contexte compacté'
            : 'Compactage du contexte en cours',
        text: completed
            ? 'Codex a condensé l’historique pour poursuivre le travail.'
            : 'Codex condense l’historique pour libérer de la place.',
        detail: '',
        metadata: '',
      );
    default:
      final summary = _firstNonEmpty(item, const [
        'text',
        'query',
        'path',
        'prompt',
        'command',
        'tool',
      ]);
      final detailItem = Map<String, Object?>.from(item)
        ..remove('id')
        ..remove('type');
      return (
        kind: type.isEmpty ? 'activity' : type,
        title: type.isEmpty ? 'Activité Codex' : _humanize(type),
        text: summary.isEmpty ? 'Informations détaillées disponibles' : summary,
        detail: detailItem.isEmpty ? '' : _pretty(detailItem),
        metadata: status.isEmpty ? metadata : _statusLabel(status),
      );
  }
}

String _itemMetadata(Map<String, Object?> item, {required bool completed}) {
  final parts = <String>[];
  final status = _stringValue(item['status']);
  if (const {
        'userMessage',
        'agentMessage',
        'imageView',
      }.contains(item['type']) &&
      completed &&
      (status.isEmpty || status == 'completed')) {
    return '';
  }
  parts.add(
    completed && (status.isEmpty || status == 'completed')
        ? 'Terminé'
        : completed
        ? _statusLabel(status)
        : 'En cours',
  );
  final duration = (item['durationMs'] as num?)?.toInt();
  if (duration != null) parts.add(_formatDuration(duration));
  return parts.join('  •  ');
}

bool _isImagePart(Map part) =>
    const {'localImage', 'image', 'input_image'}.contains(part['type']);

List<String> _messageThumbnails(Map<String, Object?> item) {
  if (item['type'] == 'imageView') {
    final thumbnail = item['thumbnail'];
    return [thumbnail is String ? thumbnail : ''];
  }
  final content = item['content'];
  if (item['type'] != 'userMessage' || content is! List) return const [];
  return [
    for (final part in content.whereType<Map>().where(_isImagePart))
      if (part['thumbnail'] is String)
        part['thumbnail'] as String
      else if (part['url'] is String &&
          (part['url'] as String).startsWith('data:image/'))
        (part['url'] as String).split(',').last
      else
        '',
  ];
}

class _MessageThumbnail extends StatefulWidget {
  const _MessageThumbnail(
    this.encoded, {
    required this.label,
    required this.path,
    this.load,
  });
  final String path;
  final Future<Uint8List> Function()? load;
  final String label;
  final String encoded;

  @override
  State<_MessageThumbnail> createState() => _MessageThumbnailState();
}

class _MessageThumbnailState extends State<_MessageThumbnail> {
  late MemoryImage? _image = _decode();

  MemoryImage? _decode() {
    final encoded = widget.encoded;
    if (encoded.isEmpty ||
        encoded.length > ((maxPromptImageBytes + 2) ~/ 3) * 4) {
      return null;
    }
    try {
      return MemoryImage(base64Decode(encoded));
    } on FormatException {
      return null;
    }
  }

  @override
  void didUpdateWidget(_MessageThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.encoded != widget.encoded) _image = _decode();
  }

  @override
  Widget build(BuildContext context) {
    final preview = _image;
    final label = context.tr(widget.label);
    final tooltip = widget.path.isNotEmpty
        ? widget.path
        : preview == null
        ? context.tr('Aperçu indisponible')
        : label;
    const fallback = Icon(Icons.image_outlined, size: 32);
    if (preview == null) return Tooltip(message: tooltip, child: fallback);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () {
            Tooltip.dismissAllToolTips();
            showDialog<void>(
              context: context,
              builder: (_) => _ImageViewer(
                preview: preview,
                label: label,
                load: widget.load,
                viewed: widget.label == 'Image consultée',
              ),
            );
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: 48,
              minHeight: 44,
              maxWidth: 120,
              maxHeight: 88,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image(
                image: ResizeImage(
                  preview,
                  width: 240,
                  height: 176,
                  policy: ResizeImagePolicy.fit,
                ),
                semanticLabel: label,
                alignment: Alignment.topLeft,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => fallback,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ImageViewer extends StatefulWidget {
  const _ImageViewer({
    required this.preview,
    required this.label,
    required this.load,
    required this.viewed,
  });
  final MemoryImage preview;
  final String label;
  final Future<Uint8List> Function()? load;
  final bool viewed;
  @override
  State<_ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<_ImageViewer> {
  final transform = TransformationController();
  late final Future<Uint8List>? original = widget.load == null
      ? null
      : Future.sync(widget.load!);

  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  void _zoom(Size size, double factor) {
    if (factor == 1) {
      transform.value = Matrix4.identity();
      return;
    }
    final center = size.center(Offset.zero);
    final point = transform.toScene(center);
    final scale = (transform.value.getMaxScaleOnAxis() * factor).clamp(
      1.0,
      10.0,
    );
    final x = (center.dx - point.dx * scale).clamp(
      size.width * (1 - scale),
      0.0,
    );
    final y = (center.dy - point.dy * scale).clamp(
      size.height * (1 - scale),
      0.0,
    );
    transform.value = Matrix4.identity()
      ..translateByDouble(x, y, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  @override
  Widget build(BuildContext context) => Dialog(
    key: const Key('image-viewer'),
    insetPadding: EdgeInsets.all(
      MediaQuery.sizeOf(context).width < 600 ? 10 : 24,
    ),
    backgroundColor: context.cakeColor(AppThemeKey.cardBackground),
    surfaceTintColor: Colors.transparent,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CakeDialogHeader(
          title: widget.label,
          icon: Icons.image_outlined,
          closeTooltip: context.tr('Fermer'),
          onClose: () => Navigator.pop(context),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, bounds) {
              final size = bounds.biggest;
              return FutureBuilder<Uint8List>(
                future: original,
                builder: (context, result) {
                  final bytes = result.data;
                  final loading =
                      result.connectionState == ConnectionState.waiting;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      InteractiveViewer(
                        transformationController: transform,
                        maxScale: 10,
                        child: GestureDetector(
                          onDoubleTap: () =>
                              _zoom(size, transform.value.isIdentity() ? 2 : 1),
                          child: Image(
                            image: bytes == null
                                ? widget.preview
                                : MemoryImage(bytes),
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                            semanticLabel: widget.label,
                            errorBuilder: (_, _, _) => Center(
                              child: Text(context.tr('Aperçu indisponible')),
                            ),
                          ),
                        ),
                      ),
                      if (loading)
                        const Align(
                          alignment: Alignment.topCenter,
                          child: LinearProgressIndicator(),
                        ),
                      if (!loading && bytes == null && widget.viewed)
                        Align(
                          alignment: Alignment.topCenter,
                          child: Material(
                            color: context.cakeColor(
                              AppThemeKey.cardBackground,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                context.tr(
                                  'Original indisponible · miniature uniquement',
                                ),
                              ),
                            ),
                          ),
                        ),
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Material(
                            color: context.cakeColor(
                              AppThemeKey.cardBackground,
                            ),
                            elevation: 3,
                            borderRadius: BorderRadius.circular(24),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: context.tr('Zoom arrière'),
                                  icon: const Icon(Icons.remove_rounded),
                                  onPressed: () => _zoom(size, .5),
                                ),
                                IconButton(
                                  tooltip: context.tr('Ajuster à la fenêtre'),
                                  icon: const Icon(Icons.fit_screen_rounded),
                                  onPressed: () => _zoom(size, 1),
                                ),
                                IconButton(
                                  tooltip: context.tr('Zoom avant'),
                                  icon: const Icon(Icons.add_rounded),
                                  onPressed: () => _zoom(size, 2),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}

String _messageContent(Object? content) {
  if (content is String) return content;
  if (content is! List<Object?>) return _stringValue(content);
  final parts = <String>[];
  for (final value in content) {
    if (value is String) {
      parts.add(value);
      continue;
    }
    if (value is Map<Object?, Object?>) {
      if (_isImagePart(value)) continue;
      final item = value.map((key, value) => MapEntry('$key', value));
      final text = _firstNonEmpty(item, const ['text', 'path', 'url']);
      if (text.isNotEmpty) parts.add(text);
    }
  }
  return parts.join('\n');
}

List<Map<String, Object?>> _maps(Object? value) =>
    (value as List<Object?>? ?? const [])
        .whereType<Map<Object?, Object?>>()
        .map((item) => item.map((key, value) => MapEntry('$key', value)))
        .toList(growable: false);

String _fileChangeDetail(Map<String, Object?> change) {
  final path = _stringValue(change['path']);
  final kind = _humanize(_stringValue(change['kind']));
  final diff = _stringValue(change['diff']);
  final heading = [kind, path].where((value) => value.isNotEmpty).join(' · ');
  return diff.isEmpty ? heading : '$heading\n$diff';
}

String _sections(Map<String, Object?> item, List<(String, String)> sections) =>
    sections
        .where((section) => item[section.$2] != null)
        .map((section) => '${section.$1}\n${_pretty(item[section.$2])}')
        .join('\n\n');

String _firstNonEmpty(Map<String, Object?> item, List<String> keys) {
  for (final key in keys) {
    final text = _stringValue(item[key]);
    if (text.isNotEmpty) return text;
  }
  return '';
}

String _stringValue(Object? value) {
  if (value == null) return '';
  if (value is String) return value.trim();
  if (value is List<Object?> && value.every((item) => item is String)) {
    return value.cast<String>().join(' ').trim();
  }
  return '';
}

String _pretty(Object? value) {
  if (value is String) return value;
  try {
    return const JsonEncoder.withIndent('  ').convert(value);
  } on Object {
    return '$value';
  }
}

String _humanize(String value) {
  if (value.isEmpty) return '';
  final words = value
      .replaceAllMapped(
        RegExp(r'([a-z0-9])([A-Z])'),
        (match) => '${match[1]} ${match[2]}',
      )
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .trim();
  return words.isEmpty ? '' : '${words[0].toUpperCase()}${words.substring(1)}';
}

String _reasoningText(Map<String, Object?> item) {
  for (final key in const ['summary', 'content']) {
    final value = item[key];
    if (value is List<Object?>) {
      final text = value
          .map((part) => part is Map ? part['text'] : part)
          .whereType<String>()
          .join('\n')
          .trim();
      if (text.isNotEmpty) return text;
    }
  }
  return '';
}

String _completedCommandTitle(Map<String, Object?> item) {
  final status = item['status'] as String? ?? '';
  final exitCode = (item['exitCode'] as num?)?.toInt();
  if (status == 'failed' || (exitCode != null && exitCode != 0)) {
    return 'Commande échouée';
  }
  if (status == 'declined') return 'Commande refusée';
  return 'Commande terminée';
}

String _commandMetadata(Map<String, Object?> item, {required bool completed}) {
  final parts = <String>[];
  final status = item['status'] as String? ?? '';
  final cwd = item['cwd'] as String? ?? '';
  final exitCode = (item['exitCode'] as num?)?.toInt();
  final durationMs = (item['durationMs'] as num?)?.toInt();

  parts.add(completed ? _statusLabel(status) : 'En cours');
  if (exitCode != null) parts.add('code $exitCode');
  if (durationMs != null) parts.add(_formatDuration(durationMs));
  if (cwd.isNotEmpty) parts.add(cwd);
  return parts.join('  •  ');
}

String _statusLabel(String status) => switch (status) {
  'completed' => 'Terminée',
  'failed' => 'Échec',
  'declined' => 'Refusée',
  'inProgress' => 'En cours',
  _ => status.isEmpty ? 'Terminée' : status,
};

String _formatDuration(int milliseconds) {
  if (milliseconds < 1000) return '$milliseconds ms';
  final seconds = milliseconds / 1000;
  return seconds < 10
      ? '${seconds.toStringAsFixed(1)} s'
      : '${seconds.round()} s';
}

String _eventTitle(BridgeEvent event) {
  if (event.kind == 'message_delta') return 'Codex';
  if (event.kind == 'user_message') return 'Vous';
  if (event.kind == 'turn_started') return 'Tour démarré';
  if (event.kind == 'turn_completed') return 'Tour terminé';
  if (event.kind == 'error') return 'Erreur';
  if (event.kind == 'warning') return 'Avertissement';
  if (event.method == 'item/plan/delta') return 'Plan';
  return 'Activité';
}

String _timelineMetadata(BuildContext context, String metadata) {
  final parts = metadata.split('  •  ');
  parts[0] = context.tr(parts.first);
  return parts.join('  •  ');
}

bool _commandFailed(TimelineEntry entry) =>
    entry.title == 'Commande échouée' || entry.title == 'Commande refusée';

String _commandPreview(String raw) {
  // Hide only the shell wrapper in the summary. Keep the original in details.
  final text = raw.trim().replaceFirst(
    RegExp(r'''^(?:/\S*/)?(?:ba|z|fi)?sh\s+-l?c\s+'''),
    '',
  );
  final unquoted =
      text.length >= 2 &&
          (text.startsWith("'") || text.startsWith('"')) &&
          text.endsWith(text[0])
      ? text.substring(1, text.length - 1).trimLeft()
      : text;
  return unquoted.split('\n').first.trimRight();
}

class _CommandTile extends StatelessWidget {
  const _CommandTile(this.entry, this.latest);
  final bool latest;
  final TimelineEntry entry;

  @override
  Widget build(BuildContext context) {
    final failed = _commandFailed(entry);
    final running = entry.title == 'Commande en cours';
    final label = context.tr(entry.title);
    final preview = _commandPreview(entry.text);
    final secondary = context.cakeColor(AppThemeKey.textSecondary);
    final iconColor = failed
        ? Theme.of(context).colorScheme.error
        : running
        ? context.cakeColor(AppThemeKey.brandAccent)
        : secondary;
    const code = TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.4);
    return Material(
      color: context.cakeColor(AppThemeKey.tableSelectedBackground),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: ValueKey((
          entry.itemId.isEmpty ? entry.at.microsecondsSinceEpoch : entry.itemId,
          latest,
        )),
        initiallyExpanded: latest,
        shape: const Border(),
        collapsedShape: const Border(),
        dense: true,
        minTileHeight: 44,
        tilePadding: const EdgeInsets.symmetric(horizontal: 12),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        title: LayoutBuilder(
          builder: (context, constraints) {
            final wide =
                constraints.maxWidth >=
                MediaQuery.textScalerOf(context).scale(390);
            return Row(
              children: [
                Tooltip(
                  message: label,
                  excludeFromSemantics: true,
                  child: Icon(
                    failed
                        ? Icons.error_outline_rounded
                        : running
                        ? Icons.hourglass_top_rounded
                        : Icons.terminal_rounded,
                    size: 18,
                    color: iconColor,
                    semanticLabel: wide ? null : label,
                  ),
                ),
                const SizedBox(width: 8),
                if (wide || preview.isEmpty) ...[
                  Flexible(
                    flex: preview.isEmpty ? 1 : 0,
                    child: Text(
                      label,
                      style: TextStyle(
                        color: iconColor,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                if (preview.isNotEmpty)
                  Expanded(
                    child: Text(
                      preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: code,
                    ),
                  ),
                if (wide) ...[
                  const SizedBox(width: 8),
                  Text(
                    DateFormat('HH:mm:ss').format(entry.at.toLocal()),
                    style: TextStyle(fontSize: 10.5, color: secondary),
                  ),
                ],
              ],
            );
          },
        ),
        children: [
          if (entry.text.isNotEmpty &&
              (entry.text != preview || preview.length > 48))
            Text(
              entry.text,
              style: code,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          if (entry.detail.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0x12000000),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                entry.detail.trimRight(),
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: code,
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => showCommandDialog(
                context,
                command: entry.text,
                output: entry.detail,
                metadata: _timelineMetadata(context, entry.metadata),
                failed: failed,
              ),
              icon: const Icon(Icons.open_in_full_rounded, size: 16),
              label: Text(context.tr('Voir la commande et la sortie')),
            ),
          ),
          if (entry.metadata.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _timelineMetadata(context, entry.metadata),
                style: TextStyle(fontSize: 10.5, color: secondary),
              ),
            ),
        ],
      ),
    );
  }
}

class TimelineCard extends StatelessWidget {
  final bool latest;
  const TimelineCard({
    super.key,
    this.latest = false,
    this.onRefine,
    this.onImplement,
    required this.entry,
    this.readFile,
    this.readImage,
  });
  final Future<Uint8List> Function(String)? readImage;
  final TimelineEntry entry;
  final VoidCallback? onRefine;
  final VoidCallback? onImplement;
  final Future<String> Function(String path)? readFile;

  Future<void> _copyCodexResponse(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: entry.text));
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          context.tr(
            entry.kind == 'plan' ? 'Plan copié.' : 'Réponse de Codex copiée.',
          ),
        ),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (entry.kind == 'file_change' && entry.fileChanges.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final change in entry.fileChanges)
            FileChangeCard(
              change: change,
              at: entry.at,
              applied: entry.fileChangesApplied,
              readFile: readFile == null ? null : () => readFile!(change.path),
            ),
        ],
      );
    }
    if (entry.kind == 'command_execution') return _CommandTile(entry, latest);
    final mobile = MediaQuery.sizeOf(context).width < 600;
    final isPlan = entry.kind == 'plan';
    final isViewedImage = entry.kind == 'image_view';
    final isUser = entry.kind == 'user_message';
    final isMessage = entry.kind == 'message_delta';
    final isError = entry.kind == 'error' || entry.kind == 'warning';
    final isReasoning = entry.kind == 'reasoning';
    final isLifecycle =
        entry.kind == 'turn_started' || entry.kind == 'turn_completed';
    final surface = context.cakeColor(AppThemeKey.cardBackground);
    final color = isPlan
        ? Color.alphaBlend(_planColor(context).withValues(alpha: .07), surface)
        : isError
        ? Theme.of(context).colorScheme.errorContainer
        : isUser
        ? surface
        : isMessage
        ? Color.alphaBlend(
            context.cakeColor(AppThemeKey.success).withValues(alpha: .14),
            surface,
          )
        : context.cakeColor(AppThemeKey.tableSelectedBackground);
    final icon = isPlan
        ? Icons.fact_check_outlined
        : isError
        ? Icons.error_outline_rounded
        : isMessage
        ? Icons.auto_awesome_rounded
        : isUser
        ? Icons.person_outline_rounded
        : isViewedImage
        ? Icons.image_outlined
        : isReasoning
        ? Icons.psychology_outlined
        : isLifecycle
        ? (entry.kind == 'turn_completed'
              ? Icons.check_circle_outline_rounded
              : Icons.play_circle_outline_rounded)
        : Icons.terminal_rounded;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: mobile ? 11 : 14, vertical: 14),
      decoration: BoxDecoration(
        color: color,
        border: isPlan
            ? Border.all(color: _planColor(context).withValues(alpha: .35))
            : null,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                icon,
                size: 19,
                color: context.cakeColor(AppThemeKey.textSecondary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      context.tr(entry.title),
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.2,
                        leadingDistribution: TextLeadingDistribution.even,
                        fontWeight: FontWeight.w800,
                        color: context.cakeColor(AppThemeKey.textSecondary),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Text(
                        DateFormat('HH:mm:ss').format(entry.at.toLocal()),
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.2,
                          leadingDistribution: TextLeadingDistribution.even,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: context.cakeColor(AppThemeKey.textSecondary),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if ((isMessage || isPlan) && entry.text.trim().isNotEmpty)
                IconButton(
                  key: Key('copy-codex-response-${entry.itemId}'),
                  tooltip: context.tr(
                    isPlan ? 'Copier le plan' : 'Copier la réponse de Codex',
                  ),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(
                    minWidth: 30,
                    minHeight: 30,
                  ),
                  iconSize: 17,
                  onPressed: () => _copyCodexResponse(context),
                  icon: const Icon(Icons.copy_rounded),
                ),
            ],
          ),
          Padding(
            padding: EdgeInsetsDirectional.only(start: mobile ? 0 : 29),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!isViewedImage && entry.text.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  if (isMessage || isReasoning || isPlan)
                    ConversationMarkdown(data: entry.text)
                  else
                    Text(
                      entry.kind == 'context_compaction'
                          ? context.tr(entry.text)
                          : entry.text,
                      style: const TextStyle(height: 1.35, fontSize: 14),
                    ),
                ],
                if (entry.thumbnails.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final thumbnail in entry.thumbnails)
                        _MessageThumbnail(
                          thumbnail,
                          path: isViewedImage ? entry.text : '',
                          load:
                              isViewedImage &&
                                  entry.imageRef.isNotEmpty &&
                                  readImage != null
                              ? () => readImage!(entry.imageRef)
                              : null,
                          label: isViewedImage
                              ? 'Image consultée'
                              : 'Image jointe',
                        ),
                    ],
                  ),
                ],
                if (entry.detail.isNotEmpty) ...[
                  const SizedBox(height: 9),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0x12000000),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      entry.detail.trimRight(),
                      style: const TextStyle(
                        height: 1.35,
                        fontFamily: 'monospace',
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                ],
                if (isPlan && onImplement != null) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        OutlinedButton.icon(
                          key: const Key('refine-plan'),
                          style: mobile
                              ? OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                )
                              : null,
                          onPressed: onRefine,
                          icon: const Icon(Icons.edit_outlined, size: 17),
                          label: Text(context.tr('Affiner le plan')),
                        ),
                        FilledButton.icon(
                          key: const Key('implement-plan'),
                          style: mobile
                              ? FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                )
                              : null,
                          onPressed: onImplement,
                          icon: const Icon(Icons.play_arrow_rounded, size: 19),
                          label: Text(context.tr('Implémenter le plan')),
                        ),
                      ],
                    ),
                  ),
                ],
                if (entry.metadata.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  Text(
                    _timelineMetadata(context, entry.metadata),
                    style: TextStyle(
                      fontSize: 10.5,
                      color: context.cakeColor(AppThemeKey.textSecondary),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

typedef ResolveApproval = Future<void> Function({
  String? decision,
  Map<String, List<String>>? answers,
  Map<String, Object?>? permissions,
  String scope,
});

class ApprovalPanel extends StatefulWidget {
  const ApprovalPanel({
    super.key,
    required this.approval,
    required this.controller,
    required this.projectId,
    required this.onResolve,
  });

  final Approval approval;
  final BridgeController controller;
  final String projectId;
  final ResolveApproval onResolve;

  @override
  State<ApprovalPanel> createState() => _ApprovalPanelState();
}

class _ApprovalPanelState extends State<ApprovalPanel> {
  final localAuth = LocalAuthentication();
  final answers = <String, String>{};
  bool busy = false;
  bool sessionScope = false;
  bool closing = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_closeWhenResolvedElsewhere);
  }

  @override
  void didUpdateWidget(covariant ApprovalPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_closeWhenResolvedElsewhere);
      widget.controller.addListener(_closeWhenResolvedElsewhere);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_closeWhenResolvedElsewhere);
    super.dispose();
  }

  void _closeWhenResolvedElsewhere() {
    if (!mounted || closing) return;
    final stillPending =
        widget.controller
            .runtime(widget.projectId)
            ?.approvals
            .any((approval) => approval.id == widget.approval.id) ??
        false;
    if (stillPending) return;
    closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  List<Map<String, Object?>> get questions =>
      (widget.approval.questions as List<Object?>? ?? const [])
          .whereType<Map<Object?, Object?>>()
          .map((item) => item.map((key, value) => MapEntry('$key', value)))
          .toList(growable: false);

  Future<void> _resolve({
    String? decision,
    Map<String, List<String>>? questionAnswers,
    Map<String, Object?>? permissions,
  }) async {
    // local_auth has no Linux implementation. Never silently approve or send
    // a fabricated biometric confirmation on that platform.
    if (defaultTargetPlatform == TargetPlatform.linux) return;
    if (busy) return;
    setState(() => busy = true);
    try {
      final authenticated = await localAuth.authenticate(
        localizedReason: context.tr('Confirmez votre réponse à Codex'),
        persistAcrossBackgrounding: true,
      );
      if (!authenticated) return;
      await widget.onResolve(
        decision: decision,
        answers: questionAnswers,
        permissions: permissions,
        scope: sessionScope ? 'session' : 'turn',
      );
      if (mounted && !closing) {
        closing = true;
        Navigator.of(context).pop();
      }
    } on Object catch (error) {
      if (mounted) showBridgeError(context, error);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _openLinuxTerminal() {
    final controller = widget.controller;
    final id = widget.projectId;
    final navigator = Navigator.of(context);
    closing = true;
    navigator.pop();
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(
          builder: (_) =>
              CodexTerminalPage(controller: controller, projectId: id),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      20,
      12,
      20,
      MediaQuery.viewInsetsOf(context).bottom + 20,
    ),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.black12,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: context.cakeColor(AppThemeKey.tableSelectedBackground),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  Icons.security_rounded,
                  color: context.cakeColor(AppThemeKey.warning),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.approval.isQuestion
                          ? context.tr('Choix demandé par Codex')
                          : widget.approval.isFileChange
                          ? context.tr('Modification de fichiers')
                          : context.tr('Autorisation demandée'),
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      DateFormat('HH:mm')
                          .format(widget.approval.createdAt.toLocal()),
                      style: TextStyle(
                        color: context.cakeColor(AppThemeKey.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (widget.approval.reason.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(widget.approval.reason),
          ],
          if (widget.approval.command.isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF202525),
                borderRadius: BorderRadius.circular(14),
              ),
              child: SelectableText(
                widget.approval.command,
                style: const TextStyle(
                  color: Color(0xFFE4F0FA),
                  fontFamily: 'monospace',
                  fontSize: 12.5,
                ),
              ),
            ),
          ],
          if (widget.approval.workingDirectory.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              widget.approval.workingDirectory,
              style: TextStyle(
                fontSize: 11,
                color: context.cakeColor(AppThemeKey.textSecondary),
              ),
            ),
          ],
          if (widget.approval.grantRoot.isNotEmpty) ...[
            const SizedBox(height: 14),
            _ApprovalPathNotice(
              label: context.tr('Accès en écriture demandé'),
              path: widget.approval.grantRoot,
            ),
          ],
          if (widget.approval.fileChanges.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(
              context.tr('Fichiers concernés'),
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            ...widget.approval.fileChanges.map(
              (change) => FileChangeCard(
                change: change,
                at: widget.approval.createdAt,
                readFile: () => widget.controller.readChangedFile(
                  widget.projectId,
                  widget.approval.itemId,
                  change.path,
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          if (defaultTargetPlatform == TargetPlatform.linux) ...[
            Text(
              context.tr(
                'La confirmation locale n’est pas disponible sur Linux. Répondez dans le terminal Codex ou dans la session d’origine.',
              ),
            ),
            if (widget.controller.runtime(widget.projectId)?.canOpenTerminal ==
                true) ...[
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _openLinuxTerminal,
                icon: const Icon(Icons.terminal_rounded),
                label: Text(context.tr('Commandes / · Terminal Codex')),
              ),
            ],
          ] else if (widget.approval.isQuestion)
            ..._questionFields()
          else if (widget.approval.isPermission)
            ..._permissionActions()
          else
            ..._decisionActions(),
          if (busy) ...[
            const SizedBox(height: 14),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: 8),
          if (defaultTargetPlatform != TargetPlatform.linux)
            Row(
              children: [
                Icon(
                  Icons.fingerprint_rounded,
                  size: 18,
                  color: context.cakeColor(AppThemeKey.textSecondary),
                ),
                SizedBox(width: 7),
                Expanded(
                  child: Text(
                    context.tr(
                      'Chaque réponse est confirmée par le verrouillage de cet appareil.',
                    ),
                    style: TextStyle(
                      fontSize: 11,
                      color: context.cakeColor(AppThemeKey.textSecondary),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    ),
  );

  List<Widget> _decisionActions() {
    final offered = widget.approval.availableDecisions.toSet();
    final showSession = offered.isEmpty || offered.contains('acceptForSession');
    return [
      FilledButton.icon(
        onPressed: busy ? null : () => _resolve(decision: 'accept'),
        icon: const Icon(Icons.check_rounded),
        label: Padding(
          padding: EdgeInsets.symmetric(vertical: 13),
          child: Text(context.tr('Autoriser une fois')),
        ),
      ),
      if (showSession) ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: busy ? null : () => _resolve(decision: 'acceptForSession'),
          icon: const Icon(Icons.all_inclusive_rounded),
          label: Text(context.tr('Autoriser pour la session')),
        ),
      ],
      const SizedBox(height: 8),
      TextButton.icon(
        onPressed: busy ? null : () => _resolve(decision: 'decline'),
        icon: const Icon(Icons.close_rounded),
        label: Text(context.tr('Refuser')),
        style: TextButton.styleFrom(
          foregroundColor: context.cakeColor(AppThemeKey.error),
        ),
      ),
    ];
  }

  List<Widget> _questionFields() {
    final fields = <Widget>[];
    for (final question in questions) {
      final id = question['id'] as String? ?? '';
      final options = (question['options'] as List<Object?>? ?? const [])
          .whereType<Map<Object?, Object?>>()
          .map((item) => item.map((key, value) => MapEntry('$key', value)))
          .toList(growable: false);
      fields.add(
        Text(
          question['question'] as String? ??
              question['header'] as String? ??
              id,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      );
      fields.add(const SizedBox(height: 8));
      for (final option in options) {
        final label = option['label'] as String? ?? '';
        final selected = answers[id] == label;
        fields.add(
          ListTile(
            onTap: busy ? null : () => setState(() => answers[id] = label),
            leading: Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              color: selected ? Theme.of(context).colorScheme.primary : null,
            ),
            title: Text(label),
            subtitle: Text(option['description'] as String? ?? ''),
          ),
        );
      }
      fields.add(
        TextFormField(
          enabled: !busy,
          decoration: InputDecoration(
            labelText: context.tr('Réponse personnalisée'),
          ),
          onChanged: (value) => answers[id] = value.trim(),
        ),
      );
      fields.add(const SizedBox(height: 16));
    }
    fields.add(
      FilledButton.icon(
        onPressed: busy
            ? null
            : () {
                final response = <String, List<String>>{};
                for (final question in questions) {
                  final id = question['id'] as String? ?? '';
                  final answer = answers[id]?.trim() ?? '';
                  if (id.isNotEmpty && answer.isNotEmpty) {
                    response[id] = [answer];
                  }
                }
                if (response.length != questions.length) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(context.tr('Répondez à chaque question.')),
                    ),
                  );
                  return;
                }
                _resolve(questionAnswers: response);
              },
        icon: const Icon(Icons.send_rounded),
        label: Padding(
          padding: EdgeInsets.symmetric(vertical: 13),
          child: Text(context.tr('Envoyer les réponses')),
        ),
      ),
    );
    return fields;
  }

  List<Widget> _permissionActions() => [
    if (widget.approval.permissions != null)
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(12),
        ),
        child: SelectableText(
          const JsonEncoder.withIndent('  ')
              .convert(widget.approval.permissions),
          style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
        ),
      ),
    SwitchListTile(
      value: sessionScope,
      onChanged: busy ? null : (value) => setState(() => sessionScope = value),
      title: Text(context.tr('Conserver pour la session')),
    ),
    FilledButton.icon(
      onPressed: busy
          ? null
          : () =>
                _resolve(permissions: widget.approval.permissions ?? const {}),
      icon: const Icon(Icons.check_rounded),
      label: Padding(
        padding: EdgeInsets.symmetric(vertical: 13),
        child: Text(context.tr('Accorder ces permissions')),
      ),
    ),
    const SizedBox(height: 8),
    TextButton.icon(
      onPressed: busy ? null : () => _resolve(permissions: const {}),
      icon: const Icon(Icons.close_rounded),
      label: Text(context.tr('Ne rien accorder')),
      style: TextButton.styleFrom(
        foregroundColor: context.cakeColor(AppThemeKey.error),
      ),
    ),
  ];
}

class _ApprovalPathNotice extends StatelessWidget {
  const _ApprovalPathNotice({required this.label, required this.path});

  final String label;
  final String path;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: context.cakeColor(AppThemeKey.tableSelectedBackground),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        SelectableText(path, style: const TextStyle(fontFamily: 'monospace')),
      ],
    ),
  );
}

void showBridgeError(
  BuildContext context,
  Object error, {
  bool aboveComposer = false,
}) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(context.tr(error.toString())),
      behavior: SnackBarBehavior.floating,
      margin: aboveComposer ? const EdgeInsets.fromLTRB(12, 0, 12, 76) : null,
    ),
  );
}
