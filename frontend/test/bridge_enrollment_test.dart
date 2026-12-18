import 'dart:convert';
import 'dart:typed_data';

import 'package:codex_bridge/app.dart';
import 'package:codex_bridge/bridge_enrollment.dart';
import 'package:codex_bridge/models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wireguard_bridge/wireguard_bridge.dart';

const phonePrivateKey = 'AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=';
const phonePublicKey = 'AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI=';
const serverPublicKey = 'AwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwM=';
const sharedToken = 'test-shared-token-that-is-long-enough-for-enrollment';

String enrollmentPayload() => jsonEncode({
  't': bridgeEnrollmentKind,
  'v': 1,
  'n': 'Pixel QR',
  'u': 'http://10.14.0.1:8787',
  'k': sharedToken,
  'a': '10.14.0.4/32',
  'e': 'bridge.example.test:51820',
  'x': phonePrivateKey,
  'y': phonePublicKey,
  's': serverPublicKey,
});

String compactEnrollmentPayload() {
  final bytes = BytesBuilder(copy: false);

  void addText(String value) {
    final encoded = utf8.encode(value);
    bytes.addByte(encoded.length);
    bytes.add(encoded);
  }

  addText('Pixel QR');
  addText('bridge.example.test:51820');
  bytes.addByte(4);
  addText(sharedToken);
  bytes.add(base64Decode(phonePrivateKey));
  bytes.add(base64Decode(serverPublicKey));
  return 'CB2:${base64UrlEncode(bytes.takeBytes()).replaceAll('=', '')}';
}

class EnrollmentWireGuardBridge extends WireGuardBridge {
  const EnrollmentWireGuardBridge();

  @override
  Future<String> derivePublicKey(String privateKey) async {
    expect(privateKey, phonePrivateKey);
    return phonePublicKey;
  }
}

void main() {
  test('parses every bridge and phone setting from an enrollment QR code', () {
    final enrollment = BridgeEnrollment.parse(enrollmentPayload());

    expect(enrollment.name, 'Pixel QR');
    expect(enrollment.baseUrl, 'http://10.14.0.1:8787');
    expect(enrollment.token, sharedToken);
    expect(enrollment.wireGuardAddress, '10.14.0.4/32');
    expect(enrollment.wireGuardEndpoint, 'bridge.example.test:51820');
    expect(enrollment.wireGuardPrivateKey, phonePrivateKey);
    expect(enrollment.wireGuardPublicKey, phonePublicKey);
    expect(enrollment.wireGuardPeerPublicKey, serverPublicKey);

    final config = enrollment.toProjectConfig(existingId: 'existing');
    expect(config.id, 'existing');
    expect(config.enabled, isTrue);
    expect(config.wireGuardEnabled, isTrue);
    expect(config.wireGuardPrivateKey, phonePrivateKey);
  });

  test('rejects QR codes that are not complete Codex Bridge enrollments', () {
    expect(
      () => BridgeEnrollment.parse('{"t":"something-else","v":1}'),
      throwsFormatException,
    );
    final missingToken = jsonDecode(enrollmentPayload()) as Map<String, Object?>
      ..remove('k');
    expect(
      () => BridgeEnrollment.parse(jsonEncode(missingToken)),
      throwsFormatException,
    );
  });

  test('parses the compact terminal-friendly enrollment format', () {
    final enrollment = BridgeEnrollment.parse(compactEnrollmentPayload());

    expect(enrollment.name, 'Pixel QR');
    expect(enrollment.baseUrl, bridgeEnrollmentBaseUrl);
    expect(enrollment.token, sharedToken);
    expect(enrollment.wireGuardAddress, '10.14.0.4/32');
    expect(enrollment.wireGuardEndpoint, 'bridge.example.test:51820');
    expect(enrollment.wireGuardPrivateKey, phonePrivateKey);
    expect(enrollment.wireGuardPublicKey, isEmpty);
    expect(enrollment.wireGuardPeerPublicKey, serverPublicKey);
  });

  testWidgets('saves the complete connection immediately after scanning', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final enrollment = BridgeEnrollment.parse(enrollmentPayload());
      ProjectConfig? imported;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () async {
                  imported = await Navigator.of(context).push<ProjectConfig>(
                    MaterialPageRoute(
                      builder: (_) => Scaffold(
                        body: ProjectEditor(
                          scanEnrollment: (_) async => enrollment,
                          wireGuard: const EnrollmentWireGuardBridge(),
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('Configurer'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Configurer'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('preferences-tab-connection')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('scan-enrollment-button')));
      await tester.pumpAndSettle();

      expect(find.byType(ProjectEditor), findsNothing);
      expect(imported, isNotNull);
      expect(imported!.name, 'Pixel QR');
      expect(imported!.baseUrl, 'http://10.14.0.1:8787');
      expect(imported!.token, sharedToken);
      expect(imported!.wireGuardAddress, '10.14.0.4/32');
      expect(imported!.wireGuardEndpoint, 'bridge.example.test:51820');
      expect(imported!.wireGuardPrivateKey, phonePrivateKey);
      expect(imported!.wireGuardPublicKey, phonePublicKey);
      expect(imported!.wireGuardPeerPublicKey, serverPublicKey);
      expect(imported!.wireGuardEnabled, isTrue);
      expect(imported!.enabled, isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
