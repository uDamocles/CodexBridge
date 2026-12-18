import 'package:codex_bridge/models.dart';
import 'package:codex_bridge/push_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

BridgeEvent event(
  String kind, {
  Map<String, Object?>? data,
  String text = '',
  String method = '',
}) => BridgeEvent(
  sequence: 10,
  sessionId: 'session',
  at: DateTime.utc(2026),
  kind: kind,
  data: data,
  text: text,
  method: method,
);

void main() {
  test('server update failure alerts without a session or CLI output', () {
    final notice = foregroundNotificationData(
      BridgeEvent.fromJson({
        'kind': 'codex_update_failed',
        'text': 'private error',
      }),
      'Codex Bridge',
    )!;
    expect(notice['action'], 'show');
    expect(
      notice['notificationId'],
      '${stableNotificationId("codex_update", "")}',
    );
    expect(notice.toString(), isNot(contains('private error')));
    expect(foregroundNotificationData(event('codex_update'), 'Bridge'), isNull);
  });

  test('plan review replaces completion without disclosing its content', () {
    final notice = foregroundNotificationData(
      BridgeEvent.fromJson({
        'kind': 'turn_completed',
        'sessionId': 'session',
        'planId': 'p',
        'text': 'private proposal',
      }),
      'Project',
    )!;
    expect(notice['type'], 'plan_ready');
    expect(
      notice['notificationId'],
      foregroundNotificationData(
        event('turn_completed'),
        'Project',
      )!['notificationId'],
    );
    expect(notice.toString(), isNot(contains('private proposal')));
  });
  testWidgets(
    'macOS uses local banners without Firebase and respects silent mode',
    (tester) async {
      MacOSFlutterLocalNotificationsPlugin.registerWith();
      const channel = MethodChannel(
        'dexterous.com/flutter/local_notifications',
      );
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        if (call.method == 'checkPermissions') return {'isEnabled': true};
        if (call.method == 'initialize') return true;
        return null;
      });
      final alerts = PushNotifications.instance;
      await alerts.initialize();
      alerts.configureMacAlerts(false);
      expect(calls, isEmpty);
      alerts.configureMacAlerts(true);
      await tester.pump();
      expect(alerts.macPermission.value, isTrue);
      const project = ProjectConfig(
        id: 'local',
        name: 'Bridge',
        baseUrl: 'http://127.0.0.1:8786',
        token: '',
        enabled: true,
      );
      await alerts.handleForegroundEvent(
        project,
        event('approval', data: {'id': 'q'}),
        'Demo',
        silent: true,
      );
      await alerts.handleForegroundEvent(
        project,
        event('turn_completed'),
        'Demo',
      );
      final shown = calls
          .where((c) => c.method == 'show')
          .map((c) => c.arguments['platformSpecifics'] as Map)
          .toList();
      expect(shown, hasLength(2));
      expect(shown.first['presentBanner'], true);
      expect(shown.first['presentSound'], false);
      expect(shown.last['presentSound'], true);
      expect(alerts.available, isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  test(
    'foreground notifications work with no Firebase compile configuration',
    () {
      expect(firebasePushConfigured, isFalse);
      final approval = foregroundNotificationData(
        event('approval', data: {'id': 'request'}),
        'Projet',
      );
      final resolved = foregroundNotificationData(
        event('approval_resolved', text: 'request'),
        'Projet',
      );
      expect(approval?['action'], 'show');
      expect(resolved?['action'], 'cancel');
      expect(approval?['notificationId'], resolved?['notificationId']);
      expect(approval?['title'], 'Projet demande votre attention');
      expect(foregroundNotificationData(event('approval'), 'Projet'), isNull);
      expect(
        foregroundNotificationData(
          event('message_delta', text: 'Private reasoning'),
          'Projet',
        ),
        isNull,
      );
    },
  );

  test('completion replaces the plan and the next turn cancels stale notifications', () {
    final completion = foregroundNotificationData(
      event('turn_completed'),
      'Projet',
    );
    expect(
      completion?['notificationId'],
      '${stableNotificationId('completion', 'session')}',
    );
    expect(completion?['type'], 'turn_completed');
    expect(
      foregroundNotificationData(event('turn_started'), 'Projet')?['action'],
      'cancel_turn',
    );
  });

  test(
    'only the current plan step is displayed, then removed when completed',
    () {
      final data = foregroundNotificationData(
        event(
          'event',
          method: 'turn/plan/updated',
          data: {
            'plan': [
              {'step': 'Analyse', 'status': 'completed'},
              {'step': 'Vérification', 'status': 'in_progress'},
            ],
          },
        ),
        'Projet',
      );
      expect(data?['body'], 'Étape 2/2 · Vérification');
      expect(
        data?['notificationId'],
        '${stableNotificationId('plan', 'session')}',
      );
      expect(
        foregroundNotificationData(
          event(
            'event',
            method: 'turn/plan/updated',
            data: {
              'plan': [
                {'step': 'Analyse', 'status': 'completed'},
              ],
            },
          ),
          'Projet',
        )?['action'],
        'cancel',
      );
    },
  );
}
