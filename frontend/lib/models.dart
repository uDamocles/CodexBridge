import 'dart:convert';
import 'dart:typed_data';

const maxPromptImages = 8;
const maxPromptImageBytes = 8 * 1024 * 1024;

class PromptImageBatchTooLarge implements Exception {
  const PromptImageBatchTooLarge();
}

class PromptImageTooLarge implements Exception {
  const PromptImageTooLarge();
}

class PromptImage {
  const PromptImage({
    required this.bytes,
    required this.name,
    required this.mimeType,
  });

  final Uint8List bytes;
  final String name;
  final String mimeType;

  Map<String, Object?> toJson() => {'data': base64Encode(bytes)};
}

class HostFolder {
  const HostFolder(this.path, this.name);
  final String path;
  final String name;
  static List<HostFolder> parse(Object? values) => [
    for (final item in (values as List).cast<Map<String, dynamic>>())
      HostFolder(item['path'] as String, item['name'] as String),
  ];
}

typedef ProjectScan = ({List<HostFolder> projects, bool partial});
typedef FolderListing = ({List<HostFolder> folders, String parent});

class ProjectConfig {
  const ProjectConfig({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.token,
    this.enabled = true,
    this.wireGuardEnabled = false,
    this.wireGuardAddress = '10.14.0.2/32',
    this.wireGuardEndpoint = '',
    this.wireGuardPrivateKey = '',
    this.wireGuardPublicKey = '',
    this.wireGuardPeerPublicKey = '',
    this.schemaVersion = 3,
  });

  final String id;
  final String name;
  final String baseUrl;
  final String token;
  final bool enabled;
  final bool wireGuardEnabled;
  final String wireGuardAddress;
  final String wireGuardEndpoint;
  final String wireGuardPrivateKey;
  final String wireGuardPublicKey;
  final String wireGuardPeerPublicKey;
  final int schemaVersion;

  ProjectConfig copyWith({
    String? id,
    String? name,
    String? baseUrl,
    String? token,
    bool? enabled,
    bool? wireGuardEnabled,
    String? wireGuardAddress,
    String? wireGuardEndpoint,
    String? wireGuardPrivateKey,
    String? wireGuardPublicKey,
    String? wireGuardPeerPublicKey,
    int? schemaVersion,
  }) => ProjectConfig(
    id: id ?? this.id,
    name: name ?? this.name,
    baseUrl: baseUrl ?? this.baseUrl,
    token: token ?? this.token,
    enabled: enabled ?? this.enabled,
    wireGuardEnabled: wireGuardEnabled ?? this.wireGuardEnabled,
    wireGuardAddress: wireGuardAddress ?? this.wireGuardAddress,
    wireGuardEndpoint: wireGuardEndpoint ?? this.wireGuardEndpoint,
    wireGuardPrivateKey: wireGuardPrivateKey ?? this.wireGuardPrivateKey,
    wireGuardPublicKey: wireGuardPublicKey ?? this.wireGuardPublicKey,
    wireGuardPeerPublicKey:
        wireGuardPeerPublicKey ?? this.wireGuardPeerPublicKey,
    schemaVersion: schemaVersion ?? this.schemaVersion,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'baseUrl': baseUrl,
    'token': token,
    'enabled': enabled,
    'wireGuardEnabled': wireGuardEnabled,
    'wireGuardAddress': wireGuardAddress,
    'wireGuardEndpoint': wireGuardEndpoint,
    'wireGuardPrivateKey': wireGuardPrivateKey,
    'wireGuardPublicKey': wireGuardPublicKey,
    'wireGuardPeerPublicKey': wireGuardPeerPublicKey,
    'schemaVersion': schemaVersion,
  };

  factory ProjectConfig.fromJson(Map<String, Object?> json) => ProjectConfig(
    id: json['id']! as String,
    name: json['name']! as String,
    baseUrl: json['baseUrl']! as String,
    token: json['token']! as String,
    enabled: json['enabled'] as bool? ?? true,
    wireGuardEnabled: json['wireGuardEnabled'] as bool? ?? false,
    wireGuardAddress: json['wireGuardAddress'] as String? ?? '10.14.0.2/32',
    wireGuardEndpoint: json['wireGuardEndpoint'] as String? ?? '',
    wireGuardPrivateKey: json['wireGuardPrivateKey'] as String? ?? '',
    wireGuardPublicKey: json['wireGuardPublicKey'] as String? ?? '',
    wireGuardPeerPublicKey: json['wireGuardPeerPublicKey'] as String? ?? '',
    schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
  );
}

class BridgeEvent {
  const BridgeEvent({
    required this.sequence,
    required this.at,
    required this.kind,
    required this.method,
    required this.text,
    this.threadId = '',
    this.sessionId = '',
    this.turnId = '',
    this.itemId = '',
    this.data,
    this.replayed = false,
    this.planId = '',
  });

  final int sequence;
  final DateTime at;
  final String kind;
  final String method;
  final String text;
  final String threadId;
  final String sessionId;
  final String turnId;
  final String itemId;
  final Object? data;
  final bool replayed;
  final String planId;

  factory BridgeEvent.fromJson(Map<String, Object?> json) => BridgeEvent(
    sequence: (json['sequence'] as num?)?.toInt() ?? 0,
    at: DateTime.tryParse(json['at'] as String? ?? '') ?? DateTime.now(),
    kind: json['kind'] as String? ?? 'event',
    method: json['method'] as String? ?? '',
    text: json['text'] as String? ?? '',
    threadId: json['threadId'] as String? ?? '',
    sessionId: json['sessionId'] as String? ?? '',
    turnId: json['turnId'] as String? ?? '',
    itemId: json['itemId'] as String? ?? '',
    data: json['data'],
    planId: json['planId'] as String? ?? '',
    replayed: json['replayed'] == true,
  );
}

/// The latest model call reflects the current context. The cumulative total
/// counts reused context again on every call, even across compactions.
class ContextTokenUsage {
  const ContextTokenUsage(this.used, this.capacity, this.threadId);

  final int used;
  final int capacity;
  final String threadId;

  double get fraction => (used / capacity).clamp(0.0, 1.0);

  static ContextTokenUsage? fromEvent(BridgeEvent event) {
    if (event.data
        case {
          'tokenUsage': {
            'last': {'totalTokens': int used},
            'modelContextWindow': int capacity,
          },
        }
        when used >= 0 && capacity > 0) {
      return ContextTokenUsage(used, capacity, event.threadId);
    }
    return null;
  }
}

class SessionSummary {
  const SessionSummary({
    required this.sessionId,
    required this.projectId,
    required this.projectName,
    required this.projectDirectory,
    required this.connected,
    required this.turnInProgress,
    required this.pendingApprovals,
    required this.lastActivity,
    required this.approvals,
    this.archived = false,
    this.favorite = false,
    this.canOpenTerminal = false,
    this.collaborationMode = '',
    this.planId = '',
    this.implementationTurn = '',
    this.turnStartedAt,
    this.model = '',
    this.reasoningEffort = '',
    this.source = 'intellij',
    this.canPrompt = true,
    this.canInterrupt = true,
    this.canApprove = true,
    this.displayName = '',
    this.threadId = '',
    this.turnId = '',
  });

  final String sessionId;
  final bool archived;
  final bool favorite;
  final bool canOpenTerminal;
  final String collaborationMode, planId, implementationTurn;
  final String projectId;
  final String projectName;
  final String projectDirectory;
  final bool connected;
  final bool turnInProgress;
  final int pendingApprovals;
  final DateTime lastActivity;
  final List<Approval> approvals;
  final DateTime? turnStartedAt;
  final String model;
  final String reasoningEffort;
  final String source;
  final bool canPrompt;
  final bool canInterrupt;
  final bool canApprove;
  final String displayName;
  final String threadId;
  final String turnId;

  String get notificationName {
    final label = displayName.trim();
    return label.isEmpty ? projectName : label;
  }

  factory SessionSummary.fromJson(Map<String, Object?> json) => SessionSummary(
    sessionId: json['sessionId'] as String? ?? '',
    projectId: json['projectId'] as String? ?? '',
    projectName: json['projectName'] as String? ?? 'Conversation Codex',
    projectDirectory: json['projectDirectory'] as String? ?? '',
    connected: json['connected'] as bool? ?? false,
    turnInProgress: json['turnInProgress'] as bool? ?? false,
    pendingApprovals: (json['pendingApprovals'] as num?)?.toInt() ?? 0,
    lastActivity:
        DateTime.tryParse(json['lastActivity'] as String? ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
    approvals: (json['approvals'] as List<Object?>? ?? [])
        .whereType<Map<Object?, Object?>>()
        .map(
          (item) => Approval.fromJson(
            item.map((key, value) => MapEntry(key.toString(), value)),
          ),
        )
        .toList(growable: false),
    collaborationMode: json['collaborationMode'] as String? ?? '',
    planId: json['planId'] as String? ?? '',
    implementationTurn: json['implementationTurn'] as String? ?? '',
    canOpenTerminal: json['canOpenTerminal'] as bool? ?? false,
    archived: json['archived'] as bool? ?? false,
    favorite: json['favorite'] == true,
    source: json['source'] as String? ?? 'intellij',
    canPrompt: json['canPrompt'] as bool? ?? true,
    canInterrupt: json['canInterrupt'] as bool? ?? true,
    canApprove: json['canApprove'] as bool? ?? true,
    turnStartedAt: DateTime.tryParse(json['turnStartedAt'] as String? ?? ''),
    model: json['model'] as String? ?? '',
    reasoningEffort: json['reasoningEffort'] as String? ?? '',
    displayName: json['displayName'] as String? ?? '',
    threadId: json['threadId'] as String? ?? '',
    turnId: json['turnId'] as String? ?? '',
  );
}

class StoredThread {
  const StoredThread(
    this.id,
    this.name,
    this.directory,
    this.project,
    this.updated, {
    this.archived = false,
    this.favorite = false,
  });
  final bool archived, favorite;
  final String id, name, directory, project;
  final DateTime updated;
  factory StoredThread.fromJson(Map<String, dynamic> item) => StoredThread(
    item['id'] as String,
    item['name'] as String,
    item['directory'] as String,
    item['project'] as String,
    DateTime.fromMillisecondsSinceEpoch(
      (item['updated'] as int) * 1000,
      isUtc: true,
    ),
    archived: item['archived'] == true,
    favorite: item['favorite'] == true,
  );
}

enum ArchiveMode { automatic, manual, never }

typedef ArchivePolicy = ({ArchiveMode mode, int days, int count});

typedef HistoryResult = ({
  String version,
  bool failed,
  List<StoredThread> entries,
});
typedef EarlierTurns = ({String cursor, List<BridgeEvent> events});

class CodexUpdateStatus {
  const CodexUpdateStatus({
    required this.automatic,
    required this.cli,
    required this.server,
    required this.state,
    this.lastCheck,
    this.failure,
  });
  final bool automatic;
  final String cli;
  final String server;
  final String state;
  final DateTime? lastCheck;
  final String? failure;

  factory CodexUpdateStatus.fromJson(Map<String, Object?> json) =>
      CodexUpdateStatus(
        automatic: json['automatic'] == true,
        cli: json['cliVersion'] as String? ?? '',
        server: json['serverVersion'] as String? ?? '',
        state: json['state'] as String? ?? '',
        failure: json['failure'] as String?,
        lastCheck: DateTime.tryParse(json['lastCheck'] as String? ?? '')
            ?.toLocal(),
      );
}

class WeeklyLimit {
  const WeeklyLimit(this.remainingPercent, this.resetsAt);
  final int remainingPercent;
  final DateTime resetsAt;

  static WeeklyLimit? parse(Object? data) {
    if (data case {
      'remainingPercent': int remaining,
      'resetsAt': String reset,
    }) {
      final time = DateTime.tryParse(reset);
      if (remaining >= 0 &&
          remaining <= 100 &&
          time != null &&
          time.isAfter(DateTime.now())) {
        return WeeklyLimit(remaining, time.toLocal());
      }
    }
    return null;
  }
}

class BrokerSnapshot {
  final String historyVersion;
  const BrokerSnapshot({
    required this.lastSequence,
    required this.sessions,
    required this.events,
    this.instanceId = '',
    this.historyVersion = '',
    this.canCreateConversations = false,
    this.settings,
    this.codexUpdate,
    this.weeklyLimit,
    this.weeklyReserve,
    this.push,
  });

  final String instanceId;
  final bool canCreateConversations;
  final int lastSequence;
  final List<SessionSummary> sessions;
  final List<BridgeEvent> events;
  final BrokerSleepSettings? settings;
  final CodexUpdateStatus? codexUpdate;
  final WeeklyLimit? weeklyLimit;
  final int? weeklyReserve;
  final BrokerPushStatus? push;

  factory BrokerSnapshot.fromJson(Map<String, Object?> json) => BrokerSnapshot(
    historyVersion: json['historyVersion'] as String? ?? '',
    weeklyReserve: json['weeklyReserve'] as int?,
    weeklyLimit: WeeklyLimit.parse(json['weeklyLimit']),
    codexUpdate: switch (json['codexUpdate']) {
      final Map<String, Object?> value => CodexUpdateStatus.fromJson(value),
      _ => null,
    },
    canCreateConversations: json['canCreateConversations'] as bool? ?? false,
    instanceId: json['instanceId'] as String? ?? '',
    lastSequence: (json['lastSequence'] as num?)?.toInt() ?? 0,
    sessions: (json['sessions'] as List<Object?>? ?? [])
        .whereType<Map<Object?, Object?>>()
        .map(
          (item) => SessionSummary.fromJson(
            item.map((key, value) => MapEntry(key.toString(), value)),
          ),
        )
        .toList(growable: false),
    events: (json['events'] as List<Object?>? ?? [])
        .whereType<Map<Object?, Object?>>()
        .map(
          (item) => BridgeEvent.fromJson(
            item.map((key, value) => MapEntry(key.toString(), value)),
          ),
        )
        .toList(growable: false),
    settings: switch (json['settings']) {
      final Map<Object?, Object?> value => BrokerSleepSettings.fromJson(
        value.map((key, item) => MapEntry(key.toString(), item)),
      ),
      _ => null,
    },
    push: switch (json['push']) {
      final Map<Object?, Object?> value => BrokerPushStatus.fromJson(
        value.map((key, item) => MapEntry(key.toString(), item)),
      ),
      _ => null,
    },
  );
}

class BrokerPushStatus {
  const BrokerPushStatus({
    required this.enabled,
    required this.devices,
    this.error = '',
  });

  final bool enabled;
  final int devices;
  final String error;

  factory BrokerPushStatus.fromJson(Map<String, Object?> json) =>
      BrokerPushStatus(
        enabled: json['enabled'] as bool? ?? false,
        devices: (json['devices'] as num?)?.toInt() ?? 0,
        error: json['error'] as String? ?? '',
      );
}

class BrokerSleepSettings {
  const BrokerSleepSettings({
    required this.preventSleep,
    required this.active,
    required this.supported,
    this.silentMode = false,
    this.phoneNotifications = true,
    this.error = '',
  });

  final bool preventSleep;
  final bool active;
  final bool supported;
  final bool silentMode;
  final bool phoneNotifications;
  final String error;

  factory BrokerSleepSettings.fromJson(Map<String, Object?> json) =>
      BrokerSleepSettings(
        preventSleep: json['preventSleep'] as bool? ?? true,
        active: json['sleepInhibitionActive'] as bool? ?? false,
        supported: json['sleepInhibitionSupported'] as bool? ?? false,
        silentMode: json['silentMode'] as bool? ?? false,
        phoneNotifications: json['phoneNotifications'] as bool? ?? true,
        error: json['sleepInhibitionError'] as String? ?? '',
      );
}

class ApprovalFileChange {
  const ApprovalFileChange({
    required this.path,
    this.kind = '',
    this.diff = '',
  });

  final String path;
  final String kind;
  final String diff;

  String get actionLabel => switch (kind) {
    'add' => 'Création',
    'delete' => 'Suppression',
    'update' => 'Modification',
    _ => 'Changement',
  };

  factory ApprovalFileChange.fromJson(Map<String, Object?> json) =>
      ApprovalFileChange(
        path: json['path'] as String? ?? '',
        kind: json['kind'] is Map
            ? (json['kind'] as Map)['type']?.toString() ?? ''
            : json['kind'] as String? ?? '',
        diff: json['diff'] as String? ?? '',
      );
}

class Approval {
  const Approval({
    required this.id,
    required this.method,
    required this.createdAt,
    this.threadId = '',
    this.turnId = '',
    this.itemId = '',
    this.reason = '',
    this.command = '',
    this.workingDirectory = '',
    this.grantRoot = '',
    this.fileChanges = const [],
    this.availableDecisions = const [],
    this.questions,
    this.permissions,
  });

  final String id;
  final String method;
  final DateTime createdAt;
  final String threadId;
  final String turnId;
  final String itemId;
  final String reason;
  final String command;
  final String workingDirectory;
  final String grantRoot;
  final List<ApprovalFileChange> fileChanges;
  final List<String> availableDecisions;
  final Object? questions;
  final Map<String, Object?>? permissions;

  bool get isQuestion => method.contains('requestUserInput');
  bool get isPermission => method.contains('permissions/requestApproval');
  bool get isFileChange => method.contains('fileChange/requestApproval');

  String get summary {
    if (reason.isNotEmpty) return reason;
    if (command.isNotEmpty) return command;
    if (fileChanges.length == 1) {
      final change = fileChanges.first;
      return '${change.actionLabel} · ${change.path}';
    }
    if (fileChanges.isNotEmpty) {
      return '${fileChanges.length} fichiers concernés';
    }
    if (grantRoot.isNotEmpty) return 'Accès en écriture · $grantRoot';
    if (isQuestion) return 'Codex attend votre choix.';
    return 'Touchez pour examiner la demande.';
  }

  factory Approval.fromJson(Map<String, Object?> json) => Approval(
    id: json['id']! as String,
    method: json['method']! as String,
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
    threadId: json['threadId'] as String? ?? '',
    turnId: json['turnId'] as String? ?? '',
    itemId: json['itemId'] as String? ?? '',
    reason: json['reason'] as String? ?? '',
    command: json['command'] as String? ?? '',
    workingDirectory: json['workingDirectory'] as String? ?? '',
    grantRoot: json['grantRoot'] as String? ?? '',
    fileChanges: (json['fileChanges'] as List<Object?>? ?? [])
        .whereType<Map<Object?, Object?>>()
        .map(
          (item) => ApprovalFileChange.fromJson(
            item.map((key, value) => MapEntry(key.toString(), value)),
          ),
        )
        .toList(growable: false),
    availableDecisions: (json['availableDecisions'] as List<Object?>? ?? [])
        .whereType<String>()
        .toList(growable: false),
    questions: json['questions'],
    permissions: (json['permissions'] as Map<Object?, Object?>?)?.map(
      (key, value) => MapEntry(key.toString(), value),
    ),
  );
}

class ProjectSnapshot {
  const ProjectSnapshot({
    required this.connected,
    required this.turnInProgress,
    required this.lastSequence,
    required this.approvals,
    required this.events,
    this.threadId = '',
    this.turnId = '',
  });

  final bool connected;
  final bool turnInProgress;
  final int lastSequence;
  final String threadId;
  final String turnId;
  final List<Approval> approvals;
  final List<BridgeEvent> events;

  factory ProjectSnapshot.fromJson(Map<String, Object?> json) =>
      ProjectSnapshot(
        connected: json['connected'] as bool? ?? false,
        turnInProgress: json['turnInProgress'] as bool? ?? false,
        lastSequence: (json['lastSequence'] as num?)?.toInt() ?? 0,
        threadId: json['threadId'] as String? ?? '',
        turnId: json['turnId'] as String? ?? '',
        approvals: (json['approvals'] as List<Object?>? ?? [])
            .whereType<Map<Object?, Object?>>()
            .map(
              (item) => Approval.fromJson(
                item.map((key, value) => MapEntry(key.toString(), value)),
              ),
            )
            .toList(growable: false),
        events: (json['events'] as List<Object?>? ?? [])
            .whereType<Map<Object?, Object?>>()
            .map(
              (item) => BridgeEvent.fromJson(
                item.map((key, value) => MapEntry(key.toString(), value)),
              ),
            )
            .toList(growable: false),
      );
}

Map<String, Object?> decodeJsonObject(String source) =>
    (jsonDecode(source) as Map<Object?, Object?>).map(
      (key, value) => MapEntry(key.toString(), value),
    );
