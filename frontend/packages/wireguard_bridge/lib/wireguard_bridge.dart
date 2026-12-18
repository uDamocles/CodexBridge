import 'package:flutter/services.dart';

class WireGuardKeyPair {
  const WireGuardKeyPair({required this.privateKey, required this.publicKey});

  final String privateKey;
  final String publicKey;
}

class WireGuardBridge {
  const WireGuardBridge();

  static const _channel = MethodChannel('dev.codexbridge/wireguard');

  Future<WireGuardKeyPair> generateKeyPair() async {
    final result = await _channel.invokeMapMethod<String, String>(
      'generateKeyPair',
    );
    if (result == null) throw StateError('La génération des clés a échoué.');
    return WireGuardKeyPair(
      privateKey: result['privateKey'] ?? '',
      publicKey: result['publicKey'] ?? '',
    );
  }

  Future<String> derivePublicKey(String privateKey) async =>
      (await _channel.invokeMethod<String>('derivePublicKey', {
        'privateKey': privateKey,
      })) ??
      '';

  Future<void> connect({
    required String privateKey,
    required String peerPublicKey,
    required String endpoint,
    required String address,
  }) => _channel.invokeMethod<void>('up', {
    'privateKey': privateKey,
    'peerPublicKey': peerPublicKey,
    'endpoint': endpoint,
    'address': address,
  });

  Future<void> disconnect() => _channel.invokeMethod<void>('down');

  Future<bool> isConnected() async =>
      await _channel.invokeMethod<bool>('status') ?? false;
}
