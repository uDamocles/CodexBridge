import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/services.dart';
import 'package:wireguard_bridge/wireguard_bridge.dart';

import 'bridge_api.dart';
import 'models.dart';

const alertsChannelId = 'codex_bridge_alerts';
const planChannelId = 'codex_bridge_plan';
const _lifecycleChannel = MethodChannel('dev.codexbridge/lifecycle');

const _firebaseApiKey = String.fromEnvironment('CODEX_BRIDGE_FIREBASE_API_KEY');
const _firebaseAppId = String.fromEnvironment('CODEX_BRIDGE_FIREBASE_APP_ID');
const _firebaseSenderId = String.fromEnvironment(
  'CODEX_BRIDGE_FIREBASE_SENDER_ID',
);
const _firebaseProjectId = String.fromEnvironment(
  'CODEX_BRIDGE_FIREBASE_PROJECT_ID',
);

bool get firebasePushConfigured =>
    _firebaseApiKey.isNotEmpty &&
    _firebaseAppId.isNotEmpty &&
    _firebaseSenderId.isNotEmpty &&
    _firebaseProjectId.isNotEmpty;

FirebaseOptions get _firebaseOptions => const FirebaseOptions(
  apiKey: _firebaseApiKey,
  appId: _firebaseAppId,
  messagingSenderId: _firebaseSenderId,
  projectId: _firebaseProjectId,
);

int stableNotificationId(String kind, String sessionId, [String suffix = '']) {
  var hash = 0x811c9dc5;
  final source = suffix.isEmpty
      ? '$kind:$sessionId'
      : '$kind:$sessionId:$suffix';
  for (final codeUnit in source.codeUnits) {
    hash ^= codeUnit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash & 0x7fffffff;
}

int completionNotificationId(String projectId, String sessionId) =>
    stableNotificationId('completion', sessionId);

/// Same IDs and filtered payloads as backend/push.go. This path has no Firebase
/// dependency and is driven by the authenticated foreground event stream.
Map<String, String>? foregroundNotificationData(
  BridgeEvent event,
  String name,
) {
  final data = <String, String>{'sessionId': event.sessionId};
  final params = event.data is Map
      ? event.data as Map
      : const <String, Object?>{};
  switch (event.kind) {
    case 'codex_update_failed':
      data.addAll({
        'action': 'show',
        'type': event.kind,
        'notificationId': '${stableNotificationId('codex_update', '')}',
        'title': 'Codex Bridge',
        'body': 'Échec de la mise à jour du serveur Codex. Consultez les préférences.',
      });
    case 'approval':
      final id = params['id']?.toString() ?? '';
      if (id.isEmpty) return null;
      data.addAll({
        'action': 'show',
        'type': 'approval_requested',
        'notificationId':
            '${stableNotificationId('approval', event.sessionId, id)}',
        'title': '$name demande votre attention',
        'body': 'Ouvrez Codex Bridge pour examiner la demande.',
      });
    case 'approval_resolved':
      if (event.text.isEmpty) return null;
      data.addAll({
        'action': 'cancel',
        'type': 'approval_resolved',
        'notificationId':
            '${stableNotificationId('approval', event.sessionId, event.text)}',
      });
    case 'turn_started':
      data.addAll({'action': 'cancel_turn', 'type': 'turn_started'});
    case 'turn_completed':
      final ready = event.planId.isNotEmpty;
      data.addAll({
        'action': 'show',
        'type': ready ? 'plan_ready' : 'turn_completed',
        'notificationId':
            '${stableNotificationId('completion', event.sessionId)}',
        'title': ready ? '$name · plan à valider' : '$name a terminé',
        'body': ready
            ? 'Consultez le plan proposé avant de lancer sa mise en œuvre.'
            : 'La tâche Codex est terminée. Ouvrez l’application pour le résultat.',
      });
    default:
      if (event.method != 'turn/plan/updated') return null;
      final rawPlan = params['plan'];
      final steps = rawPlan is List
          ? rawPlan.whereType<Map>().toList()
          : <Map>[];
      final current = steps.where(
        (step) => const ['in_progress', 'inProgress'].contains(step['status']),
      );
      final step = current.isEmpty
          ? ''
          : current.first['step']?.toString().trim() ?? '';
      final completed = steps
          .where((step) => step['status'] == 'completed')
          .length;
      data.addAll({
        'action': step.isEmpty ? 'cancel' : 'show',
        'type': 'plan_step_changed',
        'notificationId': '${stableNotificationId('plan', event.sessionId)}',
        'title': '$name · plan en cours',
        'body': 'Étape ${completed + 1}/${steps.length} · $step',
      });
  }
  return data;
}

Future<void> dismissCompletionNotification(
  String projectId,
  String sessionId,
) => FlutterLocalNotificationsPlugin().cancel(
  id: completionNotificationId(projectId, sessionId),
);

@pragma('vm:entry-point')
Future<void> firebasePushBackgroundHandler(RemoteMessage message) async {
  if (!firebasePushConfigured) return;
  await _ensureFirebaseInitialized();
  await _initializeLocalNotifications();
  await _applyRemoteMessage(message);
}

Future<void> _ensureFirebaseInitialized() async {
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(options: _firebaseOptions);
  }
}

Future<void> _initializeLocalNotifications() async {
  final notifications = FlutterLocalNotificationsPlugin();
  await notifications.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('ic_notification'),
      iOS: DarwinInitializationSettings(),
      macOS: DarwinInitializationSettings(requestBadgePermission: false),
    ),
  );
  final android = notifications
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  await android?.createNotificationChannel(
    const AndroidNotificationChannel(
      alertsChannelId,
      'Alertes Codex',
      description: 'Demandes d’autorisation et tâches terminées.',
      importance: Importance.high,
    ),
  );
  await android?.createNotificationChannel(
    const AndroidNotificationChannel(
      planChannelId,
      'Progression Codex',
      description: 'Étape actuelle du plan, sans détail du raisonnement.',
      importance: Importance.low,
      playSound: false,
    ),
  );
}

Future<void> _applyRemoteMessage(RemoteMessage message) async {
  await _applyNotificationData(
    message.data.map((key, value) => MapEntry(key, value.toString())),
  );
}

Future<void> _applyNotificationData(
  Map<String, String> data, {
  bool silent = false,
}) async {
  final action = data['action'] ?? '';
  final type = data['type'] ?? '';
  final sessionId = data['sessionId'] ?? '';
  final notifications = FlutterLocalNotificationsPlugin();
  if (action == 'cancel') {
    final id = int.tryParse(data['notificationId'] ?? '');
    if (id != null) await notifications.cancel(id: id);
    return;
  }
  if (action == 'cancel_turn' && sessionId.isNotEmpty) {
    await notifications.cancel(
      id: stableNotificationId('completion', sessionId),
    );
    await notifications.cancel(id: stableNotificationId('plan', sessionId));
    return;
  }
  if (action != 'show') return;
  final id = int.tryParse(data['notificationId'] ?? '');
  final title = data['title']?.trim() ?? '';
  final body = data['body']?.trim() ?? '';
  if (id == null || title.isEmpty || body.isEmpty) return;
  final plan = type == 'plan_step_changed';
  if ((type == 'turn_completed' || type == 'plan_ready') &&
      sessionId.isNotEmpty) {
    await notifications.cancel(id: stableNotificationId('plan', sessionId));
  }
  await notifications.show(
    id: id,
    title: title,
    body: body,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        plan ? planChannelId : alertsChannelId,
        plan ? 'Progression Codex' : 'Alertes Codex',
        channelDescription: plan
            ? 'Étape actuelle du plan, sans détail du raisonnement.'
            : 'Demandes d’autorisation et tâches terminées.',
        importance: plan ? Importance.low : Importance.high,
        priority: plan ? Priority.low : Priority.high,
        icon: 'ic_notification',
        onlyAlertOnce: true,
        playSound: !plan,
        silent: plan,
      ),
      iOS: DarwinNotificationDetails(presentAlert: true, presentSound: !plan),
      macOS: DarwinNotificationDetails(
        presentAlert: !plan,
        presentBanner: !plan,
        presentList: true,
        presentSound: !plan && !silent,
      ),
    ),
    payload: jsonEncode(data),
  );
}

class PushNotifications {
  PushNotifications._();

  static final PushNotifications instance = PushNotifications._();

  final Map<String, ProjectConfig> _projects = {};
  final Set<String> _registeredProjects = {};
  final Map<String, String> _registrationErrors = {};
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _messageSubscription;
  bool _initialized = false;
  bool _available = false;
  bool _foreground = true;
  Future<void>? _localInitialization;
  Future<void> _foregroundQueue = Future.value();
  String? _initializationError;

  bool get available => _available;
  String? errorFor(String projectId) =>
      _initializationError ?? _registrationErrors[projectId];

  void setForeground(bool foreground) => _foreground = foreground;

  Future<void> _initializeLocal() => _localInitialization ??= () async {
    await _initializeLocalNotifications();
    await FlutterLocalNotificationsPlugin()
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.requestNotificationsPermission();
  }();

  bool get _handlesLiveAlerts =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.macOS;

  final macPermission = ValueNotifier<bool?>(null);
  bool _macRequested = false;

  // Defer the OS prompt until at least one connected bridge enables alerts.
  void configureMacAlerts(bool enabled) {
    if (!_initialized ||
        !enabled ||
        _macRequested ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.macOS) {
      return;
    }
    _macRequested = true;
    unawaited(refreshMacPermission());
  }

  Future<void> refreshMacPermission() async {
    if (!_macRequested) return;
    try {
      await _initializeLocal();
      final mac = FlutterLocalNotificationsPlugin()
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >();
      macPermission.value = (await mac?.checkPermissions())?.isEnabled;
    } on Object catch (error) {
      macPermission.value = false;
      debugPrint('Local notifications unavailable: $error');
    }
  }

  Future<void> handleForegroundEvent(
    ProjectConfig project,
    BridgeEvent event,
    String conversationName, {
    bool silent = false,
  }) {
    if (!_initialized ||
        kIsWeb ||
        !_handlesLiveAlerts ||
        !_foreground ||
        event.replayed) {
      return Future.value();
    }
    final data = foregroundNotificationData(event, conversationName);
    if (data == null) return Future.value();
    _foregroundQueue = _foregroundQueue.then((_) async {
      try {
        await _initializeLocal();
        if (_foreground) await _applyNotificationData(data, silent: silent);
      } on Object catch (error) {
        // Notification permissions or plugin failures never stop the live feed.
        debugPrint('Local notification unavailable: $error');
      }
    });
    return _foregroundQueue;
  }

  Future<void> initialize() async {
    if (_initialized || kIsWeb || !_handlesLiveAlerts) return;
    _initialized = true;
    if (defaultTargetPlatform == TargetPlatform.macOS) return;
    try {
      await _initializeLocal();
    } on Object catch (error) {
      debugPrint('Local notification initialization failed: $error');
    }
    try {
      if (!firebasePushConfigured) return;
      await _ensureFirebaseInitialized().timeout(const Duration(seconds: 8));
      FirebaseMessaging.onBackgroundMessage(firebasePushBackgroundHandler);
      await FirebaseMessaging.instance.setAutoInitEnabled(true);
      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      _messageSubscription = FirebaseMessaging.onMessage.listen((message) {
        // Foreground events arrive through the live feed. Using that single
        // source avoids duplicate sounds when FCM delivers the same event.
        if (!_foreground) unawaited(_applyRemoteMessage(message));
      });
      _tokenSubscription = FirebaseMessaging.instance.onTokenRefresh.listen(
        (token) => unawaited(_registerTokenForProjects(token)),
      );
      _initializationError = null;
      _available = true;
      for (final project in _projects.values.toList()) {
        unawaited(register(project));
      }
    } on Object catch (error, stackTrace) {
      _initializationError = _pushErrorMessage(error);
      debugPrint('Firebase push initialization failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      rethrow;
    }
  }

  Future<void> register(ProjectConfig project) async {
    _projects[project.id] = project;
    if (!_available ||
        !project.enabled ||
        _registeredProjects.contains(project.id)) {
      return;
    }
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null || token.isEmpty) {
        throw StateError('Firebase n’a fourni aucun jeton FCM.');
      }
      await BridgeApi(project).registerPushToken(token);
      _registrationErrors.remove(project.id);
      _registeredProjects.add(project.id);
    } on Object catch (error, stackTrace) {
      _registrationErrors[project.id] = _pushErrorMessage(error);
      _registeredProjects.remove(project.id);
      debugPrint('Firebase push registration failed: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  Future<void> forget(ProjectConfig project) async {
    _projects.remove(project.id);
    _registeredProjects.remove(project.id);
    _registrationErrors.remove(project.id);
    if (!_available) return;
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null || token.isEmpty) return;
      await BridgeApi(project).unregisterPushToken(token);
    } on Object {
      // The configuration may be removed while its machine is unreachable.
      // Invalid FCM tokens are also pruned by the backend on its next send.
    }
  }

  Future<void> _registerTokenForProjects(String token) async {
    for (final project in _projects.values.where((item) => item.enabled)) {
      try {
        await BridgeApi(project).registerPushToken(token);
        _registrationErrors.remove(project.id);
        _registeredProjects.add(project.id);
      } on Object catch (error, stackTrace) {
        _registrationErrors[project.id] = _pushErrorMessage(error);
        _registeredProjects.remove(project.id);
        debugPrint('Firebase push token refresh failed: $error');
        debugPrintStack(stackTrace: stackTrace);
      }
    }
  }

  Future<void> dispose() async {
    await _tokenSubscription?.cancel();
    await _messageSubscription?.cancel();
  }
}

String _pushErrorMessage(Object error) {
  final String message;
  if (error is FirebaseException) {
    message = [
      error.code.trim(),
      if (error.message?.trim().isNotEmpty == true) error.message!.trim(),
    ].join(' · ');
  } else if (error is BridgeApiException) {
    message = error.message.trim();
  } else {
    message = error.toString().trim();
  }
  final normalized = message.replaceAll(RegExp(r'\s+'), ' ');
  return normalized.length <= 240 ? normalized : normalized.substring(0, 240);
}

Future<void> shutdownFrontend() async {
  if (!Platform.isAndroid) {
    await SystemNavigator.pop(animated: true);
    return;
  }
  try {
    await const WireGuardBridge().disconnect();
  } on PlatformException {
    // The tunnel may already be stopped while the application is backgrounded.
  }
  await FlutterLocalNotificationsPlugin().cancelAll();
  await _lifecycleChannel.invokeMethod<void>('finishAndRemoveTask');
}
