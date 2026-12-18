import 'localization/bridge_language.dart';

import 'dart:convert';

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'models.dart';

const bridgeEnrollmentKind = 'codex-bridge-phone';
const bridgeEnrollmentBaseUrl = 'http://10.14.0.1:8787';

class BridgeEnrollment {
  const BridgeEnrollment({
    required this.name,
    required this.baseUrl,
    required this.token,
    required this.wireGuardAddress,
    required this.wireGuardEndpoint,
    required this.wireGuardPrivateKey,
    required this.wireGuardPublicKey,
    required this.wireGuardPeerPublicKey,
  });

  final String name;
  final String baseUrl;
  final String token;
  final String wireGuardAddress;
  final String wireGuardEndpoint;
  final String wireGuardPrivateKey;
  final String wireGuardPublicKey;
  final String wireGuardPeerPublicKey;

  factory BridgeEnrollment.parse(String rawValue) {
    if (rawValue.startsWith('CB2:')) {
      return BridgeEnrollment._parseCompact(rawValue.substring(4));
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(rawValue);
    } on FormatException {
      throw const FormatException(
        'Ce QR code ne contient pas une configuration Codex Bridge.',
      );
    }
    if (decoded is! Map<String, Object?> ||
        decoded['t'] != bridgeEnrollmentKind ||
        decoded['v'] != 1) {
      throw const FormatException(
        'Ce QR code n’est pas un enrôlement Codex Bridge compatible.',
      );
    }
    final values = decoded;

    String requiredValue(String key, String label) {
      final value = values[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('$label est absent du QR code.');
      }
      return value.trim();
    }

    final enrollment = BridgeEnrollment(
      name: requiredValue('n', 'Le nom de l’appareil'),
      baseUrl: requiredValue('u', 'L’URL du Bridge'),
      token: requiredValue('k', 'Le jeton partagé'),
      wireGuardAddress: requiredValue('a', 'L’adresse WireGuard'),
      wireGuardEndpoint: requiredValue('e', 'L’endpoint WireGuard'),
      wireGuardPrivateKey: requiredValue('x', 'La clé privée de l’appareil'),
      wireGuardPublicKey: requiredValue('y', 'La clé publique de l’appareil'),
      wireGuardPeerPublicKey: requiredValue('s', 'La clé publique du serveur'),
    );
    enrollment._validate();
    return enrollment;
  }

  factory BridgeEnrollment._parseCompact(String encodedPayload) {
    final Uint8List payload;
    try {
      payload = base64Url.decode(base64Url.normalize(encodedPayload));
    } on FormatException {
      throw const FormatException(
        'Ce QR code Codex Bridge compact est endommagé.',
      );
    }
    var offset = 0;

    String readText(String label) {
      if (offset >= payload.length) {
        throw FormatException('$label est absent du QR code.');
      }
      final length = payload[offset++];
      if (length == 0 || offset + length > payload.length) {
        throw FormatException('$label est incomplet dans le QR code.');
      }
      try {
        final value = utf8.decode(payload.sublist(offset, offset + length));
        offset += length;
        return value;
      } on FormatException {
        throw FormatException('$label est illisible dans le QR code.');
      }
    }

    final name = readText('Le nom de l’appareil');
    final endpoint = readText('L’endpoint WireGuard');
    if (offset >= payload.length) {
      throw const FormatException(
        'L’adresse WireGuard est absente du QR code.',
      );
    }
    final host = payload[offset++];
    final token = readText('Le jeton partagé');
    if (payload.length - offset != 64) {
      throw const FormatException(
        'Les clés WireGuard sont incomplètes dans le QR code.',
      );
    }
    final privateKey = base64Encode(payload.sublist(offset, offset + 32));
    offset += 32;
    final serverPublicKey = base64Encode(payload.sublist(offset, offset + 32));
    final enrollment = BridgeEnrollment(
      name: name,
      baseUrl: bridgeEnrollmentBaseUrl,
      token: token,
      wireGuardAddress: '10.14.0.$host/32',
      wireGuardEndpoint: endpoint,
      wireGuardPrivateKey: privateKey,
      wireGuardPublicKey: '',
      wireGuardPeerPublicKey: serverPublicKey,
    );
    enrollment._validate();
    return enrollment;
  }

  void _validate() {
    final uri = Uri.tryParse(baseUrl);
    if (uri == null ||
        !uri.hasAuthority ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const FormatException(
        'L’URL du Bridge contenue dans le QR code est invalide.',
      );
    }
    if (token.length < 32) {
      throw const FormatException(
        'Le jeton partagé contenu dans le QR code est invalide.',
      );
    }
    final addressMatch = RegExp(r'^10\.14\.0\.(\d{1,3})/32$')
        .firstMatch(wireGuardAddress);
    final host = addressMatch == null
        ? null
        : int.tryParse(addressMatch.group(1)!);
    if (host == null || host < 2 || host > 254) {
      throw const FormatException(
        'L’adresse WireGuard contenue dans le QR code est invalide.',
      );
    }
    final separator = wireGuardEndpoint.lastIndexOf(':');
    final port = separator < 0
        ? null
        : int.tryParse(wireGuardEndpoint.substring(separator + 1));
    if (separator <= 0 || port == null || port < 1 || port > 65535) {
      throw const FormatException(
        'L’endpoint WireGuard contenu dans le QR code est invalide.',
      );
    }
    final keyPattern = RegExp(r'^[A-Za-z0-9+/]{43}=$');
    if (!keyPattern.hasMatch(wireGuardPrivateKey) ||
        (wireGuardPublicKey.isNotEmpty &&
            !keyPattern.hasMatch(wireGuardPublicKey)) ||
        !keyPattern.hasMatch(wireGuardPeerPublicKey)) {
      throw const FormatException(
        'Une clé WireGuard contenue dans le QR code est invalide.',
      );
    }
  }

  ProjectConfig toProjectConfig({String? existingId}) => ProjectConfig(
    id: existingId ?? 'bridge-${DateTime.now().microsecondsSinceEpoch}',
    name: name,
    baseUrl: baseUrl,
    token: token,
    enabled: true,
    wireGuardEnabled: true,
    wireGuardAddress: wireGuardAddress,
    wireGuardEndpoint: wireGuardEndpoint,
    wireGuardPrivateKey: wireGuardPrivateKey,
    wireGuardPublicKey: wireGuardPublicKey,
    wireGuardPeerPublicKey: wireGuardPeerPublicKey,
  );
}

Future<BridgeEnrollment?> scanBridgeEnrollment(BuildContext context) =>
    Navigator.of(context).push<BridgeEnrollment>(
      MaterialPageRoute(builder: (_) => const BridgeEnrollmentScannerPage()),
    );

class BridgeEnrollmentScannerPage extends StatefulWidget {
  const BridgeEnrollmentScannerPage({super.key});

  @override
  State<BridgeEnrollmentScannerPage> createState() =>
      _BridgeEnrollmentScannerPageState();
}

class _BridgeEnrollmentScannerPageState
    extends State<BridgeEnrollmentScannerPage> {
  final MobileScannerController controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
    autoZoom: true,
  );
  bool finishing = false;
  DateTime? lastInvalidNotice;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _detect(BarcodeCapture capture) async {
    if (finishing) return;
    for (final barcode in capture.barcodes) {
      final rawValue = barcode.rawValue;
      if (rawValue == null || rawValue.isEmpty) continue;
      try {
        final enrollment = BridgeEnrollment.parse(rawValue);
        finishing = true;
        await controller.stop();
        if (mounted) Navigator.of(context).pop(enrollment);
        return;
      } on FormatException catch (error) {
        final now = DateTime.now();
        if (lastInvalidNotice != null &&
            now.difference(lastInvalidNotice!) < const Duration(seconds: 2)) {
          continue;
        }
        lastInvalidNotice = now;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.tr(error.message.toString()))),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      foregroundColor: Colors.white,
      backgroundColor: Colors.black,
      title: Text(context.tr('Scanner la configuration')),
    ),
    body: Stack(
      fit: StackFit.expand,
      children: [
        MobileScanner(controller: controller, onDetect: _detect),
        Center(
          child: Container(
            width: 280,
            height: 280,
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFF58D6C6), width: 4),
              borderRadius: BorderRadius.circular(24),
            ),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: SafeArea(
            minimum: EdgeInsets.all(24),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Color(0xCC000000),
                borderRadius: BorderRadius.all(Radius.circular(18)),
              ),
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  context.tr(
                    'Visez le QR code affiché par « codex-bridge dashboard ». '
                    'La connexion et les clés seront importées automatiquement.',
                  ),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white, height: 1.35),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
