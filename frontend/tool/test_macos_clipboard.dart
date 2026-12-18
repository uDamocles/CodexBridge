// Compile test/native_clipboard_fixture.m with clang -dynamiclib -fobjc-arc -framework AppKit.
// Pass the resulting test-only dylib as the first argument; no system clipboard access.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:codex_bridge/clipboard_macos.dart';
import 'package:codex_bridge/models.dart';

void main(List<String> arguments) {
  if (!Platform.isMacOS || arguments.length != 1) {
    throw ArgumentError('Pass the compiled macOS clipboard fixture dylib.');
  }
  final library = DynamicLibrary.open(arguments.single);
  final fixture = library
      .lookupFunction<
        Pointer<Void> Function(Int32),
        Pointer<Void> Function(int)
      >('bridge_clipboard_fixture');
  final release = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('bridge_clipboard_fixture_release');
  final expected = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );
  for (var variant = 0; variant < 4; variant++) {
    final receiver = fixture(variant);
    try {
      final bytes = readMacClipboardImage(pasteboard: receiver);
      if (variant == 0 &&
          (bytes == null || base64Encode(bytes) != base64Encode(expected))) {
        throw StateError('PNG bytes changed.');
      }
      if (variant == 1 &&
          (bytes == null ||
              base64Encode(bytes.sublist(0, 8)) != 'iVBORw0KGgo=')) {
        throw StateError('TIFF was not converted to PNG.');
      }
      if (variant == 2 && bytes != null) {
        throw StateError('Empty image was not ignored.');
      }
      if (variant == 3) {
        throw StateError('Oversize image accepted.');
      }
    } on PromptImageTooLarge {
      if (variant != 3) rethrow;
    } finally {
      release(receiver);
    }
  }
  stdout.writeln(
    'Native macOS clipboard reader: PNG, TIFF conversion, empty data and 8 MiB limit verified. System clipboard untouched.',
  );
}
