import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

// Bundle the same AppKit implementation with Xcode and flutter assemble.
Future<void> main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets || input.config.code.targetOS != OS.macOS) {
    return;
  }
  final config = input.config.code;
  final arch = switch (config.targetArchitecture) {
    Architecture.arm64 => 'arm64',
    Architecture.x64 => 'x86_64',
    _ => throw UnsupportedError('Unsupported macOS architecture'),
  };
  final source = input.packageRoot.resolve('macos/Runner/BridgeImagePanel.m');
  final library = input.outputDirectory.resolve('bridge_image_panel.dylib');
  final result = await Process.run('xcrun', [
    '--sdk',
    'macosx',
    'clang',
    '-arch',
    arch,
    '-mmacosx-version-min=${config.macOS.targetVersion}',
    '-dynamiclib',
    '-Wl,-headerpad_max_install_names',
    '-fobjc-arc',
    '-framework',
    'AppKit',
    '-framework',
    'UniformTypeIdentifiers',
    '-install_name',
    '@rpath/bridge_image_panel.dylib',
    source.toFilePath(),
    '-o',
    library.toFilePath(),
  ]);
  if (result.exitCode != 0) throw StateError('AppKit: ${result.stderr}');
  output.dependencies.add(source);
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: 'bridge_image_panel.dylib',
      file: library,
      linkMode: DynamicLoadingBundled(),
    ),
  );
});
