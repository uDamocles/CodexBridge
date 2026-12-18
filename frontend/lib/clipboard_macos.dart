import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'models.dart';

bool get usesMacPasteboard => Platform.isMacOS;
// An explicit receiver allows native tests without accessing the system clipboard.
Uint8List? readMacClipboardImage({Pointer<Void>? pasteboard}) =>
    _MacPasteboard.instance.readImage(pasteboard: pasteboard);

/// AppKit access also works with a previously compiled local development runner.
/// No clipboard polling, temporary files, or extra application permissions.
class _MacPasteboard {
  static final instance = _MacPasteboard();
  final DynamicLibrary _library;
  _MacPasteboard() : _library = _load();

  static DynamicLibrary _load() {
    DynamicLibrary.open('/System/Library/Frameworks/AppKit.framework/AppKit');
    return DynamicLibrary.open('/usr/lib/libobjc.A.dylib');
  }

  late final _class = _library
      .lookupFunction<
        Pointer<Void> Function(Pointer<Utf8>),
        Pointer<Void> Function(Pointer<Utf8>)
      >('objc_getClass');
  late final _selector = _library
      .lookupFunction<
        Pointer<Void> Function(Pointer<Utf8>),
        Pointer<Void> Function(Pointer<Utf8>)
      >('sel_registerName');
  late final _send0 = _library
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>)
      >('objc_msgSend');
  late final _send1 = _library
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>, Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>, Pointer<Void>)
      >('objc_msgSend');
  late final _length = _library
      .lookupFunction<
        UintPtr Function(Pointer<Void>, Pointer<Void>),
        int Function(Pointer<Void>, Pointer<Void>)
      >('objc_msgSend');
  late final _encode = _library
      .lookupFunction<
        Pointer<Void> Function(
          Pointer<Void>,
          Pointer<Void>,
          UintPtr,
          Pointer<Void>,
        ),
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>, int, Pointer<Void>)
      >('objc_msgSend');
  late final _pushPool = _library
      .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'objc_autoreleasePoolPush',
      );
  late final _popPool = _library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('objc_autoreleasePoolPop');

  Pointer<Void> _named(
    String value,
    Pointer<Void> Function(Pointer<Utf8>) lookup,
  ) {
    final name = value.toNativeUtf8();
    try {
      return lookup(name);
    } finally {
      calloc.free(name);
    }
  }

  Pointer<Void> _sel(String name) => _named(name, _selector);
  Pointer<Void> _cls(String name) => _named(name, _class);
  Pointer<Void> _string(String value) {
    final text = value.toNativeUtf8();
    try {
      return _send1(
        _cls('NSString'),
        _sel('stringWithUTF8String:'),
        text.cast(),
      );
    } finally {
      calloc.free(text);
    }
  }

  Uint8List? readImage({Pointer<Void>? pasteboard}) {
    final pool = _pushPool();
    try {
      final board =
          pasteboard ?? _send0(_cls('NSPasteboard'), _sel('generalPasteboard'));
      if (board.address == 0) return null;
      var data = _send1(board, _sel('dataForType:'), _string('public.png'));
      if (data.address == 0) {
        var tiff = _send1(board, _sel('dataForType:'), _string('public.tiff'));
        if (tiff.address == 0) {
          final image = _send1(
            _send0(_cls('NSImage'), _sel('alloc')),
            _sel('initWithPasteboard:'),
            board,
          );
          if (image.address == 0) return null;
          _send0(image, _sel('autorelease'));
          tiff = _send0(image, _sel('TIFFRepresentation'));
        }
        if (tiff.address == 0) return null;
        final bitmap = _send1(
          _cls('NSBitmapImageRep'),
          _sel('imageRepWithData:'),
          tiff,
        );
        if (bitmap.address == 0) return null;
        final properties = _send0(_cls('NSDictionary'), _sel('dictionary'));
        // NSBitmapImageFileTypePNG = 4.
        data = _encode(
          bitmap,
          _sel('representationUsingType:properties:'),
          4,
          properties,
        );
      }
      if (data.address == 0) return null;
      final length = _length(data, _sel('length'));
      if (length == 0) return null;
      if (length > maxPromptImageBytes) throw const PromptImageTooLarge();
      final bytes = _send0(data, _sel('bytes')).cast<Uint8>();
      if (bytes.address == 0) return null;
      return Uint8List.fromList(bytes.asTypedList(length));
    } finally {
      _popPool(pool);
    }
  }
}
