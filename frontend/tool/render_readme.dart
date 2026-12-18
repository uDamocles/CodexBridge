// Run from frontend/: dart run tool/render_readme.dart
import 'dart:convert';
import 'dart:io';

import 'package:markdown/markdown.dart' as md;

Future<void> main() async {
  final root = File.fromUri(Platform.script).parent.parent.parent;
  final output = Directory('${root.path}/frontend/build/web');
  await output.create(recursive: true);
  final routes = <String, String>{
    'README.md': 'readme-en.html',
    'README.fr.md': 'readme-fr.html',
    'OPEN_SOURCE.md': 'OPEN_SOURCE.html',
    'DISTRIBUTION.md': 'DISTRIBUTION.html',
    'docs/USAGE.md': 'docs/USAGE.html',
    'docs/USAGE.fr.md': 'docs/USAGE.fr.html',
    'docs/BRANDING.md': 'docs/BRANDING.html',
    'docs/OPERATIONS.fr.md': 'docs/OPERATIONS.fr.html',
    'docs/DOWNLOADS.md': 'docs/DOWNLOADS.html',
    'docs/RELEASING.md': 'docs/RELEASING.html',
    'frontend/THIRD_PARTY_NOTICES.md': 'frontend/THIRD_PARTY_NOTICES.html',
  };
  const escape = HtmlEscape(HtmlEscapeMode.element);
  for (final entry in routes.entries) {
    final source = File('${root.path}/${entry.key}');
    var content = md.markdownToHtml(
      await source.readAsString(),
      extensionSet: md.ExtensionSet.gitHubWeb,
    );
    content = content.replaceAllMapped(RegExp(r'href="([^"]+)"'), (match) {
      final target = source.uri.resolve(match[1]!);
      if (target.scheme != 'file') return match[0]!;
      final relative = target.path.startsWith(root.uri.path)
          ? target.path.substring(root.uri.path.length)
          : '';
      final route = routes[relative];
      if (route == null) return match[0]!;
      if (!target.hasFragment) return 'href="/$route"';
      // GitHub retains accents in anchors, while the local Markdown renderer
      // strips them. Use the same hash function as its heading parser.
      final anchor = md.BlockSyntax.generateAnchorHash(
        md.Element.text('h2', Uri.decodeComponent(target.fragment)),
      );
      return 'href="/$route#$anchor"';
    });
    content = content.replaceAllMapped(
      RegExp(r'<img\b[^>]*\bsrc="([^"]+)"[^>]*>'),
      (match) => '<a href="${match[1]}">${match[0]}</a>',
    );
    final english =
        entry.key == 'README.md' ||
        entry.key == 'frontend/THIRD_PARTY_NOTICES.md' ||
        entry.key == 'docs/USAGE.md' ||
        entry.key == 'docs/DOWNLOADS.md' ||
        entry.key == 'docs/RELEASING.md';
    final html =
        '''<!doctype html>
<html lang="${english ? 'en' : 'fr'}">
<head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src 'self'; style-src 'self'; script-src 'self'; base-uri 'none'">
<title>${escape.convert(entry.key)} · Codex Bridge</title>
<link rel="stylesheet" href="/readme-assets/style.css">
</head>
<body>
<header class="repo-bar"><strong>Codex Bridge</strong><nav aria-label="${english ? 'README language' : 'Langue du README'}"><a href="/readme-en.html"${english ? ' aria-current="page"' : ''}>English</a><a href="/readme-fr.html"${!english ? ' aria-current="page"' : ''}>Français</a></nav></header>
<main><div class="file-bar"><svg width="16" height="16" viewBox="0 0 16 16" fill="none" stroke="currentColor" aria-hidden="true"><path d="M4 1.5h5l3 3v10H4zM9 1.5v3h3M6 7h4M6 9.5h4M6 12h3"/></svg>${escape.convert(entry.key)}</div><article class="markdown-body">$content</article></main>
<script src="/readme-assets/theme.js"></script>
</body></html>''';
    final destination = File('${output.path}/${entry.value}');
    await destination.parent.create(recursive: true);
    await destination.writeAsString(html);
  }
  Future<void> copy(String source, String target) async {
    final destination = File('${output.path}/$target');
    await destination.parent.create(recursive: true);
    await File('${root.path}/$source').copy(destination.path);
  }

  for (final name in ['style.css', 'theme.js']) {
    await copy('docs/readme-viewer/$name', 'readme-assets/$name');
  }
  await copy('frontend/web/preview.html', 'preview.html');
  await copy('LICENSE', 'LICENSE');
  for (final entity in Directory(
    '${root.path}/docs/screenshots',
  ).listSync(recursive: true).whereType<File>()) {
    if (entity.path.endsWith('.png')) {
      final path = entity.uri.path.substring(root.uri.path.length);
      await copy(path, path);
    }
  }
  stdout.writeln('README FR/EN rendus localement, captures et liens inclus.');
}
