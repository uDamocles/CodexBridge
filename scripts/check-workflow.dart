// Run from frontend/: dart --packages=.dart_tool/package_config.json ../scripts/check-workflow.dart
import 'dart:io';
import 'dart:convert';

import 'package:yaml/yaml.dart';

void main() {
  final root = File.fromUri(Platform.script).parent.parent;
  final workflow = loadYaml(
    File('${root.path}/.github/workflows/release.yml').readAsStringSync(),
  ) as Map;
  final lock = jsonDecode(
    File('${root.path}/.github/actions.lock.json').readAsStringSync(),
  ) as Map;
  final jobs = workflow['jobs'] as Map;
  for (final job in jobs.values) {
    for (final step in job['steps']) {
      final uses = step['uses'] as String?;
      if (uses == null) continue;
      final parts = uses.split('@');
      if (parts.length != 2 || lock[parts[0]]?['commit'] != parts[1])
        throw StateError('Unpinned or inconsistent action: $uses');
      if (!File('${root.path}/${lock[parts[0]]['licenseFile']}').existsSync())
        throw StateError('Missing action license');
    }
  }
  stdout.writeln(
    'Workflow syntax, pinned actions and action license files verified.',
  );
}
