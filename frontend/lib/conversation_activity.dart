import 'dart:async';

import 'package:flutter/material.dart';

import 'bridge_controller.dart';
import 'design/bridge_theme.dart';
import 'localization/bridge_language.dart';

/// The label is derived only from events in this turn. Automatic permission
/// review is activity, not a request for user authorization.
String conversationActivityLabel(ProjectRuntime runtime) {
  var label = 'Codex travaille…';
  final reviews = <String>{};
  final heading = runtime.earlierHeading.copy();
  var waitingForUser = false;
  for (final event in runtime.events) {
    if (runtime.turnId.isNotEmpty &&
        event.turnId.isNotEmpty &&
        event.turnId != runtime.turnId) {
      continue;
    }
    heading.accept(event);
    final data = event.data;
    final params = data is Map ? data : const <String, Object?>{};
    if (event.kind == 'turn_started') {
      reviews.clear();

      waitingForUser = false;
      label = 'Codex travaille…';
    }
    if (event.method == 'thread/status/changed') {
      final status = params['status'];
      final flags = status is Map ? status['activeFlags'] : null;
      waitingForUser = flags is List && flags.contains('waitingOnUserInput');
    }
    final reviewId = params['reviewId'] as String? ?? event.itemId;
    if (event.method == 'item/autoApprovalReview/started') {
      reviews.add(reviewId);
    }
    if (event.method == 'item/autoApprovalReview/completed') {
      reviews.remove(reviewId);
    }
    if (event.method == 'item/reasoning/summaryTextDelta') {
      label = 'Raisonnement en cours';
    }
    if (event.method == 'item/agentMessage/delta') {
      label = 'Rédaction de la réponse';
    }
    final item = params['item'];
    if (item is! Map) continue;
    final type = item['type'];
    if (event.method == 'item/started') {
      label = switch (type) {
        'commandExecution' => 'Exécution de commande',
        'fileChange' => 'Modification des fichiers',
        'reasoning' => 'Raisonnement en cours',
        'agentMessage' => 'Rédaction de la réponse',
        'webSearch' => 'Recherche web',
        'mcpToolCall' => '${item['server'] ?? 'MCP'} · ${item['tool'] ?? ''}',
        _ => label,
      };
    }
    if (event.method == 'item/completed' &&
        const [
          'contextCompaction',
          'commandExecution',
          'fileChange',
          'mcpToolCall',
          'webSearch',
        ].contains(type)) {
      label = 'Codex travaille…';
    }
  }
  if (runtime.approvals.isNotEmpty) return 'Action requise';
  if (waitingForUser) return 'En attente de votre réponse';
  if (heading.compactingItem != null &&
      (runtime.turnId.isEmpty ||
          heading.turn.isEmpty ||
          heading.turn == runtime.turnId)) {
    return 'Compactage du contexte en cours';
  }
  if (reviews.isNotEmpty) return 'Analyse de la demande d’autorisation';
  if ((label == 'Raisonnement en cours' || label == 'Codex travaille…') &&
      heading.title.isNotEmpty &&
      (runtime.turnId.isEmpty || heading.turn == runtime.turnId)) {
    return heading.title;
  }
  return label;
}

class ConversationActivity extends StatefulWidget {
  const ConversationActivity({
    super.key,
    required this.runtime,
    this.onInterrupt,
    this.compact = false,
  });
  final ProjectRuntime runtime;
  final VoidCallback? onInterrupt;
  final bool compact;

  @override
  State<ConversationActivity> createState() => _ConversationActivityState();
}

class _ConversationActivityState extends State<ConversationActivity> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.runtime.turnStartedAt != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final start = widget.runtime.turnStartedAt;
    final elapsed = start == null ? null : DateTime.now().difference(start);
    final seconds = elapsed == null ? 0 : elapsed.inSeconds.clamp(0, 999999999);
    final duration = seconds >= 3600
        ? '${seconds ~/ 3600}:${((seconds ~/ 60) % 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}'
        : '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    final accent = context.cakeColor(AppThemeKey.brandAccent);
    return ColoredBox(
      key: const Key('conversation-current-activity'),
      color: Color.alphaBlend(
        accent.withValues(alpha: .10),
        context.cakeColor(AppThemeKey.cardBackground),
      ),
      child: SafeArea(
        top: false,
        bottom: false,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          constraints: BoxConstraints(minHeight: widget.compact ? 28 : 44),
          child: Row(
            children: [
              SizedBox(
                width: widget.compact ? 32 : 48,
                child: Icon(Icons.bolt_rounded, color: accent, size: 19),
              ),
              Expanded(
                child: Text(
                  context.tr(conversationActivityLabel(widget.runtime)),
                  maxLines: widget.compact ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (elapsed != null) ...[
                const SizedBox(width: 10),
                Text(
                  duration,
                  key: const Key('conversation-elapsed'),
                  style: TextStyle(
                    fontSize: 12,
                    color: context.cakeColor(AppThemeKey.textSecondary),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              if (!widget.compact && widget.onInterrupt != null) ...[
                const SizedBox(width: 4),
                IconButton(
                  style: IconButton.styleFrom(minimumSize: const Size(48, 44)),
                  tooltip: context.tr('Interrompre'),
                  onPressed: widget.onInterrupt,
                  icon: const Icon(Icons.stop_circle_outlined, size: 20),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
