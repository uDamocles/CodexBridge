import 'dart:typed_data';

import 'package:pasteboard/pasteboard.dart';

import 'clipboard_macos_stub.dart'
    if (dart.library.io) 'clipboard_macos.dart'
    as native;
import 'models.dart';

/// Reads images only in response to an explicit paste in the composer.
class PromptClipboard {
  const PromptClipboard({this.readBytes});
  final Future<Uint8List?> Function()? readBytes;

  Future<PromptImage?> readImage() async {
    final bytes = readBytes != null
        ? await readBytes!()
        : native.usesMacPasteboard
        ? native.readMacClipboardImage()
        : await Pasteboard.image;
    if (bytes == null || bytes.isEmpty) return null;
    if (bytes.length > maxPromptImageBytes) throw const PromptImageTooLarge();
    final (
      mime,
      extension,
    ) = bytes.length >= 3 && bytes[0] == 0xff && bytes[1] == 0xd8
        ? ('image/jpeg', 'jpg')
        : bytes.length >= 3 &&
              bytes[0] == 0x47 &&
              bytes[1] == 0x49 &&
              bytes[2] == 0x46
        ? ('image/gif', 'gif')
        : bytes.length >= 12 &&
              bytes[8] == 0x57 &&
              bytes[9] == 0x45 &&
              bytes[10] == 0x42 &&
              bytes[11] == 0x50
        ? ('image/webp', 'webp')
        : ('image/png', 'png');
    return PromptImage(
      bytes: bytes,
      name: 'clipboard.$extension',
      mimeType: mime,
    );
  }
}
