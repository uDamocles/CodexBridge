import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'models.dart';

bool get usesMacImagePanel => Platform.isMacOS;

typedef _PanelResult = Void Function(Pointer<Utf8>);

@Native<Void Function(Pointer<NativeFunction<_PanelResult>>)>(
  assetId: 'package:codex_bridge/bridge_image_panel.dylib',
  symbol: 'bridge_pick_images',
)
external void _openPanel(Pointer<NativeFunction<_PanelResult>> complete);

Future<List<PromptImage>> pickMacImages() async {
  final selection = Completer<String?>();
  final callback = NativeCallable<_PanelResult>.listener((Pointer<Utf8> path) {
    try {
      selection.complete(path == nullptr ? null : path.toDartString());
    } on Object catch (error, stack) {
      selection.completeError(error, stack);
    } finally {
      if (path != nullptr) malloc.free(path);
    }
  });
  final String? result;
  try {
    _openPanel(callback.nativeFunction);
    result = await selection.future;
  } finally {
    callback.close();
  }
  if (result == null) return [];
  final paths = (jsonDecode(result) as List).cast<String>();
  if (paths.length > maxPromptImages) throw const PromptImageBatchTooLarge();
  final images = <PromptImage>[];
  var remaining = maxPromptImageBytes;
  for (final path in paths) {
    final image = await readSelectedImage(File(path), remaining: remaining);
    remaining -= image.bytes.length;
    images.add(image);
  }
  return images;
}

Future<PromptImage> readSelectedImage(
  File file, {
  int remaining = maxPromptImageBytes,
}) async {
  final handle = await file.open();
  try {
    final size = await handle.length();
    if (size > maxPromptImageBytes) throw const PromptImageTooLarge();
    if (size > remaining) throw const PromptImageBatchTooLarge();
    final bytes = await handle.read(size);
    final mime = switch (bytes) {
      [137, 80, 78, 71, 13, 10, 26, 10, ...] => 'image/png',
      [255, 216, 255, ...] => 'image/jpeg',
      [71, 73, 70, 56, 55 || 57, 97, ...] => 'image/gif',
      [82, 73, 70, 70, _, _, _, _, 87, 69, 66, 80, ...] => 'image/webp',
      _ => throw const FormatException('Unsupported image'),
    };
    return PromptImage(
      bytes: bytes,
      name: file.uri.pathSegments.last,
      mimeType: mime,
    );
  } finally {
    await handle.close();
  }
}
