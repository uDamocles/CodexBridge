import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:wireguard_bridge/wireguard_bridge.dart';

import 'bridge_api.dart';
import 'terminal_connection.dart';
import 'models.dart';
import 'project_store.dart';
import 'push_notifications.dart';

/// Latest public status heading for one turn, even when its first deltas
/// have already rolled out of the bounded conversation history.
class ActivityHeading {
  String turn = '';
  String title = '';
  String? compactingItem;
  String _part = '';
  String _buffer = '';

  ActivityHeading copy() => ActivityHeading()
    ..turn = turn
    ..title = title
    ..compactingItem = compactingItem
    .._part = _part
    .._buffer = _buffer;

  void accept(BridgeEvent event) {
    if (event.kind == 'turn_started' ||
        event.kind == 'turn_completed' ||
        (event.turnId.isNotEmpty && event.turnId != turn)) {
      turn = event.turnId;
      compactingItem = null;
      title = _part = _buffer = '';
    }
    final data = event.data;
    final params = data is Map ? data : const {};
    if (event.method == 'item/reasoning/summaryTextDelta') {
      final part = '${event.itemId}:${params['summaryIndex'] ?? 0}';
      if (_part != part) {
        _part = part;
        _buffer = '';
      }
      if (_buffer.length >= 512) return;
      final delta = params['delta'] as String? ?? event.text;
      _buffer += delta.length > 512 ? delta.substring(0, 512) : delta;
      _read(_buffer);
    } else {
      final item = params['item'];
      if (item is! Map) return;
      if (item['type'] == 'contextCompaction') {
        final id = item['id'] as String? ?? event.itemId;
        if (event.method == 'item/started') {
          compactingItem = id;
          title = _part = _buffer = '';
        } else if (event.method == 'item/completed' && compactingItem == id) {
          compactingItem = null;
        }
        return;
      }
      if (item['type'] != 'reasoning') return;
      final summary = item['summary'];
      if (summary is List) {
        for (final part in summary) {
          final text = part is Map ? part['text'] : part;
          if (text is String) _read(text);
        }
      }
    }
  }

  void _read(String text) {
    final first = text
        .trim()
        .split('\n')
        .first
        .replaceAll(RegExp(r'^#{1,6}\s+'), '')
        .replaceAll(RegExp(r'[*_`]'), '')
        .trim();
    if (first.isNotEmpty) title = first;
  }
}

enum TurnOutcome { completed, failed, interrupted }

class ProjectRuntime {
  ProjectRuntime({
    required this.runtimeId,
    required this.connectionId,
    required this.config,
    required this.projectName,
    this.projectDirectory = '',
    this.sessionId = '',
    this.customName = '',
    this.turnStartedAt,
    this.model = '',
    this.reasoningEffort = '',
    this.source = 'intellij',
    this.archived = false,
    this.favorite = false,
    this.canOpenTerminal = false,
    this.canPrompt = true,
    this.canInterrupt = true,
    this.canApprove = true,
  });

  final String runtimeId;
  final String connectionId;
  ProjectConfig config;
  String projectName;
  String projectDirectory;
  String sessionId;
  String customName;
  DateTime? turnStartedAt;
  String model;
  String reasoningEffort;
  String source;
  bool canPrompt;
  bool canInterrupt;
  bool canApprove;
  bool archived;
  bool favorite;
  bool canOpenTerminal;
  String collaborationMode = '';
  String planId = '';
  String implementationTurn = '';
  bool get supportsModes =>
      canOpenTerminal &&
      !archived &&
      (collaborationMode == 'default' || collaborationMode == 'plan');
  bool get planning => collaborationMode == 'plan';
  bool get canChangeMode =>
      supportsModes &&
      connected &&
      canPrompt &&
      !turnInProgress &&
      approvals.isEmpty;
  bool get implementing =>
      turnInProgress &&
      implementationTurn.isNotEmpty &&
      implementationTurn == turnId;
  bool connected = false;
  bool turnInProgress = false;
  bool loading = true;
  int lastSequence = 0;
  String threadId = '';
  int _usageSequence = -1;
  ContextTokenUsage? _usage;
  ContextTokenUsage? get contextUsage {
    final usage = _usage;
    if (usage == null || threadId.isEmpty || usage.threadId.isEmpty) {
      return usage;
    }
    return usage.threadId == threadId ? usage : null;
  }

  String turnId = '';
  String? error;
  DateTime lastActivity = DateTime.fromMillisecondsSinceEpoch(0);
  int conversationNumber = 1;
  List<Approval> approvals = const [];
  final List<BridgeEvent> events = [];
  final earlierHeading = ActivityHeading();
  // The list remembers promotions independently of notification dismissal.
  // Never retain message contents just to order the cards.
  DateTime? _lastAlertAt;
  int _lastAlertSequence = 0;

  void _recordAlert(DateTime at, {int sequence = 0}) {
    if (archived) return;
    final previous = _lastAlertAt;
    if (previous != null &&
        (at.isBefore(previous) ||
            (at.isAtSameMomentAs(previous) &&
                sequence <= _lastAlertSequence))) {
      return;
    }
    _lastAlertAt = at;
    _lastAlertSequence = sequence;
  }

  String get projectLabel =>
      projectDirectory
          .split(RegExp(r'[/\\]'))
          .where((part) => part.isNotEmpty)
          .lastOrNull ??
      projectName;

  bool indexedOnly = false;
  bool get live =>
      connected || (turnInProgress && !indexedOnly && canInterrupt);
  bool get canResumeOnSend => archived && source == 'console';

  bool get isWaitingForConversation => sessionId.isEmpty;
  String get dashboardName =>
      customName.trim().isEmpty ? projectName : customName.trim();
  String get displayName {
    if (customName.trim().isNotEmpty) return customName.trim();
    return isWaitingForConversation
        ? projectName
        : '$projectName · Conversation $conversationNumber';
  }

  // A reloaded message, an automatic permission review, or a late tool
  // result is not a completion signal for the current turn.
  TurnOutcome? get turnOutcome {
    if (turnInProgress) return null;
    for (final event in events.reversed) {
      if (event.replayed) continue;
      if (event.kind == 'turn_started') return null;
      if (event.kind != 'turn_completed') continue;
      final data = event.data;
      final turn = data is Map ? data['turn'] : null;
      if (turn is! Map) return null;
      final id = event.turnId.isNotEmpty ? event.turnId : turn['id'];
      if (turnId.isNotEmpty && id != null && id != '' && id != turnId) continue;
      return switch (turn['status']) {
        'completed' => TurnOutcome.completed,
        'failed' => TurnOutcome.failed,
        'interrupted' => TurnOutcome.interrupted,
        _ => null,
      };
    }
    return null;
  }

  String? get lastTurnReply {
    for (final event in events.reversed) {
      if (event.kind == 'turn_started') break;
      if (turnId.isNotEmpty &&
          event.turnId.isNotEmpty &&
          event.turnId != turnId) {
        continue;
      }
      if (event.kind == 'message_delta' &&
          event.method.isEmpty &&
          event.text.trim().isNotEmpty) {
        return event.text;
      }
      final data = event.data;
      final item = data is Map ? data['item'] : null;
      if (item is! Map) continue;
      if (item['type'] == 'userMessage') break;
      if (item['type'] == 'agentMessage' && event.method == 'item/completed') {
        final text = item['text'];
        if (text is String && text.trim().isNotEmpty) return text;
      }
    }
    return null;
  }

  String get latestText {
    for (final event in events.reversed) {
      if (event.kind == 'connection' ||
          event.kind == 'session_metadata' ||
          event.kind == 'approval_resolved') {
        continue;
      }
      if (event.text.trim().isNotEmpty) return event.text.trim();
    }
    if (isWaitingForConversation) {
      return 'En attente d’une conversation Codex';
    }
    if (source == 'console' && connected) {
      return canPrompt
          ? 'Console prête'
          : 'Connexion au contrôle de la console…';
    }
    return connected ? 'Prêt' : 'Conversation déconnectée';
  }
}

class BridgeController extends ChangeNotifier {
  BridgeController(this.store, {WireGuardBridge? wireGuard})
    : wireGuard = wireGuard ?? const WireGuardBridge();

  final ProjectStore store;
  final WireGuardBridge wireGuard;
  final Map<String, ProjectConfig> _connections = {};
  final Map<String, ProjectRuntime> _runtimes = {};
  // Keep the displayed number for the lifetime of a connection, including
  // archive/unarchive and temporary disappearance from snapshots.
  final Map<(String, String), Map<String, int>> _conversationNumbers = {};
  final Map<String, int> _listenerGenerations = {};
  final Map<String, int> _sequences = {};
  final Map<String, String> _instanceIds = {};
  final Map<String, Set<String>> _retiredInstanceIds = {};
  final Map<String, int> _missingSnapshotCounts = {};
  final Map<String, bool> _connectionOnline = {};
  final Map<String, bool> _connectionLoading = {};
  final Map<String, String?> _connectionErrors = {};
  final Map<String, BrokerSleepSettings> _sleepSettings = {};
  final Map<String, CodexUpdateStatus> _codexUpdates = {};
  final Map<String, int> _weeklyReserves = {};
  int? weeklyReserve(String id) => _weeklyReserves[id];
  Future<void> saveWeeklyReserve(String id, int percent) async {
    await _projectApi(id).saveWeeklyReserve(percent);
    if (_disposed) return;
    _weeklyReserves[id] = percent;
    notifyListeners();
  }

  final Map<String, WeeklyLimit> _weeklyLimits = {};
  WeeklyLimit? weeklyLimit(String id) => _weeklyLimits[id];
  CodexUpdateStatus? codexUpdate(String id) => _codexUpdates[id];
  final Map<String, BrokerPushStatus> _pushStatuses = {};
  final Map<String, bool> _canCreateConversations = {};
  bool canCreateConversations(String connectionId) =>
      _canCreateConversations[connectionId] ?? false;

  bool _disposed = false;
  bool _foreground = true;
  bool loaded = false;

  List<ProjectConfig> get connections =>
      _connections.values.toList(growable: false);

  List<ProjectRuntime> get conversations {
    // A proxy and the shared daemon may describe the same Codex thread.
    // Keep its live owner, then its Bridge classification, ahead of the index.
    final unique = <(String, String), ProjectRuntime>{};
    for (final item in _runtimes.values) {
      if (item.sessionId.isEmpty) continue;
      final key = (
        item.connectionId,
        item.threadId.isEmpty ? item.sessionId : item.threadId,
      );
      final previous = unique[key];
      if (previous == null ||
          (!previous.connected && item.connected) ||
          (previous.connected == item.connected &&
              !previous.archived &&
              item.archived) ||
          (previous.connected &&
              item.connected &&
              previous.source == 'console' &&
              item.source != 'console')) {
        unique[key] = item;
      }
    }
    for (final history in _history.values) {
      for (final item in history.values) {
        unique.putIfAbsent((item.connectionId, item.threadId), () => item);
      }
    }
    final values = unique.values.toList(growable: false);
    final pathSeparators = RegExp(r'[/\\]');
    String folderName(ProjectRuntime runtime) =>
        runtime.projectDirectory
            .split(pathSeparators)
            .where((part) => part.isNotEmpty)
            .lastOrNull
            ?.toLowerCase() ??
        '';
    // Only notification events can promote a conversation. Streaming text
    // and command output must not continuously reorder the list.
    values.sort((left, right) {
      // A disconnected favorite still belongs above every ordinary thread.
      final leftPinned = left.favorite && !left.archived;
      final rightPinned = right.favorite && !right.archived;
      if (leftPinned != rightPinned) return leftPinned ? -1 : 1;
      if (left.live != right.live) return left.live ? -1 : 1;
      if (!left.live && left.archived != right.archived) {
        return left.archived ? 1 : -1;
      }
      if (!left.live && !left.archived && !right.archived) {
        final recent = right.lastActivity.compareTo(left.lastActivity);
        if (recent != 0) return recent;
      }
      if (left.favorite != right.favorite) return left.favorite ? -1 : 1;
      final a = left._lastAlertAt;
      final b = right._lastAlertAt;
      if (a != null && b != null) {
        final byAlert = b.compareTo(a);
        if (byAlert != 0) return byAlert;
        final bySequence = right._lastAlertSequence.compareTo(
          left._lastAlertSequence,
        );
        if (bySequence != 0) return bySequence;
      } else if (a != b) {
        return a == null ? 1 : -1;
      }
      if (left.connected != right.connected) return left.connected ? -1 : 1;
      if (left.projectDirectory.isEmpty != right.projectDirectory.isEmpty) {
        return left.projectDirectory.isEmpty ? 1 : -1;
      }
      final byFolder = folderName(left).compareTo(folderName(right));
      if (byFolder != 0) return byFolder;
      final byDirectory = left.projectDirectory.toLowerCase().compareTo(
        right.projectDirectory.toLowerCase(),
      );
      if (byDirectory != 0) return byDirectory;
      final byExactDirectory = left.projectDirectory.compareTo(
        right.projectDirectory,
      );
      if (byExactDirectory != 0) return byExactDirectory;
      final byConnection = left.connectionId.compareTo(right.connectionId);
      if (byConnection != 0) return byConnection;
      final byNumber = left.conversationNumber.compareTo(
        right.conversationNumber,
      );
      return byNumber != 0
          ? byNumber
          : left.runtimeId.compareTo(right.runtimeId);
    });
    return values;
  }

  List<ProjectRuntime> get projects => conversations;

  bool connectionOnline(String id) => _connectionOnline[id] ?? false;
  bool connectionLoading(String id) => _connectionLoading[id] ?? false;
  String? connectionError(String id) => _connectionErrors[id];
  BrokerSleepSettings? sleepSettings(String id) => _sleepSettings[id];
  BrokerPushStatus? pushStatus(String id) => _pushStatuses[id];

  final _history = <String, Map<String, ProjectRuntime>>{};
  final _historyVersion = <String, String>{};
  final _historyRequests = <String, int>{};
  final _loadingIndex = <String, String>{};
  final _historyFailed = <String>{};
  bool historyFailed(String connection) => _historyFailed.contains(connection);

  ProjectRuntime? runtime(String id) {
    final known = _runtimes[id];
    if (known != null) return known;
    for (final index in _history.values) {
      final entry = index[id];
      if (entry != null) return entry;
    }
    return null;
  }

  bool canReopen(ProjectRuntime item) =>
      !item.connected &&
      item.threadId.isNotEmpty &&
      (_history[item.connectionId]?.containsKey(
            _runtimeId(item.connectionId, item.threadId),
          ) ??
          false);

  void _forgetHistory(String id) {
    _historyRequests[id] = (_historyRequests[id] ?? 0) + 1;
    _history.remove(id);
    _loadingIndex.remove(id);
    _historyVersion.remove(id);
    _historyFailed.remove(id);
  }

  void _storeHistory(ProjectConfig config, HistoryResult result) {
    final id = config.id;
    final entries = <String, ProjectRuntime>{};
    for (final thread in result.entries) {
      final key = _runtimeId(id, thread.id);
      entries[key] =
          ProjectRuntime(
              runtimeId: key,
              connectionId: id,
              config: config,
              sessionId: thread.id,
              projectName: thread.project,
              projectDirectory: thread.directory,
              customName: thread.name.isNotEmpty
                  ? thread.name
                  : '${thread.project} · ${thread.id.substring(thread.id.length > 6 ? thread.id.length - 6 : 0)}',
              source: 'console',
              canPrompt: false,
              canInterrupt: false,
              canApprove: false,
            )
            ..threadId = thread.id
            ..indexedOnly = true
            ..archived = thread.archived
            ..favorite = thread.favorite
            ..loading = false
            ..lastActivity = thread.updated;
    }
    _history[id] = entries;
    _historyVersion[id] = result.version;
    if (result.failed) {
      _historyFailed.add(id);
    } else {
      _historyFailed.remove(id);
    }
  }

  @visibleForTesting
  void applyHistoryForTesting(
    ProjectConfig config,
    List<StoredThread> entries,
  ) {
    _storeHistory(config, (
      entries: entries,
      version: 'preview',
      failed: false,
    ));
  }

  Future<void> _syncHistory(
    ProjectConfig config, {
    bool refresh = false,
    String? version,
  }) async {
    final id = config.id;
    if (!refresh &&
        (_loadingIndex[id] == version || _loadingIndex[id] == 'refresh')) {
      return;
    }
    _loadingIndex[id] = refresh ? 'refresh' : version!;
    final ticket = (_historyRequests[id] ?? 0) + 1;
    _historyRequests[id] = ticket;
    try {
      final result = await BridgeApi(config).history(refresh: refresh);
      if (_disposed || _historyRequests[id] != ticket) return;
      _storeHistory(config, result);
    } on Object {
      if (_disposed || _historyRequests[id] != ticket) return;
      _historyFailed.add(id);
    } finally {
      if (_historyRequests[id] == ticket) _loadingIndex.remove(id);
    }
    notifyListeners();
  }

  Future<String> reopen(ProjectRuntime item) async {
    if (!canReopen(item)) return item.runtimeId;
    final id = await _projectApi(item.connectionId).resumeThread(item.threadId);
    await _refreshConnection(item.connectionId, markOfflineOnError: false);
    final key = _runtimeId(item.connectionId, id);
    if (_runtimes[key]?.connected != true) {
      throw const BridgeApiException('Conversation indisponible');
    }
    notifyListeners();
    return key;
  }

  Future<EarlierTurns> earlierTurns(String id, String cursor) {
    final item = _requiredRuntime(id);
    return BridgeApi(item.config).earlierTurns(item.sessionId, cursor);
  }

  Future<ArchivePolicy> archivePolicy(
    String id, {
    ArchiveMode? mode,
    int? days,
    bool run = false,
  }) async {
    final policy = await _projectApi(id)
        .archivePolicy(mode: mode, days: days, run: run);
    if (run) {
      await _refreshConnection(id, markOfflineOnError: false);
      notifyListeners();
    }
    return policy;
  }

  Future<Uint8List> readViewedImage(String id, String reference) {
    final runtime = _requiredRuntime(id);
    return BridgeApi(runtime.config)
        .readViewedImage(runtime.sessionId, reference);
  }

  Future<String> readChangedFile(String id, String itemId, String path) {
    final runtime = _requiredRuntime(id);
    return BridgeApi(runtime.config)
        .readChangedFile(runtime.sessionId, itemId, path);
  }

  @visibleForTesting
  void applySnapshotForTesting(ProjectConfig config, BrokerSnapshot snapshot) {
    _connections[config.id] = config;
    _applySnapshot(config.id, config, snapshot);
  }

  Future<void> load() async {
    final storedConfigs = await store.load();
    final configs = await _migrateConnections(storedConfigs);
    for (final config in configs) {
      if (kDebugMode) {
        debugPrint(
          'Bridge connection ${config.baseUrl}: enabled=${config.enabled}, '
          'schema=${config.schemaVersion}',
        );
      }
      _connections[config.id] = config;
      _connectionLoading[config.id] = config.enabled;
      _connectionOnline[config.id] = false;
      if (config.enabled) {
        _prepareAndStart(config.id);
      }
    }
    loaded = true;
    if (!configs.any((config) => config.enabled && config.wireGuardEnabled)) {
      unawaited(_disconnectWireGuard());
    }
    notifyListeners();
  }

  Future<List<ProjectConfig>> _migrateConnections(
    List<ProjectConfig> configs,
  ) async {
    if (configs.isEmpty ||
        configs.every((config) => config.schemaVersion >= 2)) {
      return configs;
    }
    final preferred = configs
        .where((config) {
          final uri = Uri.tryParse(config.baseUrl);
          return uri != null && uri.port == 8787;
        })
        .toList(growable: false);
    final candidates = [...(preferred.isEmpty ? configs : preferred)]
      ..sort((left, right) {
        if (left.enabled == right.enabled) return 0;
        return left.enabled ? -1 : 1;
      });
    ProjectConfig? selected;
    for (final config in candidates) {
      try {
        await BridgeApi(config).brokerSnapshot();
        selected = config;
        break;
      } on Object {
        // Try the next legacy connection without exposing or replacing its token.
      }
    }
    selected = (selected ?? candidates.first).copyWith(
      enabled: true,
      schemaVersion: 3,
    );
    await store.save([selected]);
    return [selected];
  }

  Future<void> saveProject(ProjectConfig project) async {
    final previous = _connections[project.id];
    if (previous != null && previous.enabled && !project.enabled) {
      await PushNotifications.instance.forget(previous);
    }
    if (previous?.baseUrl != project.baseUrl ||
        previous?.token != project.token ||
        !project.enabled) {
      _forgetHistory(project.id);
    }
    _connections[project.id] = project;
    for (final runtime in _runtimes.values.where(
      (item) => item.connectionId == project.id,
    )) {
      runtime
        ..config = project
        ..error = null
        ..loading = project.enabled
        ..connected = project.enabled && runtime.connected;
    }
    _connectionOnline[project.id] = false;
    _connectionLoading[project.id] = project.enabled;
    _connectionErrors[project.id] = null;
    await _persist();
    _listenerGenerations[project.id] =
        (_listenerGenerations[project.id] ?? 0) + 1;
    if (!project.wireGuardEnabled &&
        !_connections.values.any(
          (config) => config.enabled && config.wireGuardEnabled,
        )) {
      await _disconnectWireGuard();
    }
    if (project.enabled) {
      await _prepareAndStart(project.id);
    }
    notifyListeners();
  }

  Future<void> updateCodex(String id, {bool? automatic}) async {
    final config = _connections[id];
    if (config == null) {
      throw const BridgeApiException('Connexion Bridge introuvable.');
    }
    final previous = _codexUpdates[id];
    final next = await BridgeApi(config).updateCodex(automatic: automatic);
    // A faster event can already contain the result of the queued request.
    if (_disposed ||
        _connections[id] != config ||
        _codexUpdates[id] != previous) {
      return;
    }
    _codexUpdates[id] = next;
    notifyListeners();
  }

  VoidCallback? onUpdateFailure;

  void _notifyUpdateFailure(ProjectConfig config, BridgeEvent event) {
    final settings = _sleepSettings[config.id];
    if (settings?.phoneNotifications == false || event.replayed) return;
    onUpdateFailure?.call();
    unawaited(
      PushNotifications.instance.handleForegroundEvent(
        config,
        event,
        'Codex Bridge',
        silent: settings?.silentMode ?? false,
      ),
    );
  }

  Future<BrokerSleepSettings> setPreventSleep(
    String connectionId,
    bool enabled,
  ) async {
    final config = _connections[connectionId];
    if (config == null) {
      throw const BridgeApiException('Connexion Bridge introuvable.');
    }
    final settings = await BridgeApi(config).setPreventSleep(enabled);
    _sleepSettings[connectionId] = settings;
    notifyListeners();
    return settings;
  }

  Future<BrokerSleepSettings> setSilentMode(
    String connectionId,
    bool enabled,
  ) async {
    final config = _connections[connectionId];
    if (config == null) {
      throw const BridgeApiException('Connexion Bridge introuvable.');
    }
    final settings = await BridgeApi(config).setSilentMode(enabled);
    _sleepSettings[connectionId] = settings;
    notifyListeners();
    return settings;
  }

  Future<BrokerSleepSettings> setPhoneNotifications(
    String connectionId,
    bool enabled,
  ) async {
    final config = _connections[connectionId];
    if (config == null) {
      throw const BridgeApiException('Connexion Bridge introuvable.');
    }
    final settings = await BridgeApi(config).setPhoneNotifications(enabled);
    PushNotifications.instance.configureMacAlerts(settings.phoneNotifications);
    _sleepSettings[connectionId] = settings;
    notifyListeners();
    return settings;
  }

  Future<void> restartBackend(String connectionId) async {
    final config = _connections[connectionId];
    if (config == null) {
      throw const BridgeApiException('Connexion Bridge introuvable.');
    }
    final expectedSessions = _runtimes.values
        .where((runtime) => runtime.connectionId == connectionId)
        .length;
    _connectionLoading[connectionId] = true;
    _connectionErrors[connectionId] = null;
    notifyListeners();

    late final String previousInstanceId;
    try {
      previousInstanceId = await BridgeApi(config).restartBackend();
    } on Object {
      _connectionLoading[connectionId] = false;
      notifyListeners();
      rethrow;
    }
    _listenerGenerations[connectionId] =
        (_listenerGenerations[connectionId] ?? 0) + 1;
    Object? lastError;
    final deadline = DateTime.now().add(const Duration(seconds: 35));
    while (!_disposed && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      try {
        final snapshot = await BridgeApi(config).brokerSnapshot(since: 0);
        final replaced = previousInstanceId.isEmpty
            ? snapshot.instanceId.isNotEmpty
            : snapshot.instanceId != previousInstanceId;
        final sessionsRestored =
            expectedSessions == 0 ||
            snapshot.sessions.length >= expectedSessions;
        if (!replaced || !sessionsRestored) continue;
        _applySnapshot(connectionId, config, snapshot);
        if (snapshot.historyVersion.isNotEmpty &&
            _historyVersion[connectionId] != snapshot.historyVersion &&
            _connections[connectionId] == config &&
            !_disposed) {
          unawaited(_syncHistory(config, version: snapshot.historyVersion));
        }
        _startListener(connectionId);
        notifyListeners();
        return;
      } on Object catch (error) {
        lastError = error;
      }
    }

    _startListener(connectionId);
    _connectionLoading[connectionId] = false;
    notifyListeners();
    throw BridgeApiException(
      'Le redémarrage a été demandé, mais le backend ne répond pas encore'
      '${lastError == null ? '.' : ' : $lastError'}',
    );
  }

  Future<void> removeProject(String id) async {
    final removed = _connections[id];
    if (removed != null) {
      await PushNotifications.instance.forget(removed);
    }
    _listenerGenerations[id] = (_listenerGenerations[id] ?? 0) + 1;
    _forgetHistory(id);
    _connections.remove(id);
    _sequences.remove(id);
    _instanceIds.remove(id);
    _retiredInstanceIds.remove(id);
    _missingSnapshotCounts.removeWhere(
      (runtimeId, _) => runtimeId.startsWith('$id::'),
    );
    _connectionOnline.remove(id);
    _connectionLoading.remove(id);
    _connectionErrors.remove(id);
    _sleepSettings.remove(id);
    _codexUpdates.remove(id);
    _weeklyLimits.remove(id);
    _weeklyReserves.remove(id);
    _pushStatuses.remove(id);
    _runtimes.removeWhere((_, runtime) => runtime.connectionId == id);
    _conversationNumbers.removeWhere((group, _) => group.$1 == id);
    await _persist();
    if (!_connections.values.any(
      (config) => config.enabled && config.wireGuardEnabled,
    )) {
      await _disconnectWireGuard();
    }
    notifyListeners();
  }

  Future<void> refresh(String id) async {
    final connectionId = _runtimes[id]?.connectionId ?? id;
    final config = _connections[connectionId];
    if (config?.wireGuardEnabled ?? false) {
      try {
        await _connectWireGuard(config!);
      } on Object catch (error) {
        _setConnectionError(connectionId, _wireGuardError(error));
        notifyListeners();
        return;
      }
    }
    await _refreshConnection(connectionId);
    notifyListeners();
    if (id == connectionId &&
        config != null &&
        (_historyVersion.containsKey(connectionId) ||
            historyFailed(connectionId))) {
      await _syncHistory(config, refresh: true);
    }
  }

  Future<void> setPlanMode(String id, bool enabled) async {
    final runtime = _requiredRuntime(id);
    if (!runtime.canChangeMode) {
      throw const BridgeApiException('Mode indisponible');
    }
    final mode = enabled ? 'plan' : 'default';
    if (runtime.collaborationMode == mode) return;
    await BridgeApi(runtime.config)
        .setCollaborationMode(runtime.sessionId, mode);
    runtime.collaborationMode = mode;
    notifyListeners();
  }

  Future<void> implementPlan(
    String id,
    String planId,
    String instruction,
  ) async {
    final runtime = _requiredRuntime(id);
    if (!runtime.canChangeMode || planId.isEmpty || runtime.planId != planId) {
      throw const BridgeApiException('Ce plan n’est plus disponible.');
    }
    await _submitPrompt(id, instruction, planId: planId);
  }

  Future<void> sendPrompt(
    String id,
    String text, {
    List<PromptImage> images = const [],
  }) => _submitPrompt(id, text, images: images);

  Future<void> _submitPrompt(
    String id,
    String text, {
    List<PromptImage> images = const [],
    String planId = '',
  }) async {
    final runtime = _requiredRuntime(id);
    _requireConversation(runtime);
    if (!runtime.canPrompt && !runtime.canResumeOnSend) {
      throw const BridgeApiException(
        'Le contrôle de cette console est indisponible. Connectez-la au serveur partagé Codex puis actualisez.',
      );
    }
    final wasArchived = runtime.archived;
    await BridgeApi(runtime.config).sendSessionPrompt(
      runtime.sessionId,
      text.trim(),
      threadId: runtime.threadId,
      images: images,
      mode: planId.isNotEmpty
          ? 'default'
          : runtime.supportsModes
          ? runtime.collaborationMode
          : '',
      planId: planId,
    );
    if (wasArchived) runtime.archived = false;
    try {
      await dismissCompletionNotification(
        runtime.connectionId,
        runtime.sessionId,
      );
    } on Object {
      // A notification failure must not make a successfully accepted prompt
      // appear to have failed.
    }
    await _refreshConnection(runtime.connectionId, markOfflineOnError: false);
    notifyListeners();
  }

  Future<void> markConversationViewed(String id) async {
    final runtime = _runtimes[id];
    if (runtime == null || runtime.sessionId.isEmpty) return;
    try {
      await dismissCompletionNotification(
        runtime.connectionId,
        runtime.sessionId,
      );
    } on Object {
      // Opening a conversation must remain possible if Android cannot update
      // the notification drawer.
    }
  }

  Future<void> interrupt(String id) async {
    final runtime = _requiredRuntime(id);
    _requireConversation(runtime);
    await BridgeApi(runtime.config).interruptSession(runtime.sessionId);
    await _refreshConnection(runtime.connectionId, markOfflineOnError: false);
    notifyListeners();
  }

  BridgeTerminalConnection terminalConnection(String id) {
    final runtime = _requiredRuntime(id);
    return BridgeTerminalConnection(
      BridgeApi(runtime.config),
      runtime.sessionId,
    );
  }

  BridgeApi _projectApi(String connectionId) {
    final config = _connections[connectionId];
    if (config == null) {
      throw const BridgeApiException('Connexion Bridge introuvable.');
    }
    return BridgeApi(config);
  }

  Future<List<String>> projectRoots(String id, [List<String>? roots]) =>
      _projectApi(id).projectRoots(roots);
  Future<ProjectScan> scanProjects(String id) => _projectApi(id).scanProjects();
  Future<FolderListing> browseFolders(String id, String path) =>
      _projectApi(id).browseFolders(path);

  Future<String> createConversation(
    String connectionId,
    String directory, {
    String name = '',
  }) async {
    final sessionId = await _projectApi(connectionId)
        .createSession(directory, name: name);
    await _refreshConnection(connectionId, markOfflineOnError: false);
    notifyListeners();
    return _runtimeId(connectionId, sessionId);
  }

  Future<void> setConversationFavorite(String id, bool favorite) async {
    final runtime = this.runtime(id);
    if (runtime == null) throw StateError('Conversation inconnue');
    _requireConversation(runtime);
    await BridgeApi(runtime.config)
        .setSessionFavorite(runtime.sessionId, favorite);
    runtime.favorite = favorite;
    notifyListeners();
  }

  Future<void> setConversationArchived(
    String id,
    bool archived, {
    bool removeFavorite = false,
  }) async {
    final runtime = this.runtime(id);
    if (runtime == null) throw StateError('Conversation inconnue');
    _requireConversation(runtime);
    await BridgeApi(runtime.config).setSessionArchived(
      runtime.sessionId,
      archived,
      removeFavorite: removeFavorite,
    );
    if (archived && removeFavorite) runtime.favorite = false;
    runtime.archived = archived;
    if (archived) runtime._lastAlertAt = null;
    await _refreshConnection(runtime.connectionId, markOfflineOnError: false);
    notifyListeners();
  }

  Future<void> closeConversation(String id) async {
    final runtime = _requiredRuntime(id);
    _requireConversation(runtime);
    await BridgeApi(runtime.config).closeSession(runtime.sessionId);
    _runtimes.remove(id);
    _renumberConversations(runtime.connectionId);
    notifyListeners();
  }

  Future<void> renameConversation(String id, String name) async {
    final runtime = _requiredRuntime(id);
    _requireConversation(runtime);
    final normalized = name.trim();
    if (normalized.length > 80) {
      throw const BridgeApiException(
        'Le nom de la conversation ne peut pas dépasser 80 caractères.',
      );
    }
    runtime.customName = await BridgeApi(runtime.config)
        .renameSession(runtime.sessionId, normalized);
    await _refreshConnection(runtime.connectionId, markOfflineOnError: false);
    notifyListeners();
  }

  Future<void> resolveApproval(
    String runtimeId,
    Approval approval, {
    String? decision,
    Map<String, List<String>>? answers,
    Map<String, Object?>? permissions,
    String scope = 'turn',
  }) async {
    final runtime = _requiredRuntime(runtimeId);
    _requireConversation(runtime);
    await BridgeApi(runtime.config).resolveSessionApproval(
      runtime.sessionId,
      approval.id,
      decision: decision,
      answers: answers,
      permissions: permissions,
      scope: scope,
    );
    await _refreshConnection(runtime.connectionId);
    notifyListeners();
  }

  ProjectRuntime _requiredRuntime(String id) {
    final runtime = _runtimes[id];
    if (runtime == null) throw StateError('Conversation inconnue');
    return runtime;
  }

  void _requireConversation(ProjectRuntime runtime) {
    if (runtime.sessionId.isEmpty) {
      throw StateError('Aucune conversation Codex n’est connectée.');
    }
  }

  Future<void> _persist() =>
      store.save(_connections.values.toList(growable: false));

  void _startListener(String connectionId) {
    if (!_foreground || _disposed) return;
    final generation = (_listenerGenerations[connectionId] ?? 0) + 1;
    _listenerGenerations[connectionId] = generation;
    unawaited(_listen(connectionId, generation));
    unawaited(_reconcile(connectionId, generation));
  }

  Future<void> _reconcile(String connectionId, int generation) async {
    while (_foreground &&
        !_disposed &&
        _listenerGenerations[connectionId] == generation) {
      await Future<void>.delayed(const Duration(seconds: 30));
      if (!_foreground ||
          _disposed ||
          _listenerGenerations[connectionId] != generation) {
        return;
      }
      await _refreshConnection(connectionId, markOfflineOnError: false);
      final config = _connections[connectionId];
      if (config != null) unawaited(_registerPush(config));
      if (!_disposed && _listenerGenerations[connectionId] == generation) {
        notifyListeners();
      }
    }
  }

  Future<void> _prepareAndStart(String connectionId) async {
    final config = _connections[connectionId];
    if (!_foreground || config == null || !config.enabled) return;
    try {
      if (config.wireGuardEnabled) await _connectWireGuard(config);
      if (!_foreground || _connections[connectionId] != config) return;
      _startListener(connectionId);
      unawaited(_registerPush(config));
    } on Object catch (error) {
      _connectionLoading[connectionId] = false;
      _connectionOnline[connectionId] = false;
      _connectionErrors[connectionId] = _wireGuardError(error);
      notifyListeners();
    }
  }

  Future<void> _connectWireGuard(ProjectConfig config) => wireGuard.connect(
    privateKey: config.wireGuardPrivateKey,
    peerPublicKey: config.wireGuardPeerPublicKey,
    endpoint: config.wireGuardEndpoint,
    address: config.wireGuardAddress,
  );

  Future<void> _disconnectWireGuard() async {
    try {
      await wireGuard.disconnect();
    } on Object {
      // The bridge configuration can still be removed if Android already
      // stopped the VPN service.
    }
  }

  Future<void> _registerPush(ProjectConfig config) async {
    await PushNotifications.instance.register(config);
    if (!_disposed) notifyListeners();
  }

  String _wireGuardError(Object error) {
    if (error is PlatformException && error.message?.isNotEmpty == true) {
      return error.message!;
    }
    return 'Le tunnel WireGuard intégré n’a pas pu démarrer.';
  }

  Future<void> _listen(String connectionId, int generation) async {
    var retryDelay = const Duration(seconds: 1);
    while (_foreground &&
        !_disposed &&
        _listenerGenerations[connectionId] == generation) {
      final config = _connections[connectionId];
      if (config == null || !config.enabled) return;
      await _refreshConnection(connectionId);
      if (_listenerGenerations[connectionId] != generation) return;
      notifyListeners();
      try {
        await for (final event in BridgeApi(
          config,
        ).brokerEvents(since: _sequences[connectionId] ?? 0)) {
          if (!_foreground ||
              _disposed ||
              _listenerGenerations[connectionId] != generation) {
            return;
          }
          if (event.sequence <= (_sequences[connectionId] ?? 0)) {
            continue;
          }
          if (event.kind == 'history_updated' && event.sessionId.isEmpty) {
            _sequences[connectionId] = event.sequence;
            if (_historyVersion[connectionId] != event.text) {
              unawaited(_syncHistory(config, version: event.text));
            }
            continue;
          }
          if (event.sessionId.isEmpty &&
              (event.kind == 'codex_update' ||
                  event.kind == 'codex_update_failed')) {
            _sequences[connectionId] = event.sequence;
            final data = event.data;
            if (data is Map<String, Object?>) {
              _codexUpdates[connectionId] = CodexUpdateStatus.fromJson(data);
              if (event.kind == 'codex_update_failed') {
                _notifyUpdateFailure(config, event);
              }
              notifyListeners();
            }
            continue;
          }
          if (event.kind == 'weekly_reserve' && event.sessionId.isEmpty) {
            _sequences[connectionId] = event.sequence;
            if (event.data case {'percent': int percent}) {
              _weeklyReserves[connectionId] = percent;
              notifyListeners();
            }
            continue;
          }
          if (event.kind == 'weekly_limit' && event.sessionId.isEmpty) {
            if (WeeklyLimit.parse(event.data) case final usage?) {
              _weeklyLimits[connectionId] = usage;
            } else {
              _weeklyLimits.remove(connectionId);
            }
            notifyListeners();
            _sequences[connectionId] = event.sequence;
            continue;
          }
          if (event.kind == 'notification_settings' &&
              event.sessionId.isEmpty) {
            final data = event.data;
            if (data is Map<String, Object?> &&
                data['phoneNotifications'] is bool) {
              final settings = BrokerSleepSettings.fromJson(data);
              _sleepSettings[connectionId] = settings;
              PushNotifications.instance.configureMacAlerts(
                settings.phoneNotifications,
              );
              notifyListeners();
            }
            _sequences[connectionId] = event.sequence;
            continue;
          }
          if (event.kind == 'conversation_closed') {
            final id = _runtimeId(connectionId, event.sessionId);
            _runtimes.remove(id);
            _missingSnapshotCounts.remove(id);
            _renumberConversations(connectionId);
            _connectionOnline[connectionId] = true;
            _connectionLoading[connectionId] = false;
            _connectionErrors[connectionId] = null;
            _sequences[connectionId] = event.sequence;
            notifyListeners();
            continue;
          }
          var runtime = _runtimes[_runtimeId(connectionId, event.sessionId)];
          if (runtime == null) {
            await _refreshConnection(connectionId);
            runtime = _runtimes[_runtimeId(connectionId, event.sessionId)];
          }
          if (event.kind == 'conversation_activity_corrected') {
            runtime?.lastActivity = event.at;
            _sequences[connectionId] = event.sequence;
            notifyListeners();
            continue;
          }
          if (event.kind == 'conversation_renamed') {
            if (runtime != null) runtime.customName = event.text.trim();
            _connectionOnline[connectionId] = true;
            _connectionLoading[connectionId] = false;
            _connectionErrors[connectionId] = null;
            _sequences[connectionId] = event.sequence;
            notifyListeners();
            continue;
          }
          if (event.kind == 'conversation_archive_changed' ||
              event.kind == 'conversation_favorite_changed') {
            if (runtime != null && event.data is Map) {
              final data = event.data as Map;
              if (event.kind == 'conversation_favorite_changed') {
                runtime.favorite = data['favorite'] == true;
              } else {
                runtime.archived = data['archived'] == true;
                if (runtime.archived) runtime._lastAlertAt = null;
              }
            }
            _sequences[connectionId] = event.sequence;
            notifyListeners();
            continue;
          }
          if (event.kind == 'conversation_created') {
            _sequences[connectionId] = event.sequence;
            notifyListeners();
            continue;
          }
          if (runtime != null) {
            _addEvent(runtime, event, notify: true);
            runtime
              ..loading = false
              ..error = null;
          }
          _connectionOnline[connectionId] = true;
          _connectionLoading[connectionId] = false;
          _connectionErrors[connectionId] = null;
          _sequences[connectionId] = event.sequence;
          retryDelay = const Duration(seconds: 1);
          if (event.kind == 'connection' ||
              event.kind == 'approval' ||
              event.kind == 'approval_resolved') {
            unawaited(
              _refreshConnection(connectionId).then((_) {
                if (!_disposed &&
                    _foreground &&
                    _listenerGenerations[connectionId] == generation) {
                  notifyListeners();
                }
              }),
            );
          }
          notifyListeners();
        }
      } on Object catch (error) {
        if (_disposed ||
            !_foreground ||
            _listenerGenerations[connectionId] != generation) {
          return;
        }
        _setConnectionError(connectionId, error);
        notifyListeners();
      }
      await Future<void>.delayed(retryDelay);
      retryDelay = Duration(seconds: (retryDelay.inSeconds * 2).clamp(1, 15));
    }
  }

  Future<void> _refreshConnection(
    String connectionId, {
    bool markOfflineOnError = true,
  }) async {
    final config = _connections[connectionId];
    if (config == null) return;
    try {
      final snapshot = await BridgeApi(config)
          .brokerSnapshot(since: _sequences[connectionId] ?? 0);
      _applySnapshot(connectionId, config, snapshot);
      if (snapshot.historyVersion.isNotEmpty &&
          _historyVersion[connectionId] != snapshot.historyVersion &&
          _connections[connectionId] == config &&
          !_disposed) {
        unawaited(_syncHistory(config, version: snapshot.historyVersion));
      }
    } on Object catch (error) {
      if (markOfflineOnError) _setConnectionError(connectionId, error);
    }
  }

  void _applySnapshot(
    String connectionId,
    ProjectConfig config,
    BrokerSnapshot snapshot,
  ) {
    final previousSequence = _sequences[connectionId] ?? 0;
    final incomingInstance = snapshot.instanceId;
    final previousInstance = _instanceIds[connectionId];
    if (incomingInstance.isNotEmpty &&
        (_retiredInstanceIds[connectionId]?.contains(incomingInstance) ??
            false)) {
      return;
    }
    final instanceChanged =
        incomingInstance.isNotEmpty &&
        previousInstance != null &&
        previousInstance.isNotEmpty &&
        incomingInstance != previousInstance;
    if (instanceChanged) {
      _retiredInstanceIds
          .putIfAbsent(connectionId, () => <String>{})
          .add(previousInstance);
      _instanceIds[connectionId] = incomingInstance;
      _sequences[connectionId] = 0;
      for (final runtime in _runtimes.values) {
        if (runtime.connectionId != connectionId) continue;
        runtime
          .._usageSequence = -1
          .._usage = null;
      }
      _missingSnapshotCounts.removeWhere(
        (runtimeId, _) => runtimeId.startsWith('$connectionId::'),
      );
    } else if (incomingInstance.isNotEmpty) {
      _instanceIds[connectionId] = incomingInstance;
    }
    if (!instanceChanged &&
        snapshot.lastSequence < (_sequences[connectionId] ?? 0)) {
      return;
    }
    if (kDebugMode) {
      debugPrint(
        'Bridge snapshot ${config.baseUrl}: '
        '${snapshot.sessions.length} session(s)',
      );
    }
    _connectionOnline[connectionId] = true;
    _connectionLoading[connectionId] = false;
    _connectionErrors[connectionId] = null;
    if (snapshot.weeklyReserve case final percent?) {
      _weeklyReserves[connectionId] = percent;
    } else {
      _weeklyReserves.remove(connectionId);
    }
    if (snapshot.weeklyLimit case final usage?) {
      _weeklyLimits[connectionId] = usage;
    } else {
      _weeklyLimits.remove(connectionId);
    }
    if (snapshot.codexUpdate case final update?) {
      _codexUpdates[connectionId] = update;
    } else {
      _codexUpdates.remove(connectionId);
    }
    if (snapshot.settings != null) {
      _sleepSettings[connectionId] = snapshot.settings!;
      PushNotifications.instance.configureMacAlerts(
        snapshot.settings!.phoneNotifications,
      );
    }
    if (snapshot.push != null) {
      _pushStatuses[connectionId] = snapshot.push!;
    }
    _canCreateConversations[connectionId] = snapshot.canCreateConversations;
    final sessionIds = snapshot.sessions
        .map((summary) => summary.sessionId)
        .toSet();
    for (final summary in snapshot.sessions) {
      final id = _runtimeId(connectionId, summary.sessionId);
      final runtime = _runtimes.putIfAbsent(
        id,
        () => ProjectRuntime(
          runtimeId: id,
          connectionId: connectionId,
          config: config,
          projectName: summary.projectName,
          projectDirectory: summary.projectDirectory,
          sessionId: summary.sessionId,
          customName: summary.displayName,
          source: summary.source,
          canPrompt: summary.canPrompt,
          canInterrupt: summary.canInterrupt,
          canApprove: summary.canApprove,
        ),
      );
      runtime
        ..config = config
        ..projectName = summary.projectName
        ..projectDirectory = summary.projectDirectory
        ..sessionId = summary.sessionId
        ..canOpenTerminal = summary.canOpenTerminal
        ..archived = summary.archived
        ..favorite = summary.favorite
        ..customName = summary.displayName
        ..source = summary.source
        ..canPrompt = summary.canPrompt
        ..canInterrupt = summary.canInterrupt
        ..canApprove = summary.canApprove
        ..loading = false
        ..error = null;
      _missingSnapshotCounts.remove(id);
    }
    for (final event in snapshot.events) {
      if (event.kind == 'conversation_closed') {
        final id = _runtimeId(connectionId, event.sessionId);
        _runtimes.remove(id);
        _missingSnapshotCounts.remove(id);
        continue;
      }
      if (event.sessionId.isEmpty &&
          event.kind == 'codex_update_failed' &&
          !instanceChanged &&
          previousSequence > 0 &&
          event.sequence > previousSequence) {
        _notifyUpdateFailure(config, event);
        continue;
      }
      final runtime = _runtimes[_runtimeId(connectionId, event.sessionId)];
      if (event.kind == 'conversation_archive_changed' ||
          event.kind == 'conversation_favorite_changed' ||
          event.kind == 'conversation_activity_corrected' ||
          event.kind == 'conversation_created') {
        continue;
      }
      if (event.kind == 'conversation_renamed') {
        if (runtime != null) runtime.customName = event.text.trim();
        continue;
      }
      if (runtime != null) {
        _addEvent(
          runtime,
          event,
          notify:
              !instanceChanged &&
              previousSequence > 0 &&
              event.sequence > previousSequence,
        );
      }
    }
    // The summary is authoritative and is applied after the event backlog so
    // an older turn_started event cannot regress an already completed turn.
    for (final summary in snapshot.sessions) {
      final runtime = _runtimes[_runtimeId(connectionId, summary.sessionId)];
      if (runtime == null) continue;
      runtime
        ..connected = summary.connected
        ..turnInProgress = summary.turnInProgress
        ..collaborationMode = summary.collaborationMode
        ..planId = summary.planId
        ..implementationTurn = summary.implementationTurn
        ..canOpenTerminal = summary.canOpenTerminal
        ..archived = summary.archived
        ..favorite = summary.favorite
        ..customName = summary.displayName
        ..turnStartedAt = summary.turnInProgress ? summary.turnStartedAt : null
        ..model = summary.model
        ..reasoningEffort = summary.reasoningEffort
        ..threadId = summary.threadId
        ..turnId = summary.turnId
        ..approvals = summary.approvals
        ..lastActivity = summary.lastActivity;
      if (summary.archived) {
        runtime._lastAlertAt = null;
      } else {
        // A request can already be pending on the initial snapshot. Its
        // original timestamp prevents refreshes from promoting it again.
        for (final request in summary.approvals) {
          runtime._recordAlert(request.createdAt);
        }
      }
    }
    final missing = _runtimes.values
        .where(
          (runtime) =>
              runtime.connectionId == connectionId &&
              !sessionIds.contains(runtime.sessionId),
        )
        .map((runtime) => runtime.runtimeId)
        .toList(growable: false);
    for (final id in missing) {
      final misses = (_missingSnapshotCounts[id] ?? 0) + 1;
      _missingSnapshotCounts[id] = misses;
      _runtimes[id]?.connected = false;
      if (misses >= 3) {
        _runtimes.remove(id);
        _missingSnapshotCounts.remove(id);
      }
    }
    _renumberConversations(connectionId);
    if (snapshot.lastSequence > (_sequences[connectionId] ?? 0)) {
      _sequences[connectionId] = snapshot.lastSequence;
    }
  }

  Future<void> pause() async {
    PushNotifications.instance.setForeground(false);
    if (!_foreground || _disposed) return;
    _foreground = false;
    for (final id in _listenerGenerations.keys.toList(growable: false)) {
      _listenerGenerations[id] = (_listenerGenerations[id] ?? 0) + 1;
    }
    await _disconnectWireGuard();
  }

  Future<void> resume() async {
    PushNotifications.instance.setForeground(true);
    if (_foreground || _disposed) return;
    _foreground = true;
    for (final config in _connections.values.where((item) => item.enabled)) {
      _connectionLoading[config.id] = true;
      unawaited(_prepareAndStart(config.id));
    }
    notifyListeners();
  }

  Future<void> shutdownApplication() async {
    for (final config in _connections.values.toList(growable: false)) {
      await PushNotifications.instance.forget(config);
    }
    await pause();
    await shutdownFrontend();
  }

  void _setConnectionError(String connectionId, Object error) {
    if (kDebugMode) {
      debugPrint('Bridge connection error: $error');
    }
    _connectionOnline[connectionId] = false;
    _connectionLoading[connectionId] = false;
    _connectionErrors[connectionId] = error.toString();
    for (final runtime in _runtimes.values.where(
      (item) => item.connectionId == connectionId,
    )) {
      runtime
        ..connected = false
        ..loading = false
        ..error = error.toString();
    }
  }

  void _renumberConversations(String connectionId) {
    final groups = <String, List<ProjectRuntime>>{};
    for (final runtime in _runtimes.values.where(
      (item) => item.connectionId == connectionId && item.sessionId.isNotEmpty,
    )) {
      groups.putIfAbsent(runtime.projectDirectory, () => []).add(runtime);
    }
    for (final group in groups.entries) {
      final conversations = group.value;
      final numbers = _conversationNumbers.putIfAbsent((
        connectionId,
        group.key,
      ), () => <String, int>{});
      conversations.sort((left, right) {
        final byActivity = left.lastActivity.compareTo(right.lastActivity);
        return byActivity != 0
            ? byActivity
            : left.sessionId.compareTo(right.sessionId);
      });
      for (final conversation in conversations) {
        conversation.conversationNumber = numbers.putIfAbsent(
          conversation.sessionId,
          () => numbers.length + 1,
        );
      }
    }
  }

  static bool _isSavedMessage(BridgeEvent event) {
    if (event.method != 'item/completed' || event.data is! Map) return false;
    final item = (event.data as Map)['item'];
    return item is Map &&
        const {
          'userMessage',
          'agentMessage',
          'contextCompaction',
          'plan',
        }.contains(item['type']);
  }

  void _addEvent(
    ProjectRuntime runtime,
    BridgeEvent event, {
    bool notify = false,
  }) {
    // Keep telemetry out of the timeline, activity timestamps and alerts.
    if (event.method == 'thread/tokenUsage/updated') {
      if (event.sequence > runtime._usageSequence) {
        runtime
          .._usageSequence = event.sequence
          .._usage = ContextTokenUsage.fromEvent(event);
      }
      return;
    }
    if (event.kind == 'event' &&
        event.text.isEmpty &&
        const {
          'hook/started',
          'hook/completed',
          'turn/moderationMetadata',
          'guardianWarning',
        }.contains(event.method)) {
      return;
    }
    if (runtime.events.any((existing) => existing.sequence == event.sequence)) {
      return;
    }
    final events = runtime.events;
    if (event.replayed) {
      // The broker assigns new sequence numbers on reconnect. Insert saved
      // messages by their original time and prefer an existing live copy.
      if (event.itemId.isNotEmpty) {
        final duplicate = events.indexWhere(
          (e) =>
              e.itemId == event.itemId &&
              e.turnId == event.turnId &&
              e.method == event.method,
        );
        if (duplicate >= 0) {
          if (!events[duplicate].replayed) return;
          events.removeAt(duplicate);
        }
      }
      final index = events.indexWhere((e) => e.at.isAfter(event.at));
      events.insert(index < 0 ? events.length : index, event);
    } else {
      // Completed items contain the full response. Don't let their streaming
      // fragments evict earlier messages from the bounded timeline.
      if (event.method == 'item/completed' &&
          event.itemId.isNotEmpty &&
          event.data is Map) {
        final item = (event.data as Map)['item'];
        if (item is Map) {
          final delta = switch (item['type']) {
            'plan' when (item['text'] as String?)?.isNotEmpty == true =>
              'item/plan/delta',
            'agentMessage' when (item['text'] as String?)?.isNotEmpty == true =>
              'item/agentMessage/delta',
            'commandExecution'
                when (item['aggregatedOutput'] as String?)?.isNotEmpty ==
                    true =>
              'item/commandExecution/outputDelta',
            _ => null,
          };
          if (delta != null) {
            events.removeWhere(
              (e) =>
                  e.itemId == event.itemId &&
                  e.turnId == event.turnId &&
                  e.method == delta,
            );
          }
        }
      }
      final later = events.isNotEmpty && events.last.sequence > event.sequence
          ? events.indexWhere((e) => !e.replayed && e.sequence > event.sequence)
          : -1;
      events.insert(later < 0 ? events.length : later, event);
    }
    if (notify &&
        !event.replayed &&
        (event.kind == 'approval' ||
            event.kind == 'turn_completed' ||
            event.method == 'turn/plan/updated') &&
        (runtime.turnId.isEmpty ||
            event.turnId.isEmpty ||
            runtime.turnId == event.turnId) &&
        foregroundNotificationData(event, runtime.dashboardName)?['action'] ==
            'show') {
      runtime._recordAlert(event.at, sequence: event.sequence);
    }
    if (!event.replayed &&
        notify &&
        (_sleepSettings[runtime.connectionId]?.phoneNotifications ?? true)) {
      unawaited(
        PushNotifications.instance.handleForegroundEvent(
          runtime.config,
          event,
          runtime.dashboardName,
          silent: _sleepSettings[runtime.connectionId]?.silentMode ?? false,
        ),
      );
    }
    // Reserve up to 100 of the 400 slots for completed exchanges. A long
    // stream of command events must not displace the last user messages.
    while (events.length > 400) {
      var index = 0;
      while (index <= 100 && _isSavedMessage(events[index])) {
        index++;
      }
      final removed = events.removeAt(index > 100 ? 0 : index);
      if (!_isSavedMessage(removed)) runtime.earlierHeading.accept(removed);
    }
    runtime.lastSequence = event.sequence;
    if (event.replayed) return;
    final activity =
        const {
          'turn_started',
          'turn_completed',
          'approval',
          'approval_resolved',
        }.contains(event.kind) ||
        event.method.startsWith('item/') ||
        event.method.startsWith('tool/') ||
        event.method.startsWith('turn/plan/');
    if (activity && event.at.isAfter(runtime.lastActivity)) {
      runtime.lastActivity = event.at;
    }
    if (event.kind == 'collaboration' && event.data is Map) {
      final data = event.data as Map;
      runtime.collaborationMode = data['mode'] as String? ?? '';
      runtime.implementationTurn = data['implementationTurn'] as String? ?? '';
    }
    if (event.kind == 'session_metadata' && event.data is Map) {
      final metadata = event.data as Map;
      runtime.model = metadata['model'] as String? ?? '';
      runtime.reasoningEffort = metadata['reasoningEffort'] as String? ?? '';
    }
    if (event.threadId.isNotEmpty) runtime.threadId = event.threadId;
    if (runtime.turnId.isEmpty || event.kind == 'turn_started') {
      runtime.turnId = event.turnId;
    }
    switch (event.kind) {
      case 'connection':
        runtime.connected = event.text == 'connected=true';
      case 'turn_started':
        runtime.planId = '';
        runtime.turnInProgress = true;
        final data = event.data;
        final turn = data is Map ? data['turn'] : null;
        final timestamp = turn is Map ? turn['startedAt'] : null;
        runtime.turnStartedAt = timestamp is num
            ? DateTime.fromMillisecondsSinceEpoch(
                timestamp.toInt() * 1000,
                isUtc: true,
              )
            : event.at;
      case 'turn_completed':
        if (event.turnId.isNotEmpty && runtime.turnId != event.turnId) break;
        runtime.planId = event.planId;
        runtime.turnInProgress = false;
        runtime.turnStartedAt = null;
      case 'approval_resolved':
        if (event.text.isNotEmpty) {
          runtime.approvals = runtime.approvals
              .where((approval) => approval.id != event.text)
              .toList(growable: false);
        }
    }
  }

  String _runtimeId(String connectionId, String sessionId) =>
      '$connectionId::$sessionId';

  @override
  void dispose() {
    _disposed = true;
    for (final id in _listenerGenerations.keys) {
      _listenerGenerations[id] = _listenerGenerations[id]! + 1;
    }
    unawaited(_disconnectWireGuard());
    super.dispose();
  }
}
