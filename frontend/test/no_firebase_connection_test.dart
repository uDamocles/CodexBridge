import 'dart:convert';
import 'dart:io';

import 'package:codex_bridge/bridge_api.dart';
import 'package:codex_bridge/bridge_controller.dart';
import 'package:codex_bridge/models.dart';
import 'package:codex_bridge/project_store.dart';
import 'package:codex_bridge/push_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryStore extends ProjectStore {
  MemoryStore(this.project);
  final ProjectConfig project;
  @override
  Future<List<ProjectConfig>> load() async => [project];
}

void main() {
  test('authenticated snapshots, SSE and controls work without Firebase', () async {
    expect(firebasePushConfigured, isFalse);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final requests = <String>[];
    final prompts = <Map>[];
    HttpResponse? stream;
    var sequence = 1;
    var controlsReady = false;
    final subscription = server.listen((request) async {
      requests.add(request.uri.path);
      expect(request.headers.value('authorization'), 'Bearer test-token');
      if (request.uri.path == '/api/v2/events') {
        stream = request.response;
        stream!.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        stream!.bufferOutput = false;
        stream!.write(': connected\n\n');
        await stream!.flush();
        return;
      }
      request.response.headers.contentType = ContentType.json;
      if (request.uri.path == '/api/v2/snapshot') {
        request.response.write(
          jsonEncode({
            'instanceId': 'test-instance',
            'lastSequence': sequence,
            'push': {'enabled': false, 'devices': 0},
            'sessions': [
              {
                'sessionId': 'session',
                'projectName': 'Projet',
                'connected': controlsReady,
                'canPrompt': controlsReady,
                'canInterrupt': controlsReady,
                'canApprove': controlsReady,
              },
            ],
            'events': <Object?>[],
          }),
        );
      } else {
        final body = await utf8.decoder.bind(request).join();
        if (request.uri.path.endsWith('/prompts')) {
          prompts.add(jsonDecode(body) as Map);
        }
        request.response.write('{}');
      }
      await request.response.close();
    });
    final config = ProjectConfig(
      id: 'bridge',
      name: 'Bridge',
      baseUrl: 'http://127.0.0.1:${server.port}',
      token: 'test-token',
    );
    final controller = BridgeController(MemoryStore(config));
    var controlsNotified = false;
    controller.addListener(() {
      if (controller.runtime('bridge::session')?.canPrompt == true) {
        controlsNotified = true;
      }
    });
    try {
      await controller.load();
      await waitFor(
        () => stream != null && controller.conversations.isNotEmpty,
      );
      expect(controller.connectionOnline('bridge'), isTrue);
      expect(controller.pushStatus('bridge')?.enabled, isFalse);
      expect(controller.conversations.single.canPrompt, isFalse);
      controlsReady = true;
      sequence = 2;
      stream!.write(
        'data: ${jsonEncode({'sequence': 2, 'sessionId': 'session', 'kind': 'connection', 'text': 'connected=true', 'at': DateTime.now().toUtc().toIso8601String()})}\n\n',
      );
      await stream!.flush();
      await waitFor(() => controlsNotified);
      expect(controller.conversations.single.canPrompt, isTrue);
      sequence = 3;
      stream!.write(
        'data: ${jsonEncode({'sequence': 3, 'sessionId': 'session', 'kind': 'message_delta', 'text': 'Réponse en direct', 'at': DateTime.now().toUtc().toIso8601String()})}\n\n',
      );
      await stream!.flush();
      await waitFor(
        () => controller.conversations.single.latestText == 'Réponse en direct',
      );
      Future<void> event(String kind, String turnId) async {
        sequence++;
        stream!.write(
          'data: ${jsonEncode({'sequence': sequence, 'sessionId': 'session', 'kind': kind, 'turnId': turnId, 'at': DateTime.now().toUtc().toIso8601String()})}\n\n',
        );
        await stream!.flush();
        await waitFor(
          () => controller.conversations.single.lastSequence == sequence,
        );
      }

      final runtime = controller.conversations.single;
      for (final enabled in [false, true]) {
        sequence++;
        stream!.write(
          'data: ${jsonEncode({
            'sequence': sequence,
            'kind': 'notification_settings',
            'data': {'phoneNotifications': enabled},
          })}\n\n',
        );
        await stream!.flush();
        await waitFor(
          () =>
              controller.sleepSettings('bridge')?.phoneNotifications == enabled,
        );
        expect(
          runtime.events.any((e) => e.kind == 'notification_settings'),
          isFalse,
        );
      }
      await event('turn_started', 'new');
      expect(runtime.turnStartedAt, isNotNull);
      await event('item', 'old');
      expect(runtime.turnId, 'new');
      await event('turn_completed', 'new');
      await event('item', 'old');
      expect(runtime.turnInProgress, isFalse);
      expect(runtime.turnStartedAt, isNull);
      expect(runtime.turnId, 'new');
      final images = [
        for (final data in ['AQ==', 'Ag=='])
          PromptImage(
            bytes: base64Decode(data),
            name: 'image.png',
            mimeType: 'image/png',
          ),
      ];
      await controller.sendPrompt('bridge::session', '', images: images);
      expect(prompts.single['images'], [
        {'data': 'AQ=='},
        {'data': 'Ag=='},
      ]);
      expect(prompts.single.containsKey('image'), isFalse);
      await controller.sendPrompt(
        'bridge::session',
        '',
        images: [images.first],
      );
      expect(prompts.last['image'], {'data': 'AQ=='});
      await controller.sendPrompt('bridge::session', 'Continuer');
      await controller.interrupt('bridge::session');
      await BridgeApi(
        config,
      ).resolveSessionApproval('session', 'approval', decision: 'accept');
      expect(requests, contains('/api/v2/sessions/session/prompts'));
      expect(requests, contains('/api/v2/sessions/session/interrupt'));
      expect(requests.any((path) => path.contains('approval')), isTrue);
      expect(requests.any((path) => path.contains('push')), isFalse);
    } finally {
      controller.dispose();
      await stream?.close();
      await subscription.cancel();
      await server.close(force: true);
    }
  });
}

Future<void> waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('Le flux direct ne répond pas.');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
