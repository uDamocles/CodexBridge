import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'models.dart';

class BridgeApiException implements Exception {
  const BridgeApiException(this.message);
  final String message;

  @override
  String toString() => message;
}

class BridgeApi {
  BridgeApi(this.project);

  final ProjectConfig project;

  Future<Uint8List> readViewedImage(String sessionId, String reference) =>
      _signedRequest(
        '/api/v2/sessions/$sessionId/images/read',
        {'reference': reference},
        (response) async {
          final bytes = BytesBuilder(copy: false);
          await for (final chunk in response.timeout(
            const Duration(seconds: 15),
          )) {
            if (bytes.length + chunk.length > maxPromptImageBytes) {
              throw const BridgeApiException('Aperçu indisponible');
            }
            bytes.add(chunk);
          }
          final data = bytes.takeBytes();
          if (data.isEmpty || sha256.convert(data).toString() != reference) {
            throw const BridgeApiException('Aperçu indisponible');
          }
          return data;
        },
      );

  Future<String> readChangedFile(
    String sessionId,
    String itemId,
    String path,
  ) async {
    final result = await _signedPost('/api/v2/sessions/$sessionId/files/read', {
      'itemId': itemId,
      'path': path,
    });
    return result['content'] as String? ?? '';
  }

  String get _baseUrl => project.baseUrl.replaceFirst(RegExp(r'/$'), '');

  Future<ProjectSnapshot> snapshot({int since = 0}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(
        Uri.parse('$_baseUrl/api/v1/snapshot?since=$since'),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${project.token}',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      final body = await utf8.decoder.bind(response).join();
      if (response.statusCode != HttpStatus.ok) {
        throw BridgeApiException(_errorMessage(body, response.statusCode));
      }
      return ProjectSnapshot.fromJson(decodeJsonObject(body));
    } on BridgeApiException {
      rethrow;
    } on Object catch (error) {
      throw BridgeApiException('Connexion impossible : $error');
    } finally {
      client.close(force: true);
    }
  }

  Future<BrokerSnapshot> brokerSnapshot({int since = 0}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(
        Uri.parse('$_baseUrl/api/v2/snapshot?since=$since'),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${project.token}',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      final body = await utf8.decoder.bind(response).join();
      if (response.statusCode != HttpStatus.ok) {
        throw BridgeApiException(_errorMessage(body, response.statusCode));
      }
      return BrokerSnapshot.fromJson(decodeJsonObject(body));
    } on BridgeApiException {
      rethrow;
    } on Object catch (error) {
      throw BridgeApiException('Connexion impossible : $error');
    } finally {
      client.close(force: true);
    }
  }

  Stream<BridgeEvent> events({int since = 0}) async* {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(
        Uri.parse('$_baseUrl/api/v1/events?since=$since'),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${project.token}',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      if (response.statusCode != HttpStatus.ok) {
        final body = await utf8.decoder.bind(response).join();
        throw BridgeApiException(_errorMessage(body, response.statusCode));
      }
      await for (final line
          in response.transform(utf8.decoder).transform(const LineSplitter())) {
        if (!line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload.isEmpty) continue;
        yield BridgeEvent.fromJson(decodeJsonObject(payload));
      }
    } finally {
      client.close(force: true);
    }
  }

  Stream<BridgeEvent> brokerEvents({int since = 0}) async* {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(
        Uri.parse('$_baseUrl/api/v2/events?since=$since'),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${project.token}',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      if (response.statusCode != HttpStatus.ok) {
        final body = await utf8.decoder.bind(response).join();
        throw BridgeApiException(_errorMessage(body, response.statusCode));
      }
      await for (final line
          in response.transform(utf8.decoder).transform(const LineSplitter())) {
        if (!line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload.isEmpty) continue;
        yield BridgeEvent.fromJson(decodeJsonObject(payload));
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<void> sendPrompt(String text, {String? threadId}) =>
      _post('/api/v1/prompts', {
        'text': text,
        if (threadId != null && threadId.isNotEmpty) 'threadId': threadId,
      });

  Future<void> setCollaborationMode(String sessionId, String mode) =>
      _post('/api/v2/sessions/$sessionId/mode', {'mode': mode});

  Future<void> sendSessionPrompt(
    String sessionId,
    String text, {
    String? threadId,
    List<PromptImage> images = const [],
    String mode = '',
    String planId = '',
  }) => _post('/api/v2/sessions/$sessionId/prompts', {
    if (mode.isNotEmpty) 'mode': mode,
    if (planId.isNotEmpty) 'planId': planId,
    'text': text,
    if (threadId != null && threadId.isNotEmpty) 'threadId': threadId,
    if (images.length == 1) 'image': images.single.toJson(),
    if (images.length > 1)
      'images': [for (final image in images) image.toJson()],
  });

  Future<void> interruptSession(String sessionId) =>
      _post('/api/v2/sessions/$sessionId/interrupt', const {});

  Future<HistoryResult> history({bool refresh = false}) async {
    final threads = <StoredThread>[];
    String version = '';
    while (true) {
      final data = await _signedPost('/api/v2/history/list', {
        'offset': threads.length,
        'version': version,
        'refresh': refresh && threads.isEmpty,
      });
      version = data['version'] as String;
      final page = (data['entries'] as List? ?? const [])
          .cast<Map<String, dynamic>>();
      threads.addAll(page.map(StoredThread.fromJson));
      if (data['more'] != true || page.isEmpty) {
        return (
          version: version,
          failed: data['failed'] == true,
          entries: threads,
        );
      }
    }
  }

  Future<String> resumeThread(String id) async {
    final data = await _signedPost('/api/v2/history/resume', {'id': id});
    return data['sessionId'] as String;
  }

  Future<EarlierTurns> earlierTurns(String session, String cursor) async {
    final data = await _signedPost('/api/v2/sessions/$session/earlier', {
      'cursor': cursor,
    });
    final events = (data['events'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(BridgeEvent.fromJson)
        .toList();
    return (events: events, cursor: data['cursor'] as String);
  }

  Future<void> saveWeeklyReserve(int percent) async {
    await _signedPost('/api/v2/settings/weekly-reserve', {'percent': percent});
  }

  Future<ArchivePolicy> archivePolicy({
    ArchiveMode? mode,
    int? days,
    bool run = false,
  }) async {
    final data = await _signedPost('/api/v2/settings/archive-days', {
      'mode': ?mode?.name,
      'days': ?days,
      if (run) 'run': true,
    });
    final current = data['mode'] as String?;
    if (current == null) {
      throw const BridgeApiException('Réglage d’archivage indisponible.');
    }
    return (
      mode: ArchiveMode.values.byName(current),
      days: data['delay'] as int,
      count: data['count'] as int,
    );
  }

  Future<List<String>> projectRoots([List<String>? roots]) async {
    final data = await _signedPost('/api/v2/projects/roots', {'roots': ?roots});
    return (data['roots'] as List).cast<String>();
  }

  Future<ProjectScan> scanProjects() async {
    final data = await _signedPost('/api/v2/projects/scan', const {});
    return (
      projects: HostFolder.parse(data['projects']),
      partial: data['partial'] == true,
    );
  }

  Future<FolderListing> browseFolders(String path) async {
    final data = await _signedPost('/api/v2/projects/browse', {'path': path});
    return (
      folders: HostFolder.parse(data['folders']),
      parent: data['parent'] as String,
    );
  }

  Future<String> createSession(String directory, {String name = ''}) async {
    final result = await _signedPost('/api/v2/sessions', {
      'directory': directory,
      'name': name,
    });
    final id = result['sessionId'] as String?;
    if (id == null || id.isEmpty) {
      throw const BridgeApiException(
        'Codex n’a pas renvoyé de conversation valide.',
      );
    }
    return id;
  }

  Future<void> setSessionFavorite(String sessionId, bool favorite) =>
      _post('/api/v2/sessions/$sessionId/favorite', {'favorite': favorite});

  Future<void> setSessionArchived(
    String sessionId,
    bool archived, {
    bool removeFavorite = false,
  }) => _post('/api/v2/sessions/$sessionId/archive', {
    'archived': archived,
    if (removeFavorite) 'removeFavorite': true,
  });

  Future<String> openTerminal(String sessionId, int cols, int rows) async {
    final result = await _signedPost('/api/v2/sessions/$sessionId/terminals', {
      'cols': cols,
      'rows': rows,
    });
    final id = result['terminalId'] as String?;
    if (id == null || id.isEmpty) {
      throw const BridgeApiException('Terminal indisponible.');
    }
    return id;
  }

  Future<void> terminalInput(
    String sessionId,
    String terminalId,
    Map<String, Object?> input,
  ) => _post('/api/v2/sessions/$sessionId/terminals/$terminalId/input', input);

  Future<void> closeTerminal(String sessionId, String terminalId) => _post(
    '/api/v2/sessions/$sessionId/terminals/$terminalId/close',
    const {},
  );

  Stream<Map<String, Object?>> terminalEvents(
    String sessionId,
    String terminalId,
    int since,
  ) async* {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(
        Uri.parse(
          '$_baseUrl/api/v2/sessions/$sessionId/terminals/$terminalId/events?since=$since',
        ),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${project.token}',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      if (response.statusCode != HttpStatus.ok) {
        final body = await utf8.decoder.bind(response).join();
        throw BridgeApiException(_errorMessage(body, response.statusCode));
      }
      yield const {'connected': true};
      await for (final line
          in response.transform(utf8.decoder).transform(const LineSplitter())) {
        if (line.startsWith('data:')) {
          yield decodeJsonObject(line.substring(5).trim());
        }
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<void> closeSession(String sessionId) =>
      _post('/api/v2/sessions/$sessionId/close', const {});

  Future<String> renameSession(String sessionId, String name) async {
    final response = await _signedPost('/api/v2/sessions/$sessionId/name', {
      'name': name,
    });
    return response['name'] as String? ?? name;
  }

  Future<CodexUpdateStatus> updateCodex({bool? automatic}) async =>
      CodexUpdateStatus.fromJson(
        await _signedPost('/api/v2/settings/codex-updates', {
          if (automatic == null) 'updateNow': true else 'automatic': automatic,
        }),
      );

  Future<BrokerSleepSettings> setPreventSleep(bool enabled) async {
    final response = await _signedPost('/api/v2/settings/sleep', {
      'enabled': enabled,
    });
    return BrokerSleepSettings.fromJson(response);
  }

  Future<BrokerSleepSettings> setSilentMode(bool enabled) async {
    final response = await _signedPost('/api/v2/settings/silent', {
      'enabled': enabled,
    });
    return BrokerSleepSettings.fromJson(response);
  }

  Future<BrokerSleepSettings> setPhoneNotifications(bool enabled) async {
    final response = await _signedPost('/api/v2/settings/notifications', {
      'enabled': enabled,
    });
    return BrokerSleepSettings.fromJson(response);
  }

  Future<void> registerPushToken(String token) =>
      _post('/api/v2/push/devices', {
        'token': token,
        'platform': 'android',
        'deviceId': project.wireGuardPublicKey,
      });

  Future<void> unregisterPushToken(String token) => _post(
    '/api/v2/push/devices/remove',
    {'token': token, 'platform': 'android'},
  );

  Future<String> restartBackend() async {
    final response = await _signedPost('/api/v2/restart', const {});
    return response['previousInstanceId'] as String? ?? '';
  }

  Future<void> resolveSessionApproval(
    String sessionId,
    String approvalId, {
    String? decision,
    Map<String, List<String>>? answers,
    Map<String, Object?>? permissions,
    String scope = 'turn',
  }) => _post('/api/v2/sessions/$sessionId/approvals/$approvalId', {
    'decision': ?decision,
    'answers': ?answers,
    'permissions': ?permissions,
    'scope': scope,
    'biometricVerified': true,
  });

  Future<void> interrupt() => _post('/api/v1/interrupt', const {});

  Future<void> resolveApproval(
    String approvalId, {
    String? decision,
    Map<String, List<String>>? answers,
    Map<String, Object?>? permissions,
    String scope = 'turn',
  }) => _post('/api/v1/approvals/$approvalId', {
    'decision': ?decision,
    'answers': ?answers,
    'permissions': ?permissions,
    'scope': scope,
    'biometricVerified': true,
  });

  Future<void> _post(String path, Map<String, Object?> payload) async {
    await _signedPost(path, payload);
  }

  Future<Map<String, Object?>> _signedPost(
    String path,
    Map<String, Object?> payload,
  ) => _signedRequest(path, payload, (response) async {
    final body = await utf8.decoder.bind(response).join();
    if (body.trim().isEmpty) return <String, Object?>{};
    return decodeJsonObject(body);
  });

  Future<T> _signedRequest<T>(
    String path,
    Map<String, Object?> payload,
    Future<T> Function(HttpClientResponse) read,
  ) async {
    final body = utf8.encode(jsonEncode(payload));
    final timestamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final nonce = _secureNonce();
    final bodyHash = sha256.convert(body).toString();
    final canonical = '$timestamp\n$nonce\nPOST\n$path\n$bodyHash';
    final signature = Hmac(
      sha256,
      utf8.encode(project.token),
    ).convert(utf8.encode(canonical)).toString();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.postUrl(Uri.parse('$_baseUrl$path'));
      request.headers
        ..contentType = ContentType.json
        ..set(HttpHeaders.authorizationHeader, 'Bearer ${project.token}')
        ..set('X-Codex-Timestamp', timestamp.toString())
        ..set('X-Codex-Nonce', nonce)
        ..set('X-Codex-Signature', signature);
      request.add(body);
      final response = await request.close().timeout(
        const Duration(seconds: 40),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final responseBody = await utf8.decoder.bind(response).join();
        throw BridgeApiException(
          _errorMessage(responseBody, response.statusCode),
        );
      }
      return await read(response);
    } finally {
      client.close(force: true);
    }
  }

  static String _secureNonce() {
    final random = Random.secure();
    return List<int>.generate(
      18,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _errorMessage(String body, int status) {
    try {
      final decoded = decodeJsonObject(body);
      return decoded['error'] as String? ?? 'Erreur HTTP $status';
    } on Object {
      return 'Erreur HTTP $status';
    }
  }
}
