import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

/// 文本查看器译文与展示状态的纯内存会话缓存（应用重启或重置时自动清空）。
class TextViewerTranslationCache extends ChangeNotifier {
  TextViewerTranslationCache({
    this.maxEntries = defaultMaxEntries,
    this.maxTotalChars = defaultMaxTotalChars,
  });

  static const int defaultMaxEntries = 24;
  static const int defaultMaxTotalChars = 2 * 1024 * 1024;

  final int maxEntries;
  final int maxTotalChars;

  final LinkedHashMap<String, _TextViewerFileEntry> _entries =
      LinkedHashMap<String, _TextViewerFileEntry>();
  final Map<String, _InFlightJob> _inFlight = <String, _InFlightJob>{};

  int _totalChars = 0;
  int _jobToken = 0;
  int _generation = 0;

  @visibleForTesting
  int get entryCount => _entries.length;

  @visibleForTesting
  int get totalChars => _totalChars;

  static String _variantKey(String encoding, String targetLanguage) =>
      '$encoding|$targetLanguage';

  static String _jobKey(
    String fileKey,
    String encoding,
    String targetLanguage,
  ) => '$fileKey|${_variantKey(encoding, targetLanguage)}';

  _TextViewerFileEntry _touchOrCreate(String fileKey) {
    final existing = _entries.remove(fileKey);
    final entry = existing ?? _TextViewerFileEntry();
    _entries[fileKey] = entry;
    return entry;
  }

  void _touchIfPresent(String fileKey) {
    final existing = _entries.remove(fileKey);
    if (existing != null) {
      _entries[fileKey] = existing;
    }
  }

  String? preferredEncoding(String fileKey) {
    final encoding = _entries[fileKey]?.preferredEncoding;
    if (encoding != null) {
      _touchIfPresent(fileKey);
    }
    return encoding;
  }

  void setPreferredEncoding(String fileKey, String encoding) {
    final entry = _touchOrCreate(fileKey);
    if (entry.preferredEncoding == encoding) return;
    entry.preferredEncoding = encoding;
    _evictIfNeeded(protectedKey: fileKey);
    notifyListeners();
  }

  String? translationFor(
    String fileKey, {
    required String encoding,
    required String targetLanguage,
  }) {
    final entry = _entries[fileKey];
    if (entry == null) return null;
    final text = entry.translations[_variantKey(encoding, targetLanguage)];
    if (text != null) {
      _touchIfPresent(fileKey);
    }
    return text;
  }

  bool isShowingTranslation(String fileKey) =>
      _entries[fileKey]?.showingTranslation ?? false;

  void setShowingTranslation(String fileKey, bool showing) {
    final entry = _entries[fileKey];
    if (entry == null) return;
    _touchIfPresent(fileKey);
    if (entry.showingTranslation == showing) return;
    entry.showingTranslation = showing;
    notifyListeners();
  }

  bool isTranslating(
    String fileKey, {
    required String encoding,
    required String targetLanguage,
  }) => _inFlight.containsKey(_jobKey(fileKey, encoding, targetLanguage));

  /// 执行或复用文本翻译任务。支持弹窗关闭后在后台完成并保留结果。
  Future<String?> translate({
    required String fileKey,
    required String encoding,
    required String targetLanguage,
    required Future<String> Function(bool Function() isCurrent) run,
    bool force = false,
  }) {
    final vKey = _variantKey(encoding, targetLanguage);
    final jKey = '$fileKey|$vKey';

    if (!force) {
      final cached = translationFor(
        fileKey,
        encoding: encoding,
        targetLanguage: targetLanguage,
      );
      if (cached != null) return Future<String?>.value(cached);
      final existing = _inFlight[jKey];
      if (existing != null) return existing.future;
    }

    final token = ++_jobToken;
    final generation = _generation;
    bool isCurrent() =>
        generation == _generation && _inFlight[jKey]?.token == token;

    final completer = Completer<String?>();
    _inFlight[jKey] = _InFlightJob(token: token, future: completer.future);
    notifyListeners();

    Future<void>(() async {
      try {
        final result = await run(isCurrent);
        if (!isCurrent()) {
          completer.complete(null);
          return;
        }
        if (result.trim().isEmpty) {
          _inFlight.remove(jKey);
          notifyListeners();
          completer.complete(null);
          return;
        }

        final entry = _touchOrCreate(fileKey);
        final oldLen = entry.translations[vKey]?.length ?? 0;
        entry.translations[vKey] = result;
        final delta = result.length - oldLen;
        entry.totalChars += delta;
        _totalChars += delta;
        entry.showingTranslation = true;
        _evictIfNeeded(protectedKey: fileKey);
        _inFlight.remove(jKey);
        notifyListeners();
        completer.complete(result);
      } catch (error, stackTrace) {
        if (isCurrent()) {
          _inFlight.remove(jKey);
          notifyListeners();
        }
        completer.completeError(error, stackTrace);
      }
    });

    return completer.future;
  }

  void clear() {
    _generation++;
    if (_entries.isEmpty && _inFlight.isEmpty) return;
    _entries.clear();
    _inFlight.clear();
    _totalChars = 0;
    notifyListeners();
  }

  void _evictIfNeeded({required String protectedKey}) {
    while (_entries.length > maxEntries || _totalChars > maxTotalChars) {
      String? victim;
      for (final key in _entries.keys) {
        if (key != protectedKey) {
          victim = key;
          break;
        }
      }
      if (victim == null) break;
      final removed = _entries.remove(victim);
      if (removed != null) {
        _totalChars -= removed.totalChars;
      }
    }
  }
}

class _TextViewerFileEntry {
  String? preferredEncoding;
  bool showingTranslation = false;
  final Map<String, String> translations = <String, String>{};
  int totalChars = 0;
}

class _InFlightJob {
  const _InFlightJob({required this.token, required this.future});

  final int token;
  final Future<String?> future;
}
