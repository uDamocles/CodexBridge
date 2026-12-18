import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'localization/bridge_language.dart';
import 'models.dart';
import 'prompt_clipboard.dart';

/// The message field owns paste and physical Enter; ordinary text editing
/// continues through Flutter's EditableText actions.
class PromptInput extends StatefulWidget {
  const PromptInput({
    super.key,
    required this.controller,
    this.focusNode,
    required this.enabled,
    required this.onSend,
    this.onPasteImage,
    this.clipboard = const PromptClipboard(),
    this.minLines = 1,
    this.maxLines = 5,
    this.textCapitalization = TextCapitalization.sentences,
    this.decoration = const InputDecoration(),
  });
  final TextEditingController controller;
  final FocusNode? focusNode;
  final bool enabled;
  final VoidCallback onSend;
  final ValueChanged<PromptImage>? onPasteImage;
  final PromptClipboard clipboard;
  final int minLines;
  final int maxLines;
  final TextCapitalization textCapitalization;
  final InputDecoration decoration;

  @override
  State<PromptInput> createState() => _PromptInputState();
}

class _PromptInputState extends State<PromptInput> {
  final _localFocus = FocusNode();
  FocusNode get _focus => widget.focusNode ?? _localFocus;
  bool _pasting = false;
  int _pasteGeneration = 0;

  @override
  void dispose() {
    _localFocus.dispose();
    super.dispose();
  }

  void _submit() {
    if (!widget.enabled) return;
    _pasteGeneration++;
    widget.onSend();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.enter &&
        event.logicalKey != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    final composing = widget.controller.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) {
      return KeyEventResult.ignored;
    }
    if (!widget.enabled) return KeyEventResult.handled;
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      if (keys.isShiftPressed) {
        final value = widget.controller.value;
        final selection = value.selection.isValid
            ? value.selection
            : TextSelection.collapsed(offset: value.text.length);
        widget.controller.value = value.copyWith(
          text: value.text.replaceRange(selection.start, selection.end, '\n'),
          selection: TextSelection.collapsed(offset: selection.start + 1),
          composing: TextRange.empty,
        );
      } else if (event is KeyDownEvent) {
        _submit();
      }
    }
    return KeyEventResult.handled;
  }

  Future<void> _paste(VoidCallback fallback) async {
    if (!widget.enabled || _pasting) return;
    _pasting = true;
    final generation = ++_pasteGeneration;
    try {
      final image = await widget.clipboard.readImage();
      if (!mounted ||
          !widget.enabled ||
          !_focus.hasFocus ||
          generation != _pasteGeneration) {
        return;
      }
      if (image != null && widget.onPasteImage != null) {
        widget.onPasteImage!(image);
      } else {
        fallback();
      }
    } on Object catch (error) {
      if (!mounted || !widget.enabled || generation != _pasteGeneration) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr(
              error is PromptImageTooLarge
                  ? 'Cette image dépasse 8 Mo. Choisissez une image plus légère.'
                  : 'Impossible de lire l’image du presse-papier.',
            ),
          ),
        ),
      );
    } finally {
      _pasting = false;
    }
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onKeyEvent: _key,
    child: Actions(
      actions: {
        PasteTextIntent: _PromptPasteAction(
          (fallback) => unawaited(_paste(fallback)),
        ),
      },
      child: TextField(
        key: const Key('prompt-text-input'),
        focusNode: _focus,
        controller: widget.controller,
        enabled: widget.enabled,
        minLines: widget.minLines,
        maxLines: widget.maxLines,
        textCapitalization: widget.textCapitalization,
        textInputAction: TextInputAction.send,
        decoration: widget.decoration,
        onSubmitted: (_) => _submit(),
        contextMenuBuilder: (context, editable) {
          void paste() {
            editable.hideToolbar();
            _focus.requestFocus();
            unawaited(
              _paste(() {
                if (editable.mounted) {
                  unawaited(editable.pasteText(SelectionChangedCause.toolbar));
                }
              }),
            );
          }

          final buttons = [
            for (final button in editable.contextMenuButtonItems)
              button.type == ContextMenuButtonType.paste
                  ? ContextMenuButtonItem(
                      type: ContextMenuButtonType.paste,
                      onPressed: paste,
                    )
                  : button,
          ];
          // Image-only clipboards aren't reported by Clipboard.hasStrings.
          if (widget.enabled &&
              !buttons.any(
                (item) => item.type == ContextMenuButtonType.paste,
              )) {
            buttons.insert(
              0,
              ContextMenuButtonItem(
                type: ContextMenuButtonType.paste,
                onPressed: paste,
              ),
            );
          }
          return AdaptiveTextSelectionToolbar.buttonItems(
            anchors: editable.contextMenuAnchors,
            buttonItems: buttons,
          );
        },
      ),
    ),
  );
}

class _PromptPasteAction extends Action<PasteTextIntent> {
  _PromptPasteAction(this.paste);
  final void Function(VoidCallback fallback) paste;

  @override
  Object? invoke(PasteTextIntent intent) {
    final original = callingAction;
    paste(() => original?.invoke(intent));
    return null;
  }
}
