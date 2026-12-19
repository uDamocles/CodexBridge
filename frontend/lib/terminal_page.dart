import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm2/xterm.dart';

import 'bridge_controller.dart';
import 'design/bridge_theme.dart';
import 'localization/bridge_language.dart';
import 'terminal_connection.dart';
import 'secure_storage.dart';

const _lightTerminalTheme = TerminalTheme(
  background: Color(0xffe9edf1),
  foreground: Color(0xff38495b),
  cursor: Color(0xff365e80),
  selection: Color(0x333e7299),
  black: Color(0xff38495b),
  white: Color(0xff38495b),
  brightBlack: Color(0xff465b70),
  brightWhite: Color(0xff38495b),
  red: Color(0xff914352),
  brightRed: Color(0xff9b4351),
  green: Color(0xff306450),
  brightGreen: Color(0xff306951),
  yellow: Color(0xff80522b),
  brightYellow: Color(0xff87542a),
  blue: Color(0xff365e80),
  brightBlue: Color(0xff36628b),
  cyan: Color(0xff30636b),
  brightCyan: Color(0xff326772),
  magenta: Color(0xff744b77),
  brightMagenta: Color(0xff794d7a),
  searchHitBackground: Color(0xff80522b),
  searchHitBackgroundCurrent: Color(0xff365e80),
  searchHitForeground: Colors.white,
);

// ANSI accents are tuned for contrast on each background. Codex may also
// supply explicit RGB pairs for diffs, independently of the ANSI palette.
TerminalTheme _palette(
  int paper,
  int ink,
  int muted,
  int red,
  int green,
  int yellow,
  int blue,
  int magenta,
  int cyan,
) {
  Color rgb(int v) => Color(0xff000000 | v);
  final fg = rgb(ink), bg = rgb(paper);
  return TerminalTheme(
    background: bg,
    foreground: fg,
    cursor: fg,
    selection: rgb(blue).withValues(alpha: .28),
    black: fg,
    brightBlack: rgb(muted),
    white: fg,
    brightWhite: fg,
    red: rgb(red),
    brightRed: rgb(red),
    green: rgb(green),
    brightGreen: rgb(green),
    yellow: rgb(yellow),
    brightYellow: rgb(yellow),
    blue: rgb(blue),
    brightBlue: rgb(blue),
    magenta: rgb(magenta),
    brightMagenta: rgb(magenta),
    cyan: rgb(cyan),
    brightCyan: rgb(cyan),
    searchHitBackground: rgb(yellow),
    searchHitBackgroundCurrent: rgb(blue),
    searchHitForeground: bg,
  );
}

final _palettes = <String, TerminalTheme>{
  'Dracula': _palette(
    0x282a36,
    0xf8f8f2,
    0xa0a8cf,
    0xff7070,
    0x50fa7b,
    0xf1fa8c,
    0xbd93f9,
    0xff79c6,
    0x8be9fd,
  ),
  'Nord': _palette(
    0x2e3440,
    0xeceff4,
    0xa8b5c9,
    0xef929a,
    0xa3be8c,
    0xebcb8b,
    0x81a1c1,
    0xd19dcc,
    0x88c0d0,
  ),
  'Monokai': _palette(
    0x272822,
    0xf8f8f2,
    0xb3b4a1,
    0xff638e,
    0xa6e22e,
    0xe6db74,
    0x66d9ef,
    0xae81ff,
    0x6ee5ca,
  ),
  'Solarized Dark': _palette(
    0x002b36,
    0x93a1a1,
    0x849b9f,
    0xfa7066,
    0xa1b838,
    0xdbad38,
    0x50a7df,
    0xe174ac,
    0x47bdb2,
  ),
  'Solarized Light': _palette(
    0xfdf6e3,
    0x465f66,
    0x556b72,
    0xb82e2d,
    0x576a00,
    0x886100,
    0x19699e,
    0xac356f,
    0x14746b,
  ),
  'GitHub Light': _palette(
    0xffffff,
    0x24292f,
    0x57606a,
    0xcf222e,
    0x116329,
    0x805600,
    0x0550ae,
    0x8250df,
    0x09656c,
  ),
};

// Codex uses true color and the indexed xterm cube in addition to ANSI.
// Tone down bright accents on the paper surface only. Preserve color pairs
// on custom backgrounds (for example a full-screen editor or diff).
class _BridgeTerminal extends Terminal {
  _BridgeTerminal() : super(maxLines: 4000);
  bool light = false;
  TerminalTheme lightPalette = _lightTerminalTheme;

  static const _band = 0xdbe4ec;
  static const _levels = [0, 95, 135, 175, 215, 255];

  @override
  void setForegroundColorRgb(int r, int g, int b) {
    if (light &&
        (cursor.background == 0 || (cursor.background & 0xffffff) == _band)) {
      final color = HSLColor.fromColor(Color.fromARGB(255, r, g, b));
      if ((r - g).abs() <= 28 && (b - g).abs() <= 28 && g >= 112) {
        final muted = lightPalette.brightBlack.toARGB32();
        return super.setForegroundColorRgb(
          (muted >> 16) & 255,
          (muted >> 8) & 255,
          muted & 255,
        );
      }
      if (color.saturation > .25 && (r >= 175 || g >= 175 || b >= 175)) {
        final tone = switch (color.hue) {
          < 24 || >= 345 => lightPalette.red,
          < 75 => lightPalette.yellow,
          < 165 => lightPalette.green,
          < 195 => lightPalette.cyan,
          < 260 => lightPalette.blue,
          _ => lightPalette.magenta,
        };
        final rgb = tone.toARGB32();
        return super.setForegroundColorRgb(
          (rgb >> 16) & 255,
          (rgb >> 8) & 255,
          rgb & 255,
        );
      }
    }
    super.setForegroundColorRgb(r, g, b);
  }

  @override
  void setForegroundColor256(int index) {
    if (light && index >= 16 && index < 232) {
      final n = index - 16;
      return setForegroundColorRgb(
        _levels[n ~/ 36],
        _levels[n ~/ 6 % 6],
        _levels[n % 6],
      );
    }
    if (light && index >= 243 && index <= 255) {
      final gray = 8 + (index - 232) * 10;
      return setForegroundColorRgb(gray, gray, gray);
    }
    super.setForegroundColor256(index);
  }

  @override
  void setBackgroundColorRgb(int r, int g, int b) {
    if (light && g >= 232 && (r - g).abs() <= 10 && (b - g).abs() <= 10) {
      return super.setBackgroundColorRgb(
        _band >> 16,
        (_band >> 8) & 255,
        _band & 255,
      );
    }
    super.setBackgroundColorRgb(r, g, b);
  }

  @override
  void setBackgroundColor256(int index) {
    if (light && (index == 231 || index == 255)) {
      return setBackgroundColorRgb(255, 255, 255);
    }
    super.setBackgroundColor256(index);
  }
}

class CodexTerminalPage extends StatefulWidget {
  const CodexTerminalPage({
    super.key,
    required this.controller,
    required this.projectId,
    this.initialCommand,
    this.onInitialCommandSent,
  });
  final BridgeController controller;
  final String projectId;
  final String? initialCommand;
  final VoidCallback? onInitialCommandSent;

  @override
  State<CodexTerminalPage> createState() => _CodexTerminalPageState();
}

class _CodexTerminalPageState extends State<CodexTerminalPage>
    with WidgetsBindingObserver {
  final terminal = _BridgeTerminal();
  final focus = FocusNode();
  final bytes = StreamController<List<int>>();
  late final BridgeTerminalConnection connection;
  StreamSubscription<Map<String, Object?>>? output;
  StreamSubscription<String>? decoded;
  bool initialSent = false;
  static const _keyPalette = 'codex_bridge_terminal_palette';
  final _local = LocalUiPreferences.forCurrentApp();
  String _selected = 'Connectiva';
  bool _picked = false;
  Future<void> _writing = Future.value();

  Future<void> _restorePalette() async {
    try {
      final name =
          await (_local?.readTerminalPalette() ??
              bridgeSecureStorage.read(key: _keyPalette));
      if (mounted && !_picked && name != null && _palettes.containsKey(name)) {
        setState(() {
          _selected = name;
          _updateBrightness();
        });
      }
    } on Object {
      /* Display preferences must not block opening a terminal. */
    }
  }

  void _updateBrightness() {
    final theme = _palettes[_selected];
    terminal.light = theme == null
        ? Theme.of(context).brightness == Brightness.light
        : theme.background.computeLuminance() > .5;
    terminal.lightPalette = theme ?? _lightTerminalTheme;
  }

  void _selectPalette(String name) {
    setState(() {
      _picked = true;
      _selected = name;
      _updateBrightness();
    });
    _writing = _writing.then((_) async {
      try {
        await (_local?.writeTerminalPalette(name) ??
            bridgeSecureStorage.write(key: _keyPalette, value: name));
      } on Object {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.tr('Thème non enregistré.'))),
          );
        }
      }
    });
  }

  Widget _paletteButton(BuildContext context) {
    final colors = {'Connectiva': _appPalette(context), ..._palettes};
    return MenuAnchor(
      style: cakeDropdownMenuStyle(context),
      menuChildren: [
        for (final e in colors.entries)
          MenuItemButton(
            key: ValueKey('terminal-theme-${e.key}'),
            onPressed: () => _selectPalette(e.key),
            leadingIcon: Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: e.value.background,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Theme.of(context).dividerColor),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final color in [
                    e.value.red,
                    e.value.green,
                    e.value.blue,
                  ])
                    Container(
                      width: 8,
                      height: 12,
                      margin: const EdgeInsets.symmetric(horizontal: 1),
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                ],
              ),
            ),
            trailingIcon: _selected == e.key
                ? const Icon(Icons.check_rounded, size: 18)
                : const SizedBox.square(dimension: 18),
            child: Text(e.key),
          ),
      ],
      builder: (context, menu, _) => IconButton(
        key: const Key('terminal-themes'),
        tooltip: context.tr('Thème du terminal'),
        icon: const Icon(Icons.palette_outlined),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_restorePalette());
    connection = widget.controller.terminalConnection(widget.projectId);
    connection.addListener(_changed);
    terminal.onOutput = connection.send;
    terminal.onResize = (cols, rows, _, _) => connection.resize(cols, rows);
    terminal.onClipboardStore = (_, text) =>
        unawaited(Clipboard.setData(ClipboardData(text: text)));
    decoded = const Utf8Decoder(allowMalformed: true)
        .bind(bytes.stream)
        .listen(terminal.write);
    output = connection.output.listen((frame) {
      if (frame['reset'] == true) terminal.write('\x1bc');
      final data = frame['data'] as String?;
      if (data != null) bytes.add(base64Decode(data));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(connection.start(terminal.viewWidth, terminal.viewHeight));
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateBrightness();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      connection.resume();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(connection.pause());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    connection.removeListener(_changed);
    connection.dispose();
    unawaited(output?.cancel());
    unawaited(decoded?.cancel());
    unawaited(bytes.close());
    focus.dispose();
    super.dispose();
  }

  TerminalTheme _appPalette(BuildContext context) {
    if (Theme.of(context).brightness == Brightness.light) {
      return _lightTerminalTheme;
    }
    Color color(String key) => context.cakeColor(key);
    final ink = color(AppThemeKey.textPrimary),
        background = color(AppThemeKey.contentSurface);
    return TerminalTheme(
      cursor: ink,
      selection: color(AppThemeKey.brandAccent).withValues(alpha: .3),
      foreground: ink,
      background: background,
      black: ink,
      white: ink,
      brightBlack: color(AppThemeKey.textSecondary),
      brightWhite: ink,
      red: color(AppThemeKey.error),
      brightRed: color(AppThemeKey.error),
      green: color(AppThemeKey.success),
      brightGreen: color(AppThemeKey.success),
      yellow: color(AppThemeKey.warning),
      brightYellow: color(AppThemeKey.warning),
      blue: color(AppThemeKey.brandAccent),
      brightBlue: color(AppThemeKey.brandAccent),
      cyan: color(AppThemeKey.brandAccent),
      brightCyan: color(AppThemeKey.brandAccent),
      magenta: const Color(0xFFB05CC6),
      brightMagenta: const Color(0xFFB05CC6),
      searchHitBackground: color(AppThemeKey.warning),
      searchHitBackgroundCurrent: color(AppThemeKey.brandAccent),
      searchHitForeground: background,
    );
  }

  Widget _key(
    String label,
    VoidCallback action, {
    String? tooltip,
    IconData? icon,
  }) => Tooltip(
    message: tooltip ?? label,
    child: TextButton(
      onPressed: connection.ready && !connection.ended ? action : null,
      child: icon == null ? Text(label) : Icon(icon, size: 18),
    ),
  );

  void _input(String value) {
    terminal.textInput(value);
    focus.requestFocus();
  }

  bool _showVirtualKeys(BuildContext context) {
    if (!kIsWeb &&
        const {
          TargetPlatform.macOS,
          TargetPlatform.windows,
          TargetPlatform.linux,
        }.contains(defaultTargetPlatform)) {
      return false;
    }
    return MediaQuery.sizeOf(context).width < 1100;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      toolbarHeight: bridgeToolbarHeight,
      title: Text(
        context.tr('Terminal Codex'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
      ),
      actions: [
        _paletteButton(context),
        if (_showVirtualKeys(context))
          IconButton(
            tooltip: context.tr('Afficher le clavier'),
            icon: const Icon(Icons.keyboard_outlined),
            onPressed: () {
              focus.requestFocus();
              SystemChannels.textInput.invokeMethod<void>('TextInput.show');
            },
          ),
      ],
    ),
    body: SafeArea(
      top: false,
      child: Column(
        children: [
          if (connection.error != null)
            MaterialBanner(
              content: Text(context.tr(connection.error!)),
              actions: [
                TextButton(
                  onPressed: () {
                    terminal.write('\x1bc');
                    unawaited(connection.reconnect());
                  },
                  child: Text(context.tr('Réessayer')),
                ),
              ],
            ),
          if (connection.suspended && connection.error == null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Semantics(
                liveRegion: true,
                child: Text(context.tr('Mise à jour en cours…')),
              ),
            ),
          if (connection.ended && connection.error == null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                context.tr(
                  'Le terminal est fermé. La conversation reste disponible sur la machine.',
                ),
              ),
            ),
          if (!connection.ready &&
              connection.error == null &&
              !connection.ended)
            const LinearProgressIndicator(),
          Expanded(
            child: TerminalView(
              terminal,
              key: const Key('codex-terminal-view'),
              focusNode: focus,
              autofocus: false,
              theme: _palettes[_selected] ?? _appPalette(context),
              keyboardAppearance: terminal.light
                  ? Brightness.light
                  : Brightness.dark,
              textStyle: TerminalStyle(
                fontSize: MediaQuery.sizeOf(context).width < 600 ? 13 : 15,
                height: 1.4,
              ),
              textScaler: MediaQuery.textScalerOf(context),
              padding: const EdgeInsets.all(12),
              readOnly: !connection.ready || connection.ended,
              cursorBlink: !MediaQuery.disableAnimationsOf(context),
              onCopy: (text) => Clipboard.setData(ClipboardData(text: text)),
              onPaste: () async {
                final data = await Clipboard.getData('text/plain');
                if (mounted && data?.text != null) terminal.paste(data!.text!);
              },
            ),
          ),
          if (widget.initialCommand != null && !initialSent)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: FilledButton.icon(
                key: const Key('terminal-run-prepared-command'),
                onPressed: connection.ready && !connection.ended
                    ? () {
                        terminal.textInput(widget.initialCommand!);
                        terminal.keyInput(TerminalKey.enter);
                        setState(() => initialSent = true);
                        widget.onInitialCommandSent?.call();
                        focus.requestFocus();
                      }
                    : null,
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(
                  '${context.tr('Exécuter')} ${widget.initialCommand!.split(' ').first}',
                ),
              ),
            ),
          if (_showVirtualKeys(context))
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _key(
                    '/',
                    () => _input('/'),
                    tooltip: context.tr('Commandes Codex'),
                  ),
                  _key('Esc', () => terminal.keyInput(TerminalKey.escape)),
                  _key('Tab', () => terminal.keyInput(TerminalKey.tab)),
                  _key(
                    '↑',
                    () => terminal.keyInput(TerminalKey.arrowUp),
                    icon: Icons.arrow_upward_rounded,
                  ),
                  _key(
                    '↓',
                    () => terminal.keyInput(TerminalKey.arrowDown),
                    icon: Icons.arrow_downward_rounded,
                  ),
                  _key(
                    '←',
                    () => terminal.keyInput(TerminalKey.arrowLeft),
                    icon: Icons.arrow_back_rounded,
                  ),
                  _key(
                    '→',
                    () => terminal.keyInput(TerminalKey.arrowRight),
                    icon: Icons.arrow_forward_rounded,
                  ),
                  _key(
                    '↵',
                    () => terminal.keyInput(TerminalKey.enter),
                    tooltip: context.tr('Valider'),
                    icon: Icons.keyboard_return_rounded,
                  ),
                  _key(
                    'Ctrl+C',
                    () => terminal.keyInput(TerminalKey.keyC, ctrl: true),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}
