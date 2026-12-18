import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'models.dart';
import 'secure_storage.dart';

const projectsStorageKey = 'codex_bridge_projects_v1';

class ProjectStore {
  ProjectStore({FlutterSecureStorage? storage})
    : _storage = storage ?? bridgeSecureStorage;

  final FlutterSecureStorage _storage;

  Future<List<ProjectConfig>> load() async {
    // Local desktop launch configuration is read at runtime, never compiled
    // into the application or exported with the sources.
    if (Platform.isMacOS || Platform.isLinux || Platform.isWindows) {
      final inline = Platform.environment['CODEX_BRIDGE_DESKTOP_CONFIG_JSON'];
      final path = Platform.environment['CODEX_BRIDGE_DESKTOP_CONFIG'];
      if ((inline != null && inline.isNotEmpty) ||
          (path != null && path.isNotEmpty)) {
        final value = jsonDecode(
          inline != null && inline.isNotEmpty
              ? inline
              : await File(path!).readAsString(),
        );
        final values = value is List ? value : [value];
        return values
            .map(
              (entry) => ProjectConfig.fromJson(
                Map<String, dynamic>.from(entry as Map),
              ),
            )
            .toList();
      }
    }
    final raw = await _storage.read(key: projectsStorageKey);
    if (raw == null || raw.isEmpty) return [];
    final decoded = jsonDecode(raw) as List<Object?>;
    return decoded
        .whereType<Map<Object?, Object?>>()
        .map(
          (value) => ProjectConfig.fromJson(
            value.map((key, item) => MapEntry(key.toString(), item)),
          ),
        )
        .toList(growable: false);
  }

  Future<void> save(List<ProjectConfig> projects) => _storage.write(
    key: projectsStorageKey,
    value: jsonEncode(projects.map((project) => project.toJson()).toList()),
  );
}
