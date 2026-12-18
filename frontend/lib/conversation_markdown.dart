import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import 'external_link.dart';

import 'design/bridge_theme.dart';
import 'localization/bridge_language.dart';

/// A short list preview keeps the readable label rather than Markdown markers.
String conversationPreview(String source) {
  final trimmed = source.trimLeft();
  // Bound work before splitting or parsing: a last tool output can be huge.
  final prefix = trimmed
      .substring(0, trimmed.length > 500 ? 500 : trimmed.length)
      .split('\n')
      .first;
  final text = prefix.replaceFirst(
    RegExp(r'^(?:#{1,6}\s+|[-*+]\s+|\d+[.)]\s+|>\s*)'),
    '',
  );
  return md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  ).parseInline(text).map((node) => node.textContent).join();
}

/// Renders answers locally. Copying an answer still preserves its source Markdown.
class ConversationMarkdown extends StatelessWidget {
  const ConversationMarkdown({super.key, required this.data, this.openLink});

  final String data;
  final Future<bool> Function(Uri uri)? openLink;

  @override
  Widget build(BuildContext context) {
    final text = context.cakeColor(AppThemeKey.textPrimary);
    final accent = context.cakeColor(AppThemeKey.brandAccent);
    return MarkdownBody(
      data: data,
      selectable: true,
      extensionSet: md.ExtensionSet.gitHubFlavored,
      fitContent: false,
      styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
        p: TextStyle(color: text, fontSize: 14, height: 1.45),
        a: TextStyle(color: accent, decoration: TextDecoration.underline),
        code: TextStyle(color: text, fontFamily: 'monospace', fontSize: 12.5),
        codeblockDecoration: BoxDecoration(
          color: context.cakeColor(AppThemeKey.tableSelectedBackground),
          borderRadius: BorderRadius.circular(10),
        ),
        blockSpacing: 10,
        listBullet: TextStyle(color: text, fontSize: 14),
      ),
      builders: {
        'pre': _CodeBlockBuilder(),
        'a': _LinkBuilder(openLink),
        // Treat an image as a link: don't fetch external resources just by
        // opening a conversation, or load a local file from generated Markdown.
        'img': _LinkBuilder(openLink, image: true),
      },
    );
  }
}

class _CodeBlockBuilder extends MarkdownElementBuilder {
  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    // Markdown appends a newline to each block. Preserve all user whitespace.
    final raw = element.textContent;
    final code = raw.endsWith('\n') ? raw.substring(0, raw.length - 1) : raw;
    if (code.isEmpty) return const SizedBox.shrink();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
            child: SelectableText(
              code,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12.5,
                height: 1.45,
                color: context.cakeColor(AppThemeKey.textPrimary),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: context.tr('Copier le code'),
          icon: const Icon(Icons.copy_rounded, size: 18),
          color: context.cakeColor(AppThemeKey.textSecondary),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: code));
            if (!context.mounted) return;
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(context.tr('Code copié.')),
                  duration: const Duration(seconds: 2),
                ),
              );
          },
        ),
      ],
    );
  }
}

class _LinkBuilder extends MarkdownElementBuilder {
  _LinkBuilder(this.openLink, {this.image = false});
  final Future<bool> Function(Uri uri)? openLink;
  final bool image;

  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => _AnswerLink(
    url: element.attributes[image ? 'src' : 'href'] ?? '',
    label: image ? element.attributes['alt'] ?? '' : element.textContent,
    nodes: image ? const [] : element.children ?? const [],
    style: (parentStyle ?? const TextStyle(fontSize: 14)).merge(preferredStyle),
    openLink: openLink,
  );
}

class _AnswerLink extends StatelessWidget {
  const _AnswerLink({
    required this.url,
    required this.label,
    required this.nodes,
    required this.style,
    this.openLink,
  });
  final String url;
  final String label;
  final List<md.Node> nodes;
  final TextStyle style;
  final Future<bool> Function(Uri uri)? openLink;

  Future<void> _open(BuildContext context) async {
    final uri = Uri.tryParse(url);
    // Answers are untrusted content, not commands or application deep links.
    final supported =
        uri != null &&
        ((const ['https', 'http'].contains(uri.scheme) &&
                uri.host.isNotEmpty) ||
            uri.scheme == 'mailto');
    var opened = false;
    if (supported) {
      try {
        opened = await (openLink?.call(uri) ?? openConversationLink(url));
      } on Object {
        opened = false;
      }
    }
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr(
              'Impossible d’ouvrir ce lien. Vous pouvez copier son adresse.',
            ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final linkStyle = style.copyWith(
      color: context.cakeColor(AppThemeKey.brandAccent),
      decoration: TextDecoration.underline,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Flexible(
          child: Semantics(
            link: true,
            child: Tooltip(
              message: url,
              child: InkWell(
                borderRadius: BorderRadius.circular(4),
                onTap: () => _open(context),
                child: Text.rich(
                  TextSpan(
                    style: linkStyle,
                    children: nodes.isEmpty
                        ? [TextSpan(text: label.isEmpty ? url : label)]
                        : _spans(nodes),
                  ),
                ),
              ),
            ),
          ),
        ),
        Semantics(
          label: context.tr('Copier le lien'),
          child: IconButton(
            tooltip: '${context.tr("Copier l'url :")} $url',
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: url));
              if (!context.mounted) return;
              final messenger = ScaffoldMessenger.of(context);
              messenger.hideCurrentSnackBar();
              messenger.showSnackBar(
                SnackBar(
                  content: Text(context.tr('Lien copié.')),
                  duration: const Duration(seconds: 2),
                ),
              );
            },
            icon: const Icon(Icons.link_rounded, size: 17),
            color: context.cakeColor(AppThemeKey.brandAccent),
            padding: const EdgeInsets.all(8),
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            visualDensity: VisualDensity.compact,
          ),
        ),
      ],
    );
  }

  List<InlineSpan> _spans(List<md.Node> children) => [
    for (final node in children)
      if (node is md.Text)
        TextSpan(text: node.text)
      else if (node is md.Element)
        TextSpan(
          style: switch (node.tag) {
            'strong' => const TextStyle(fontWeight: FontWeight.w700),
            'em' => const TextStyle(fontStyle: FontStyle.italic),
            'del' => const TextStyle(decoration: TextDecoration.lineThrough),
            'code' => const TextStyle(fontFamily: 'monospace'),
            _ => null,
          },
          children: node.tag == 'br'
              ? [const TextSpan(text: '\n')]
              : _spans(node.children ?? const []),
        ),
  ];
}
