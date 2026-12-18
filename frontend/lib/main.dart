import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'dev_relaunch.dart';
import 'push_notifications.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Local installs can hand off drafts without shipping this in public builds.
  const localRelaunch = bool.fromEnvironment('CODEX_BRIDGE_LOCAL_RELAUNCH');
  if ((kDebugMode || localRelaunch) && !kIsWeb) {
    await DevRelaunch.start(
      WidgetsBinding.instance.waitUntilFirstFrameRasterized,
    );
  }
  runApp(const CodexBridgeApp());
  unawaited(_initializeServices());
}

Future<void> _initializeServices() async {
  try {
    await PushNotifications.instance.initialize();
  } on Object catch (error, stackTrace) {
    // The foreground WireGuard connection remains usable without Firebase.
    debugPrint('Push notification initialization failed: $error');
    debugPrintStack(stackTrace: stackTrace);
  }
}
