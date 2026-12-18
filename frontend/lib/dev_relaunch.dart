import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';

/// Local macOS builds only. Two consecutive instances exchange their
/// state in memory over an app-private Unix socket, never in the app bundle.
class DevRelaunch {
  static String? _id;
  static bool get enabled => _id != null;
  static String? _instance(String key) {
    final id = Platform.environment[key];
    return id != null && RegExp(r'^[A-F0-9-]{36}$').hasMatch(id) ? id : null;
  }

  static InternetAddress _address(String id) => InternetAddress(
    '${Directory.systemTemp.path}/cb-${id.substring(0, 12)}',
    type: InternetAddressType.unix,
  );

  static String? selected;
  static bool archived = false;
  static final drafts = <String, (String, List<PromptImage>)>{};
  static final _editors = <String, (String, List<PromptImage>) Function()>{};

  static void register(String id, (String, List<PromptImage>) Function() read) {
    if (_id != null) _editors[id] = read;
  }

  static void unregister(String id) => _editors.remove(id);

  static String _snapshot() => jsonEncode({
    'selected': selected,
    'archived': archived,
    'drafts': {
      for (final entry in drafts.entries) entry.key: _encode(entry.value),
      for (final entry in _editors.entries) entry.key: _encode(entry.value()),
    },
  });

  static Map<String, Object?> _encode((String, List<PromptImage>) draft) => {
    'text': draft.$1,
    'images': [
      for (final image in draft.$2)
        {
          'bytes': base64Encode(image.bytes),
          'name': image.name,
          'mime': image.mimeType,
        },
    ],
  };

  static Future<void> start(Future<void> firstFrame) async {
    if (!Platform.isMacOS) return;
    final id = _id = _instance('CODEX_BRIDGE_DEV_INSTANCE');
    if (id == null) return;
    try {
      final server = await ServerSocket.bind(_address(id), 0);
      server.listen((socket) => _transfer(socket, id));
    } on SocketException {
      return; // Normal startup must still work if IPC is unavailable.
    }
    final previous = _instance('CODEX_BRIDGE_REPLACES');
    if (previous == null || previous == id) return;
    Socket? socket;
    try {
      final client = socket = await Socket.connect(
        _address(previous),
        0,
        timeout: const Duration(seconds: 2),
      );
      client.writeln(previous);
      final lines = StreamIterator(
        client
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter()),
      );
      if (!await lines.moveNext().timeout(const Duration(seconds: 5))) {
        client.destroy();
        return;
      }
      final data = jsonDecode(lines.current) as Map;
      selected = data['selected'] as String?;
      archived = data['archived'] == true;
      for (final entry in (data['drafts'] as Map).entries) {
        final value = entry.value as Map;
        drafts[entry.key as String] = (
          value['text'] as String,
          [
            // A running older build still hands off a single inline image.
            for (final image
                in (value['images'] as List? ??
                    [if (value['bytes'] != null) value]))
              PromptImage(
                bytes: base64Decode(image['bytes']),
                name: image['name'],
                mimeType: image['mime'],
              ),
          ],
        );
      }
      unawaited(
        firstFrame.then((_) async {
          try {
            client.writeln('ready');
            await client.close();
          } on SocketException {
            client.destroy();
          } finally {
            await lines.cancel();
          }
        }),
      );
    } on Object {
      socket?.destroy();
    }
  }

  static Future<void> _transfer(Socket socket, String id) async {
    try {
      final lines = StreamIterator(
        socket
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter()),
      );
      if (!await lines.moveNext().timeout(const Duration(seconds: 2)) ||
          lines.current != id) {
        return;
      }
      final state = _snapshot();
      socket.writeln(state);
      await socket.flush();
      if (await lines.moveNext().timeout(const Duration(seconds: 15)) &&
          lines.current == 'ready' &&
          state == _snapshot()) {
        // Preserve the old window if the user continued editing during launch.
        try {
          await File(_address(id).address).delete();
        } on FileSystemException {
          // A socket may already have been unlinked.
        }
        exit(0);
      }
    } on Object {
      // A failed handover must leave this window and its drafts intact.
    } finally {
      socket.destroy();
    }
  }
}
