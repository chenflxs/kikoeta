import 'dart:io';

import 'package:flutter/services.dart';

/// Android optional external download storage (`Documents/kikoeta`).
///
/// Downloads stay inside app-private storage by default. When the user opts in,
/// this bridge checks/requests external storage access and prepares
/// `Documents/kikoeta` (with `.nomedia`).
class AndroidDownloadStorage {
  AndroidDownloadStorage._();

  static final AndroidDownloadStorage instance = AndroidDownloadStorage._();

  static const settingKey = 'android_external_downloads';
  static const relativePath = 'Documents/kikoeta';
  static const channelName = 'kikoeta/download_storage';

  static const _channel = MethodChannel(channelName);

  Future<bool> hasPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('hasPermission') == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('requestPermission') == true;
    } catch (_) {
      return false;
    }
  }

  Future<String?> resolveExternalVoiceDir() async {
    if (!Platform.isAndroid) return null;
    try {
      final path = await _channel.invokeMethod<String>(
        'resolveExternalVoiceDir',
      );
      if (path == null || path.isEmpty) return null;
      return path;
    } catch (_) {
      return null;
    }
  }
}
