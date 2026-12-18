import 'package:flutter/services.dart';

import 'image_panel_stub.dart'
    if (dart.library.io) 'image_panel_macos.dart'
    as native;
import 'models.dart';

class PromptImagePicker {
  const PromptImagePicker();

  static const _channel = MethodChannel('dev.codexbridge/image_picker');

  Future<List<PromptImage>> pick() async {
    if (native.usesMacImagePanel) return native.pickMacImages();
    try {
      final result = await _channel.invokeListMethod<Object?>('pickImages');
      if (result == null) return [];
      return result.cast<Map>().map((entry) {
        final bytes = entry['bytes'];
        if (bytes is! Uint8List || bytes.isEmpty) throw const FormatException();
        return PromptImage(
          bytes: bytes,
          name: entry['name'] as String? ?? 'image',
          mimeType: entry['mimeType'] as String? ?? 'application/octet-stream',
        );
      }).toList();
    } on PlatformException catch (error) {
      if (error.code == 'image_too_large') {
        throw const PromptImageBatchTooLarge();
      }
      rethrow;
    }
  }
}
