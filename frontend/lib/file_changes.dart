import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;

import 'design/bridge_theme.dart';
import 'localization/bridge_language.dart';
import 'models.dart';

Future<void> showCommandDialog(
  BuildContext context, {
  required String command,
  required String output,
  required String metadata,
  required bool failed,
}) => showDialog<void>(
  context: context,
  builder: (context) {
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 600;
    return Dialog(
      insetPadding: EdgeInsets.all(compact ? 12 : 24),
      backgroundColor: context.cakeColor(AppThemeKey.cardBackground),
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 1040,
          maxHeight: size.height * .9,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CakeDialogHeader(
              title: context.tr('Commande et sortie'),
              icon: Icons.terminal_rounded,
              closeTooltip: context.tr('Fermer'),
              onClose: () => Navigator.pop(context),
            ),
            Flexible(
              child: SingleChildScrollView(
                primary: true,
                padding: EdgeInsets.all(compact ? 12 : 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (metadata.isNotEmpty) ...[
                      Text(
                        metadata,
                        style: TextStyle(
                          color: failed
                              ? Theme.of(context).colorScheme.error
                              : context.cakeColor(AppThemeKey.textSecondary),
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (command.isNotEmpty) ...[
                      _CommandSection(text: command, isCommand: true),
                      const SizedBox(height: 12),
                    ],
                    _CommandSection(text: output, isCommand: false),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  },
);

class _CommandSection extends StatefulWidget {
  const _CommandSection({required this.text, required this.isCommand});
  final String text;
  final bool isCommand;

  @override
  State<_CommandSection> createState() => _CommandSectionState();
}

class _CommandSectionState extends State<_CommandSection> {
  Timer? _feedback;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (!mounted) return;
    _feedback?.cancel();
    setState(() {
      _feedback = Timer(
        const Duration(seconds: 2),
        () => setState(() => _feedback = null),
      );
    });
  }

  @override
  void dispose() {
    _feedback?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final command = widget.isCommand;
    final empty = widget.text.trim().isEmpty;
    final copied = _feedback != null;
    final ink = context.cakeColor(AppThemeKey.textPrimary);
    return Container(
      decoration: BoxDecoration(
        color: context.cakeColor(
          command
              ? AppThemeKey.tableSelectedBackground
              : AppThemeKey.appBackground,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.fromLTRB(16, 4, 6, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    context.tr(command ? 'Commande' : 'Sortie'),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: ink,
                    ),
                  ),
                ),
              ),
              if (!empty)
                IconButton(
                  onPressed: _copy,
                  tooltip: context.tr(
                    copied
                        ? (command ? 'Commande copiée.' : 'Sortie copiée.')
                        : (command ? 'Copier la commande' : 'Copier la sortie'),
                  ),
                  color: context.cakeColor(AppThemeKey.textSecondary),
                  icon: Icon(
                    copied ? Icons.check_rounded : Icons.copy_rounded,
                    size: 18,
                  ),
                )
              else
                const SizedBox(height: 40),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: empty
                ? Text(
                    context.tr('Aucune sortie.'),
                    style: TextStyle(
                      color: context.cakeColor(AppThemeKey.textSecondary),
                    ),
                  )
                : SelectableText(
                    widget.text,
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontFamily: 'Menlo',
                      fontFamilyFallback: const [
                        'Consolas',
                        'DejaVu Sans Mono',
                        'monospace',
                      ],
                      fontSize: 13,
                      height: 1.55,
                      color: ink,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class DiffLine {
  const DiffLine(this.text, this.kind, this.number);
  final String text;
  final String kind;
  final int? number;
}

List<DiffLine> parseDiff(String diff, {String kind = ''}) {
  final result = <DiffLine>[];
  int? oldLine, newLine;
  final source = diff.split('\n');
  for (var index = 0; index < source.length; index++) {
    final line = source[index];
    if (index == source.length - 1 && line.isEmpty) continue;
    if (line.startsWith('diff --git ') ||
        line.startsWith('index ') ||
        line.startsWith('--- ') ||
        line.startsWith('+++ ')) {
      continue;
    }
    final hunk = RegExp(r'^@@ -(\d+)(?:,\d+)? \+(\d+)').firstMatch(line);
    if (hunk != null) {
      oldLine = int.parse(hunk[1]!);
      newLine = int.parse(hunk[2]!);
      result.add(DiffLine(line, 'hunk', null));
      continue;
    }
    if (line.startsWith('\\ No newline')) continue;
    if (line.startsWith('+')) {
      result.add(DiffLine(line.substring(1), 'add', newLine));
      if (newLine != null) newLine++;
    } else if (line.startsWith('-')) {
      result.add(DiffLine(line.substring(1), 'delete', oldLine));
      if (oldLine != null) oldLine++;
    } else {
      final action = oldLine == null && (kind == 'add' || kind == 'delete')
          ? kind
          : 'context';
      result.add(
        DiffLine(
          line.startsWith(' ') ? line.substring(1) : line,
          action,
          newLine,
        ),
      );
      if (oldLine != null) oldLine++;
      if (newLine != null) newLine++;
    }
  }
  return result;
}

class FileChangeCard extends StatelessWidget {
  const FileChangeCard({
    super.key,
    required this.change,
    this.readFile,
    this.at,
    this.applied = false,
  });
  final DateTime? at;
  final bool applied;
  final ApprovalFileChange change;
  final Future<String> Function()? readFile;

  void _open(BuildContext context, bool fullFile) => showDialog<void>(
    context: context,
    builder: (_) => _FileChangeDialog(
      change: change,
      readFile: readFile,
      fullFile: fullFile,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final lines = parseDiff(change.diff, kind: change.kind);
    final additions = lines.where((line) => line.kind == 'add').length;
    final deletions = lines.where((line) => line.kind == 'delete').length;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: context.cakeColor(AppThemeKey.cardBackground),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.cakeColor(AppThemeKey.borderDivider)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Row(
              children: [
                const Icon(Icons.edit_note_rounded, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      Text(
                        context.tr(
                          applied
                              ? switch (change.kind) {
                                  'add' => 'Fichier créé',
                                  'delete' => 'Fichier supprimé',
                                  _ => 'Fichier modifié',
                                }
                              : change.actionLabel,
                        ),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          height: 1.25,
                          leadingDistribution: TextLeadingDistribution.even,
                        ),
                      ),
                      if (at != null)
                        Text(
                          DateFormat('HH:mm:ss').format(at!.toLocal()),
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.2,
                            leadingDistribution: TextLeadingDistribution.even,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: context.cakeColor(AppThemeKey.textSecondary),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '+$additions',
                  style: TextStyle(
                    color: context.cakeColor(AppThemeKey.success),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '−$deletions',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(40, 4, 12, 12),
            child: Tooltip(
              message: change.path,
              child: Text(
                change.path,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  height: 1.35,
                  color: context.cakeColor(AppThemeKey.textSecondary),
                ),
              ),
            ),
          ),
          for (final line in lines.take(8)) _DiffPreviewLine(line: line),
          if (lines.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(context.tr('Diff indisponible.')),
            ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 8,
              overflowSpacing: 4,
              children: [
                TextButton(
                  onPressed: change.diff.isEmpty
                      ? null
                      : () => _open(context, false),
                  child: Text(context.tr('Voir le diff complet')),
                ),
                OutlinedButton.icon(
                  onPressed: readFile == null
                      ? null
                      : () => _open(context, true),
                  icon: const Icon(Icons.open_in_full_rounded, size: 17),
                  label: Text(context.tr('Fichier complet')),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DiffPreviewLine extends StatelessWidget {
  const _DiffPreviewLine({required this.line});
  final DiffLine line;
  @override
  Widget build(BuildContext context) {
    final color = line.kind == 'add'
        ? context.cakeColor(AppThemeKey.success)
        : line.kind == 'delete'
        ? Theme.of(context).colorScheme.error
        : context.cakeColor(AppThemeKey.textSecondary);
    return Container(
      color: line.kind == 'add' || line.kind == 'delete'
          ? color.withValues(alpha: .10)
          : null,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 32,
            child: Text(
              line.number?.toString() ?? '',
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 11,
                color: context.cakeColor(AppThemeKey.textSecondary),
              ),
            ),
          ),
          SizedBox(
            width: 16,
            child: Text(
              line.kind == 'add'
                  ? '+'
                  : line.kind == 'delete'
                  ? '−'
                  : ' ',
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: color,
              ),
            ),
          ),
          Expanded(
            child: Text(
              line.text.isEmpty ? ' ' : line.text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: line.kind == 'hunk'
                    ? color
                    : context.cakeColor(AppThemeKey.textPrimary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FileChangeDialog extends StatefulWidget {
  const _FileChangeDialog({
    required this.change,
    required this.readFile,
    required this.fullFile,
  });
  final ApprovalFileChange change;
  final Future<String> Function()? readFile;
  final bool fullFile;
  @override
  State<_FileChangeDialog> createState() => _FileChangeDialogState();
}

class _FileChangeDialogState extends State<_FileChangeDialog>
    with SingleTickerProviderStateMixin {
  late final TabController tabs;
  Future<String>? content;
  Future<String> _read() => Future<String>.sync(widget.readFile!);
  @override
  void initState() {
    super.initState();
    tabs = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.fullFile ? 1 : 0,
    );
    if (widget.fullFile && widget.readFile != null) {
      content = _read();
    }
    tabs.addListener(() {
      if (tabs.index == 1 && content == null && widget.readFile != null) {
        setState(() {
          content = _read();
        });
      }
    });
  }

  @override
  void dispose() {
    tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: (size.width - 32).clamp(0.0, 1040.0),
        height: (size.height * .85).clamp(0.0, 820.0),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
              child: Row(
                children: [
                  const Icon(Icons.description_outlined, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.change.path,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: context.tr('Fermer'),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            TabBar(
              controller: tabs,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [
                Tab(text: context.tr('Modifications')),
                Tab(text: context.tr('Fichier complet')),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: tabs,
                children: [
                  _CodeScroll(text: widget.change.diff),
                  widget.readFile == null
                      ? Center(
                          child: Text(
                            context.tr('Fichier complet indisponible.'),
                          ),
                        )
                      : FutureBuilder<String>(
                          future: content,
                          builder: (context, snapshot) {
                            if (snapshot.hasError) {
                              return Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      context.tr(
                                        'Impossible de charger le fichier complet.',
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      context.tr(
                                        'Le fichier est indisponible, supprimé ou trop volumineux.',
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 12),
                                    OutlinedButton(
                                      onPressed: () => setState(() {
                                        content = _read();
                                      }),
                                      child: Text(context.tr('Réessayer')),
                                    ),
                                  ],
                                ),
                              );
                            }
                            if (!snapshot.hasData) {
                              return const Center(
                                child: CircularProgressIndicator(),
                              );
                            }
                            return _CodeScroll(
                              text: snapshot.data!,
                              emptyLabel: context.tr('Fichier vide.'),
                            );
                          },
                        ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CodeScroll extends StatelessWidget {
  const _CodeScroll({required this.text, this.emptyLabel = ''});
  final String text;
  final String emptyLabel;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    primary: false,
    child: SingleChildScrollView(
      primary: false,
      scrollDirection: Axis.horizontal,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: SelectableText(
          text.isEmpty ? emptyLabel : text,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 13,
            height: 1.5,
          ),
        ),
      ),
    ),
  );
}
