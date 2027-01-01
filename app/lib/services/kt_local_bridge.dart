import 'dart:io';

import 'package:flutter/services.dart';

class KtLocalSession {
  final String endpoint;
  final String username;
  final String sessionToken;
  final String authScheme;
  final List<String> capabilities;

  const KtLocalSession({
    required this.endpoint,
    required this.username,
    required this.sessionToken,
    this.authScheme = 'basic',
    this.capabilities = const [],
  });
}

class KtLocalBridgeException implements Exception {
  final String status;
  final String message;

  const KtLocalBridgeException(this.status, this.message);

  @override
  String toString() => message;
}

/// Dart wrapper around the Android `kikoeta/kt_local` Binder bridge.
class KtLocalBridge {
  KtLocalBridge._() {
    if (Platform.isAndroid) {
      _channel.setMethodCallHandler(_handleCallback);
    }
  }

  static final KtLocalBridge instance = KtLocalBridge._();
  static const MethodChannel _channel = MethodChannel('kikoeta/kt_local');

  final List<VoidCallback> _disconnectListeners = [];

  void addDisconnectListener(VoidCallback listener) {
    _disconnectListeners.add(listener);
  }

  void removeDisconnectListener(VoidCallback listener) {
    _disconnectListeners.remove(listener);
  }

  Future<dynamic> _handleCallback(MethodCall call) async {
    if (call.method == 'onDisconnected') {
      for (final listener in List<VoidCallback>.of(_disconnectListeners)) {
        listener();
      }
    }
  }

  Future<bool> isInstalled() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('isInstalled') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<KtLocalSession> connect() async {
    if (!Platform.isAndroid) {
      throw const KtLocalBridgeException(
        'unsupported',
        'Local Android IPC is only available on Android',
      );
    }
    final raw = await _channel.invokeMapMethod<String, dynamic>('connect');
    if (raw == null) {
      throw const KtLocalBridgeException(
        'engine_error',
        'Empty handshake response from local kikoeta-transl',
      );
    }
    final status = raw['status']?.toString() ?? 'engine_error';
    if (status != 'ok') {
      final error = raw['errorMessage']?.toString().trim();
      throw KtLocalBridgeException(
        status,
        error?.isNotEmpty == true ? error! : 'Local handshake failed: $status',
      );
    }
    final endpoint = raw['endpoint']?.toString() ?? '';
    final token = raw['sessionToken']?.toString() ?? '';
    if (endpoint.isEmpty || token.isEmpty) {
      throw const KtLocalBridgeException(
        'engine_error',
        'Local handshake returned empty endpoint or session token',
      );
    }
    final rawCaps = raw['capabilities'];
    return KtLocalSession(
      endpoint: endpoint,
      username: raw['username']?.toString().isNotEmpty == true
          ? raw['username'].toString()
          : 'local',
      sessionToken: token,
      authScheme: raw['authScheme']?.toString() ?? 'basic',
      capabilities: rawCaps is List
          ? rawCaps.map((item) => item.toString()).toList()
          : const [],
    );
  }

  Future<void> setKeepAlive(bool active, {String reason = 'dictation'}) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setKeepAlive', {
        'active': active,
        'reason': reason,
      });
    } catch (_) {}
  }

  Future<void> disconnect() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('disconnect');
    } catch (_) {}
  }
}
