import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';

import '../data.dart';
import '../l10n/app_language.dart';
import '../l10n/translation_language.dart';
import 'api_service.dart';
import 'app_paths.dart';
import 'settings_store.dart';
import 'lyrics_library_remote_client.dart';
import '../src/rust/api/textcodec.dart';
import '../l10n/strings.dart';

String _normalizeRelative(String value) => value
    .replaceAll('\\', '/')
    .replaceAll(RegExp(r'^/+'), '')
    .replaceAll(RegExp(r'/+'), '/');

const _translatedSuffixes = {
  'zh-cn': 'zh-CN',
  'zh-tw': 'zh-TW',
  'en': 'en',
  'ja': 'ja',
  'ru': 'ru',
  'tl': 'tl', // Imported translation with no known target language.
};

class LyricsLibraryRecord {
  final String workId;
  final String relativePath;
  final bool isAi;
  final bool isTranslated;
  final bool online;
  final String remoteUrl;
  final int fileCount;
  const LyricsLibraryRecord({
    required this.workId,
    required this.relativePath,
    this.isAi = false,
    this.isTranslated = false,
    this.online = false,
    this.remoteUrl = '',
    this.fileCount = 0,
  });

  Map<String, dynamic> toJson() => {
    'workId': workId,
    'relativePath': relativePath,
    'isAi': isAi,
    if (isTranslated) 'isTranslated': true,
    'online': online,
    if (remoteUrl.isNotEmpty) 'remoteUrl': remoteUrl,
    if (online) 'fileCount': fileCount,
  };

  factory LyricsLibraryRecord.fromJson(Map<String, dynamic> json) {
    final storedId = (json['workId'] as String? ?? '').toUpperCase();
    final relativePath = _normalizeRelative(
      json['relativePath'] as String? ?? '',
    );
    // Older ZIP imports could use the full translated folder as the index key.
    final baseId = storedId.contains('-')
        ? LyricsLibraryService._workIdFromName(storedId)
        : null;
    final workId =
        baseId != null &&
            LyricsLibraryService.translatedDirectoryName(baseId, storedId) !=
                null
        ? baseId
        : storedId;
    return LyricsLibraryRecord(
      workId: workId,
      relativePath: relativePath,
      isAi: json['isAi'] == true,
      isTranslated:
          json['isTranslated'] == true ||
          LyricsLibraryService.translatedDirectoryName(
                workId,
                relativePath.split('/').last,
              ) !=
              null,
      online: json['online'] == true || json['isOnline'] == true,
      remoteUrl: json['remoteUrl'] as String? ?? '',
      fileCount: json['fileCount'] is num
          ? (json['fileCount'] as num).toInt()
          : 0,
    );
  }
}

class LyricsLibraryFile {
  final String workId;
  final String relativePath;
  final String name;
  final String extension;
  final String absolutePath;
  final bool isTranslated;
  final int score;
  const LyricsLibraryFile({
    required this.workId,
    required this.relativePath,
    required this.name,
    required this.extension,
    required this.absolutePath,
    this.isTranslated = false,
    this.score = 0,
  });
}

/// Compatibility name used by translation and player integrations.
typedef LyricsLibraryEntry = LyricsLibraryFile;

class LyricsTranslationInput {
  final String workId;
  final String relativePath;
  final String extension;
  final String sourceText;
  final List<LyricLine> lines;
  const LyricsTranslationInput({
    required this.workId,
    required this.relativePath,
    required this.extension,
    required this.sourceText,
    required this.lines,
  });
}

enum LyricsImportConflict { skip, overwrite, cancel }

enum LyricsLibraryStatus { none, local, online, ai, translated }

class RemoteLibrarySource {
  final String url;
  final String token;
  final int workCount;

  bool get hasToken => token.isNotEmpty;

  const RemoteLibrarySource({
    required this.url,
    this.token = '',
    this.workCount = 0,
  });
}

class LyricsImportProgress {
  final String phase;
  final int current;
  final int total;
  final String? currentPath;

  const LyricsImportProgress({
    required this.phase,
    required this.current,
    required this.total,
    this.currentPath,
  });

  double? get value => total > 0 ? (current / total).clamp(0.0, 1.0) : null;
}

class _ArchiveBudget {
  // 大型前置包会包含一万多个子 ZIP，每个子包又有多条歌词/目录记录。
  // 例如 16347 部的实包共 142400 条目，原来的 10 万上限会静默截断。
  // 内容展开量仍受 2 GiB 限制，避免提高条目数后放宽压缩炸弹防护。
  static const maxEntries = 250000;
  static const maxExpandedBytes = 2 * 1024 * 1024 * 1024;
  int entries = 0;
  int expandedBytes = 0;

  bool accept(ArchiveFile entry) {
    entries++;
    expandedBytes += entry.size;
    return entries <= maxEntries && expandedBytes <= maxExpandedBytes;
  }
}

/// ZIP 中央目录里保存的原始文件名。ZIP 规范只有在 bit 11 置位时才保证
/// 文件名为 UTF-8；不少旧的日系/中文资源包会直接写入 GBK 或 Shift_JIS。
class _ZipEntryName {
  final List<int> bytes;
  final bool isUtf8;

  const _ZipEntryName(this.bytes, this.isUtf8);
}

class _ZipCentralDirectory {
  final int offset;
  final int size;

  const _ZipCentralDirectory(this.offset, this.size);
}

/// 本地歌词库。文件系统负责内容，SettingsStore 只保存作品目录索引。
class LyricsLibraryService {
  LyricsLibraryService._({
    this._rootPath,
    String? Function(String)? readSetting,
    void Function(String, String)? writeSetting,
    this._onFileScan,
    this._onIndexEncoding,
    this._zipNameDecoder,
  }) : _readSetting = readSetting ?? SettingsStore.get,
       _writeSetting = writeSetting ?? SettingsStore.set;

  @visibleForTesting
  factory LyricsLibraryService.forTesting({
    required String rootPath,
    required String? Function(String) readSetting,
    required void Function(String, String) writeSetting,
    void Function(String)? onFileScan,
    void Function()? onIndexEncoding,
  }) => LyricsLibraryService._(
    rootPath: rootPath,
    readSetting: readSetting,
    writeSetting: writeSetting,
    onFileScan: onFileScan,
    onIndexEncoding: onIndexEncoding,
  );
  static final instance = LyricsLibraryService._();
  static const _key = 'lyrics_library_entries';
  static const _remoteSourcesKey = 'lyrics_library_remote_sources';
  static const _remoteTokensKey = 'lyrics_library_remote_tokens';
  static const _sourceRequestGap = Duration(seconds: 2);
  static const _globalRequestGap = Duration(milliseconds: 300);
  static const supportedExtensions = {
    '.lrc',
    '.txt',
    '.srt',
    '.vtt',
    '.ass',
    '.ssa',
  };
  // 歌词库作品号只接受 RJ、VJ、BJ 前缀加数字。
  static final _workIdPattern = RegExp(
    r'^(?:RJ|VJ|BJ)\d+$',
    caseSensitive: false,
  );
  // Android/Linux 的单个文件名最多 255 字节。使用更保守的长度，给
  // 其它文件系统和后续生成的路径保留空间。
  static const _maxPathPartBytes = 120;

  List<LyricsLibraryRecord> _records = [];
  List<String> _remoteUrls = [];
  Map<String, String> _remoteTokens = {};
  bool _loaded = false;
  int _indexEpoch = 0;
  Future<void>? _loading;
  final String? _rootPath;
  final String? Function(String) _readSetting;
  final void Function(String, String) _writeSetting;
  final void Function(String)? _onFileScan;
  final void Function()? _onIndexEncoding;
  final Future<List<String?>> Function(List<_ZipEntryName>)? _zipNameDecoder;
  Future<String>? _rootFuture;
  Future<void> _saveTail = Future.value();
  final Map<String, List<LyricsLibraryRecord>> _recordsByWorkId = {};
  List<LyricsLibraryRecord>? _orderedRecords;
  static const fileCacheWorkLimit = 128;
  static const fileCacheEntryLimit = 8192;
  final Map<String, List<LyricsLibraryFile>> _fileCache = {};
  final Map<String, Future<List<LyricsLibraryFile>>> _pendingFileScans = {};
  final Map<String, Future<bool>> _pendingOnlineDownloads = {};
  int _cachedFileCount = 0;

  void _rebuildRecordIndex() {
    _recordsByWorkId.clear();
    for (final record in _records) {
      (_recordsByWorkId[record.workId] ??= []).add(record);
    }
    _orderedRecords = null;
  }

  List<LyricsLibraryRecord> _workRecords(String id) =>
      _recordsByWorkId[id] ?? const [];

  void _invalidateFiles([Set<String>? workIds]) {
    if (workIds == null) {
      _fileCache.clear();
      _pendingFileScans.clear();
      _cachedFileCount = 0;
      return;
    }
    for (final id in workIds) {
      _cachedFileCount -= _fileCache.remove(id)?.length ?? 0;
      _pendingFileScans.remove(id);
    }
  }

  void _cacheFiles(String id, List<LyricsLibraryFile> files) {
    if (files.length > fileCacheEntryLimit) return;
    _cachedFileCount -= _fileCache.remove(id)?.length ?? 0;
    _fileCache[id] = files;
    _cachedFileCount += files.length;
    while (_fileCache.length > fileCacheWorkLimit ||
        _cachedFileCount > fileCacheEntryLimit) {
      _cachedFileCount -= _fileCache.remove(_fileCache.keys.first)!.length;
    }
  }

  final ValueNotifier<int> _revision = ValueNotifier(0);
  Future<void> _indexRequestTail = Future.value();
  final Map<(String, String), Future<List<RemoteLibraryWork>>>
  _pendingIndexRequests = {};
  final Map<String, DateTime> _lastSourceRequestAt = {};
  DateTime? _lastIndexRequestAt;

  ValueListenable<int> get revision => _revision;

  void _notifyChanged() => _revision.value++;

  /// Drop the in-memory copy after the application settings database is reset.
  void resetIndexCache() {
    _indexEpoch++;
    _records = [];
    _remoteUrls = [];
    _remoteTokens = {};
    _loaded = false;
    _loading = null;
    _rebuildRecordIndex();
    _invalidateFiles();
    _notifyChanged();
  }

  Future<String> get root => _rootFuture ??= _resolveRoot();

  Future<String> _resolveRoot() async {
    if (_rootPath != null) {
      await Directory(_rootPath).create(recursive: true);
      return _rootPath;
    }
    // Windows 便携版的歌词库与 kikoeta.exe 同级，避免落到 kikoeta_data。
    final parent = Platform.isWindows
        ? File(Platform.resolvedExecutable).parent.path
        : await AppPaths.dataDir();
    final dir = '$parent${Platform.pathSeparator}lyrics';
    await Directory(dir).create(recursive: true);
    return dir;
  }

  Future<void> _load() async {
    if (_loaded) return;
    if (_loading != null) return _loading;
    final epoch = _indexEpoch;
    final loading = _loadIndex(epoch);
    _loading = loading;
    try {
      await loading;
      if (epoch == _indexEpoch && identical(_loading, loading)) {
        _loaded = true;
      }
    } finally {
      if (identical(_loading, loading)) _loading = null;
    }
  }

  Future<void> _loadIndex(int epoch) async {
    var records = <LyricsLibraryRecord>[];
    final raw = _readSetting(_key);
    if (raw != null && raw.isNotEmpty) {
      try {
        records = await _decodeLibraryRecordsInBackground(raw);
      } catch (_) {}
    }
    if (epoch != _indexEpoch) return;
    _records = records;
    _rebuildRecordIndex();

    // Older installations only stored the URL on each online record and the
    // last connected URL. Keep that order when creating the source list.
    void addRemoteUrl(String value) {
      try {
        final url = LyricsLibraryRemoteClient.normalizeBaseUrl(
          value,
        ).toString();
        if (!_remoteUrls.contains(url)) _remoteUrls.add(url);
      } catch (_) {}
    }

    final storedSources = _readSetting(_remoteSourcesKey);
    if (storedSources != null && storedSources.isNotEmpty) {
      try {
        for (final value
            in (jsonDecode(storedSources) as List).whereType<String>()) {
          addRemoteUrl(value);
        }
      } catch (_) {}
    } else {
      final indexedUrls = _records
          .where((record) => record.online && record.remoteUrl.isNotEmpty)
          .map((record) => record.remoteUrl)
          .toSet();
      for (final url in indexedUrls) {
        addRemoteUrl(url);
      }
      final lastUrl = _readSetting('lyrics_library_remote_last_url');
      if (lastUrl != null && lastUrl.isNotEmpty) addRemoteUrl(lastUrl);
      if (_remoteUrls.isNotEmpty) _saveRemoteUrls();
    }

    final allowedUrls = _remoteUrls.toSet();
    final tokens = <String, String>{};
    final storedTokens = _readSetting(_remoteTokensKey);
    if (storedTokens != null && storedTokens.isNotEmpty) {
      try {
        final decoded = jsonDecode(storedTokens);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            if (entry.key is! String || entry.value is! String) continue;
            try {
              final url = LyricsLibraryRemoteClient.normalizeBaseUrl(
                entry.key as String,
              ).toString();
              final token = LyricsLibraryRemoteClient.normalizeToken(
                entry.value as String,
              );
              if (token.isNotEmpty && allowedUrls.contains(url)) {
                tokens[url] = token;
              }
            } catch (_) {}
          }
        }
      } catch (_) {}
    }
    _remoteTokens = tokens;
  }

  Future<void> _save({Set<String>? changedWorkIds}) {
    _rebuildRecordIndex();
    _invalidateFiles(changedWorkIds);
    final epoch = _indexEpoch;
    final snapshot = List<LyricsLibraryRecord>.of(_records);
    final save = _saveTail.then((_) async {
      if (epoch != _indexEpoch) return;
      final encoding = _encodeLibraryRecordsInBackground(snapshot);
      _onIndexEncoding?.call();
      final encoded = await encoding;
      if (epoch != _indexEpoch) return;
      _writeSetting(_key, encoded);
    });
    _saveTail = save.then<void>((_) {}, onError: (_) {});
    return save;
  }

  void _saveRemoteUrls() =>
      _writeSetting(_remoteSourcesKey, jsonEncode(_remoteUrls));

  void _saveRemoteTokens() =>
      _writeSetting(_remoteTokensKey, jsonEncode(_remoteTokens));

  String _tokenForRemoteUrl(String url) => _remoteTokens[url] ?? '';

  void _setRemoteToken(String url, String token) {
    final normalized = LyricsLibraryRemoteClient.normalizeToken(token);
    if (normalized.isEmpty) {
      if (_remoteTokens.remove(url) != null) _saveRemoteTokens();
    } else if (_remoteTokens[url] != normalized) {
      _remoteTokens[url] = normalized;
      _saveRemoteTokens();
    }
  }

  List<LyricsLibraryRecord> _orderedOnlineRecords(
    Iterable<LyricsLibraryRecord> records,
  ) {
    final bySource = <String, List<LyricsLibraryRecord>>{};
    for (final record in records.where((record) => record.online)) {
      (bySource[record.remoteUrl] ??= []).add(record);
    }
    final ordered = <LyricsLibraryRecord>[];
    for (final url in _remoteUrls) {
      final group = bySource.remove(url);
      if (group != null) ordered.addAll(group);
    }
    for (final group in bySource.values) {
      ordered.addAll(group);
    }
    return ordered;
  }

  Future<List<LyricsLibraryRecord>> records() async {
    await _load();
    return _orderedRecords ??= List.unmodifiable([
      ..._records.where((record) => !record.online),
      ..._orderedOnlineRecords(_records),
    ]);
  }

  Future<List<String>> remoteLibraryUrls() async {
    await _load();
    return List.unmodifiable(_remoteUrls);
  }

  Future<List<RemoteLibrarySource>> remoteLibrarySources() async {
    await _load();
    final counts = <String, Set<String>>{};
    for (final record in _records) {
      if (!record.online || record.remoteUrl.isEmpty) continue;
      (counts[record.remoteUrl] ??= <String>{}).add(record.workId);
    }
    return List.unmodifiable([
      for (final url in _remoteUrls)
        RemoteLibrarySource(
          url: url,
          token: _tokenForRemoteUrl(url),
          workCount: counts[url]?.length ?? 0,
        ),
    ]);
  }

  Future<void> setRemoteLibraryOrder(List<String> urls) async {
    await _load();
    if (urls.length != _remoteUrls.length ||
        urls.toSet().length != urls.length ||
        !urls.toSet().containsAll(_remoteUrls)) {
      throw ArgumentError(
        appL10n.lyricsLibraryServiceSetRemoteLibraryOrderArgumentError,
      );
    }
    _remoteUrls = List.of(urls);
    _orderedRecords = null;
    _saveRemoteUrls();
    _notifyChanged();
  }

  Future<void> removeRemoteLibrary(String value) async {
    await _load();
    final url = LyricsLibraryRemoteClient.normalizeBaseUrl(value).toString();
    if (!_remoteUrls.remove(url)) {
      throw StateError(
        appL10n.lyricsLibraryServiceRemoveRemoteLibraryStateError,
      );
    }
    _records.removeWhere((record) => record.online && record.remoteUrl == url);
    _saveRemoteUrls();
    if (_remoteTokens.remove(url) != null) _saveRemoteTokens();
    if (await lastRemoteUrl == url) {
      _writeSetting(
        'lyrics_library_remote_last_url',
        _remoteUrls.isEmpty ? '' : _remoteUrls.first,
      );
    }
    await _save();
    _notifyChanged();
  }

  Future<String> get lastRemoteUrl async =>
      _readSetting('lyrics_library_remote_last_url') ?? '';

  Future<RemoteLibraryQuota?> fetchRemoteLibraryQuota(String url) async {
    await _load();
    final normalized = LyricsLibraryRemoteClient.normalizeBaseUrl(url).toString();
    return LyricsLibraryRemoteClient.fetchQuota(
      normalized,
      token: _tokenForRemoteUrl(normalized),
    );
  }

  /// Serializes index requests, coalesces overlapping requests to the same
  /// source, and spaces repeat requests without skipping an explicit refresh.
  Future<List<RemoteLibraryWork>> _fetchRemoteWorks(
    String url, {
    String? token,
  }) {
    final effectiveToken = LyricsLibraryRemoteClient.normalizeToken(
      token ?? _tokenForRemoteUrl(url),
    );
    final key = (url, effectiveToken);
    final pending = _pendingIndexRequests[key];
    if (pending != null) return pending;
    final request = _indexRequestTail.then((_) async {
      var next = DateTime.now();
      final lastGlobal = _lastIndexRequestAt;
      if (lastGlobal != null) {
        final allowed = lastGlobal.add(_globalRequestGap);
        if (allowed.isAfter(next)) next = allowed;
      }
      final lastSource = _lastSourceRequestAt[url];
      if (lastSource != null) {
        final allowed = lastSource.add(_sourceRequestGap);
        if (allowed.isAfter(next)) next = allowed;
      }
      final delay = next.difference(DateTime.now());
      if (delay > Duration.zero) await Future.delayed(delay);
      final started = DateTime.now();
      _lastIndexRequestAt = started;
      _lastSourceRequestAt[url] = started;
      return LyricsLibraryRemoteClient.fetchWorks(url, token: effectiveToken);
    });
    _pendingIndexRequests[key] = request;
    _indexRequestTail = request.then<void>((_) {}, onError: (_) {});
    request.then(
      (_) {
        _pendingIndexRequests.remove(key);
      },
      onError: (_) {
        _pendingIndexRequests.remove(key);
      },
    );
    return request;
  }

  Future<void> _replaceRemoteIndex(
    String url, {
    bool register = false,
    String? tokenOverride,
    bool Function()? shouldCancel,
  }) async {
    final works = await _fetchRemoteWorks(url, token: tokenOverride);
    if (shouldCancel?.call() ?? false) return;
    final localWorkIds = _records
        .where((record) => !record.online)
        .map((record) => record.workId)
        .toSet();
    final addedWorkIds = <String>{};
    _records.removeWhere((record) => record.online && record.remoteUrl == url);
    for (final work in works) {
      if (localWorkIds.contains(work.workId) ||
          !addedWorkIds.add(work.workId)) {
        continue;
      }
      _records.add(
        LyricsLibraryRecord(
          workId: work.workId,
          relativePath: work.workId,
          isAi: work.isAi,
          isTranslated: work.isTranslated,
          online: true,
          remoteUrl: url,
          fileCount: work.fileCount,
        ),
      );
    }
    if (tokenOverride != null) {
      _setRemoteToken(url, tokenOverride);
    }
    if (register) {
      if (!_remoteUrls.contains(url)) {
        _remoteUrls.add(url);
        _saveRemoteUrls();
      }
      _writeSetting('lyrics_library_remote_last_url', url);
    }
    await _save();
    _notifyChanged();
  }

  /// Reloads remote library sources/tokens from settings (e.g. after WebDAV
  /// sync or backup import) and prunes stale online records whose source URL
  /// is no longer configured.
  Future<void> reloadRemoteConfig() async {
    resetIndexCache();
    await _load();
    final allowed = _remoteUrls.toSet();
    final before = _records.length;
    _records.removeWhere(
      (record) => record.online && !allowed.contains(record.remoteUrl),
    );
    if (_records.length != before) {
      await _save();
    }
    _notifyChanged();
  }

  /// Fetches a broadcast index and records remote work metadata without
  /// downloading lyric files. Local works always take precedence.
  Future<List<LyricsLibraryRecord>> connectRemoteLibrary(
    String value, {
    String? token,
  }) async {
    await _load();
    final url = LyricsLibraryRemoteClient.normalizeBaseUrl(value).toString();
    if (_remoteUrls.contains(url)) {
      throw StateError(appL10n.lyricsLibraryRemoteDuplicateUrl);
    }
    await _replaceRemoteIndex(url, register: true, tokenOverride: token);
    return records();
  }

  Future<List<LyricsLibraryRecord>> updateRemoteLibraryToken(
    String value,
    String token, {
    bool refresh = false,
  }) async {
    await _load();
    final url = LyricsLibraryRemoteClient.normalizeBaseUrl(value).toString();
    if (!_remoteUrls.contains(url)) {
      throw StateError(
        appL10n.lyricsLibraryServiceRemoveRemoteLibraryStateError,
      );
    }
    final normalized = LyricsLibraryRemoteClient.normalizeToken(token);
    if (refresh) {
      await _replaceRemoteIndex(url, tokenOverride: normalized);
    } else {
      _setRemoteToken(url, normalized);
      _notifyChanged();
    }
    return records();
  }

  Future<List<LyricsLibraryRecord>> refreshRemoteLibrary(String value) async {
    await _load();
    final url = LyricsLibraryRemoteClient.normalizeBaseUrl(value).toString();
    if (!_remoteUrls.contains(url)) {
      throw StateError(
        appL10n.lyricsLibraryServiceRemoveRemoteLibraryStateError,
      );
    }
    await _replaceRemoteIndex(url);
    return records();
  }

  Future<List<LyricsLibraryRecord>> refreshRemoteLibraries({
    bool Function()? shouldCancel,
  }) async {
    await _load();
    final urls = List<String>.of(_remoteUrls);
    if (urls.isEmpty) return records();
    if (shouldCancel?.call() ?? false) return records();
    Object? lastError;
    var refreshed = 0;
    for (final url in urls) {
      if (shouldCancel?.call() ?? false) break;
      try {
        await _replaceRemoteIndex(url, shouldCancel: shouldCancel);
        if (shouldCancel?.call() ?? false) break;
        refreshed++;
      } catch (error) {
        lastError = error;
      }
    }
    if (shouldCancel?.call() ?? false) return records();
    if (refreshed == 0 && lastError != null) throw lastError;
    return records();
  }

  Future<void> removeOnlineWorks(Set<String> workIds) async {
    await _load();
    _records.removeWhere(
      (record) => record.online && workIds.contains(record.workId),
    );
    await _save();
    _notifyChanged();
  }

  Future<List<RemoteLibraryFileInfo>> remoteFilesForWork(String workId) async {
    await _load();
    final id = workId.toUpperCase();
    final remoteRecords = _orderedOnlineRecords(_workRecords(id));
    for (final record in remoteRecords) {
      if (record.remoteUrl.isEmpty) continue;
      try {
        final items = await LyricsLibraryRemoteClient.fetchFileIndex(
          record.remoteUrl,
          id,
          token: _tokenForRemoteUrl(record.remoteUrl),
        );
        if (items.isNotEmpty) return items;
      } catch (_) {}
    }
    return const [];
  }

  Future<bool> _downloadOnlineWork(String workId) {
    final id = workId.toUpperCase();
    final pending = _pendingOnlineDownloads[id];
    if (pending != null) return pending;
    final download = _downloadOnlineWorkNow(id);
    _pendingOnlineDownloads[id] = download;
    download.then(
      (_) {
        if (identical(_pendingOnlineDownloads[id], download)) {
          _pendingOnlineDownloads.remove(id);
        }
      },
      onError: (Object _) {
        if (identical(_pendingOnlineDownloads[id], download)) {
          _pendingOnlineDownloads.remove(id);
        }
      },
    );
    return download;
  }

  Future<bool> _downloadOnlineWorkNow(String workId) async {
    await _load();
    final id = workId.toUpperCase();
    final remoteRecords = _orderedOnlineRecords(_workRecords(id));
    for (final record in remoteRecords) {
      if (record.remoteUrl.isEmpty) continue;
      try {
        final files = await LyricsLibraryRemoteClient.fetchLyrics(
          record.remoteUrl,
          id,
          token: _tokenForRemoteUrl(record.remoteUrl),
        );
        await _importRemoteWork(id, files);
        return true;
      } catch (_) {
        // Try another connected source for the same work before giving up.
      }
    }
    return false;
  }

  Future<void> _importRemoteWork(
    String workId,
    List<RemoteLibraryFile> files,
  ) async {
    final id = workId.toUpperCase();
    final existing = await listFiles(workId: id);
    if (existing.isNotEmpty) {
      _records.removeWhere((record) => record.online && record.workId == id);
      await _save();
      _notifyChanged();
      return;
    }
    final base = await root;
    final stage = Directory(
      _join(base, '.online-${DateTime.now().microsecondsSinceEpoch}'),
    );
    await stage.create(recursive: true);
    var hasAi = false;
    final translatedRoots = <String>{};
    try {
      for (final file in files) {
        final clean = _cleanRelative(file.relativePath);
        if (clean.isEmpty ||
            clean.split('/').any((part) => part == '.' || part == '..') ||
            !supportedExtensions.contains(_extension(clean))) {
          continue;
        }
        var output = clean;
        if (file.isTranslated) {
          final first = clean.split('/').first;
          final prefixed = translatedDirectoryName(id, first);
          final translationRoot = prefixed ?? '$id-tl';
          output = prefixed == null
              ? '$translationRoot/$clean'
              : '$translationRoot/${clean.substring(first.length + 1)}';
          translatedRoots.add(translationRoot);
        }
        final target = File(_join(stage.path, output));
        await target.parent.create(recursive: true);
        await target.writeAsBytes(file.bytes, flush: true);
        hasAi = hasAi || file.isAi;
      }
      if (!(await _containsSupportedFile(stage))) {
        throw FormatException(
          appL10n.lyricsLibraryServiceImportRemoteWorkFormatException,
        );
      }
      final target = Directory(_join(base, id));
      if (await target.exists()) {
        if (await _containsSupportedFile(target)) {
          await _updateImportedWorks({id});
          return;
        }
        await target.delete(recursive: true);
      }
      await stage.rename(target.path);
      _records
        ..removeWhere((record) => record.workId == id)
        ..add(LyricsLibraryRecord(workId: id, relativePath: id, isAi: hasAi));
      for (final translationRoot in translatedRoots) {
        _records.add(
          LyricsLibraryRecord(
            workId: id,
            relativePath: '$id/$translationRoot',
            isTranslated: true,
          ),
        );
      }
      await _save(changedWorkIds: {id});
      _notifyChanged();
    } finally {
      if (await stage.exists()) {
        try {
          await stage.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  static const largeImportBytes = 200 * 1024 * 1024;
  static const largeImportFileCount = 10000;

  Future<bool> isLargeImport(List<String> paths) async {
    var fileCount = 0;
    var totalBytes = 0;
    for (final path in paths) {
      final type = await FileSystemEntity.type(path);
      if (type == FileSystemEntityType.file) {
        final size = await File(path).length();
        fileCount++;
        totalBytes += size;
        if (totalBytes >= largeImportBytes ||
            fileCount >= largeImportFileCount) {
          return true;
        }
        continue;
      }
      if (type != FileSystemEntityType.directory) continue;
      await for (final entity in Directory(
        path,
      ).list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        if (!_isLyricFile(entity.path)) continue;
        fileCount++;
        totalBytes += await entity.length();
        if (totalBytes >= largeImportBytes ||
            fileCount >= largeImportFileCount) {
          return true;
        }
      }
    }
    return false;
  }

  Future<void> deleteWorks(Set<String> workIds) async {
    if (workIds.isEmpty) return;
    await _load();
    final base = await root;
    final removed = _records
        .where((r) => !r.online && workIds.contains(r.workId))
        .toList();
    for (final record in removed) {
      final dir = Directory(_join(base, record.relativePath));
      if (await dir.exists()) {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      }
    }
    _records.removeWhere((r) => workIds.contains(r.workId));
    await _save();
    _notifyChanged();
  }

  Future<List<LyricsLibraryRecord>> refresh({
    bool deep = false,
    bool Function()? shouldCancel,
  }) async {
    await _load();
    if (shouldCancel?.call() ?? false) return List.unmodifiable(_records);
    final base = Directory(await root);
    if (shouldCancel?.call() ?? false) return List.unmodifiable(_records);
    final discovered = <LyricsLibraryRecord>[];
    final discoveredPaths = <String>{};
    final onlineRecords = _records.where((record) => record.online).toList();
    final existingTranslatedPaths = {
      for (final record in _records)
        if (!record.online && record.isTranslated) record.relativePath,
    };
    final existingAiPaths = {
      for (final record in _records)
        if (!record.online)
          '${record.workId}\u0000${record.relativePath}': record.isAi,
    };
    if (await base.exists()) {
      if (deep) {
        await _pruneInvalidRootDirectories(base);
        await _repairLegacyZipEntryNames(base);
      }

      // 正常刷新只检查歌词库的顶层作品目录。导入流程会把作品目录放在
      // 这里，因此无需为发现变化而递归读取每个歌词文件。保留已建立的
      // 嵌套目录索引，以兼容旧版本留下的目录结构；长按的深度刷新仍会
      // 完整扫描并清理无效目录。
      if (!deep) {
        for (final record in _records) {
          if (shouldCancel?.call() ?? false) return List.unmodifiable(_records);
          if (record.online) continue;
          final dir = Directory(_join(base.path, record.relativePath));
          if (!await dir.exists()) continue;
          discovered.add(record);
          discoveredPaths.add(record.relativePath);
        }
      }
      await for (final entity in base.list(
        recursive: deep,
        followLinks: false,
      )) {
        if (shouldCancel?.call() ?? false) return List.unmodifiable(_records);
        if (entity is! Directory) continue;
        final rel = _relative(base.path, entity.path);
        if (!discoveredPaths.add(rel)) continue;
        final parts = rel.split('/');
        final workId = _workIdFromName(parts.last);
        if (workId == null) continue;
        if (deep && !(await _containsSupportedFile(entity))) {
          try {
            await entity.delete(recursive: true);
          } catch (_) {}
          continue;
        }
        discovered.add(
          LyricsLibraryRecord(
            workId: workId,
            relativePath: rel,
            isAi: existingAiPaths['$workId\u0000$rel'] ?? false,
            isTranslated:
                existingTranslatedPaths.contains(rel) ||
                translatedDirectoryName(workId, parts.last) != null,
          ),
        );
      }
    }
    if (shouldCancel?.call() ?? false) return List.unmodifiable(_records);
    final localWorkIds = discovered.map((record) => record.workId).toSet();
    _records = [
      ...discovered,
      ...onlineRecords.where((record) => !localWorkIds.contains(record.workId)),
    ];
    await _save();
    _notifyChanged();
    return records();
  }

  Future<void> _pruneInvalidRootDirectories(Directory base) async {
    await for (final entity in base.list(followLinks: false)) {
      // 歌词库根目录只允许作品目录。旧版处理大型前置包时曾把内嵌 ZIP
      // 直接写成无扩展名文件；深度刷新时一并清理这些无效残留。
      if (entity is File) {
        try {
          await entity.delete();
        } catch (_) {
          // 正在被外部程序占用时保留，下一次深度刷新再处理。
        }
        continue;
      }
      if (entity is! Directory) continue;
      final name = entity.path.split(Platform.pathSeparator).last;
      if (_workIdFromName(name) != null) continue;
      try {
        await entity.delete(recursive: true);
      } catch (_) {
        // 单个旧目录无权限或正在使用时，继续处理其它目录。
      }
    }
  }

  /// 兼容修复旧版本已导入的乱码名称。旧 archive 解码器会把 ZIP 原始
  /// 字节逐个映射为 Unicode；只对这种“全部落在单字节区间且含多个高位
  /// 字节”的名称尝试恢复，并且仅在结果含中日韩文字时才改名，避免碰到
  /// 用户原本的西文文件名。该操作只在用户主动选择深度刷新时执行。
  Future<void> _repairLegacyZipEntryNames(Directory base) async {
    final entities = <FileSystemEntity>[];
    await for (final entity in base.list(recursive: true, followLinks: false)) {
      if (entity is File || entity is Directory) entities.add(entity);
    }
    final namesByWorkRoot = <String, List<_ZipEntryName>>{};
    for (final entity in entities) {
      final rel = _relative(base.path, entity.path);
      final workRoot = rel.split('/').first;
      final bytes = entity.path.split(Platform.pathSeparator).last.codeUnits;
      // 已经正确的中日韩名称包含大于 255 的 Unicode 码位，不能混入
      // “原始 ZIP 字节”样本，否则会污染旧乱码的编码判定。
      if (bytes.any((byte) => byte > 0xff) ||
          bytes.where((byte) => byte >= 0x80).length < 2) {
        continue;
      }
      (namesByWorkRoot[workRoot] ??= []).add(_ZipEntryName(bytes, false));
    }
    final encodings = {
      for (final entry in namesByWorkRoot.entries)
        entry.key: _detectZipEntryEncoding(entry.value),
    };
    // 先处理最深层节点，随后改父目录名，不会让尚未处理的子路径失效。
    entities.sort((a, b) => b.path.length.compareTo(a.path.length));
    for (final entity in entities) {
      final original = entity.path.split(Platform.pathSeparator).last;
      final workRoot = _relative(base.path, entity.path).split('/').first;
      final repaired = _decodeLegacyZipNameWithEncoding(
        original,
        encoding: encodings[workRoot],
      );
      if (repaired == null || repaired == original) continue;
      final target = _join(entity.parent.path, repaired);
      if (await File(target).exists() || await Directory(target).exists()) {
        continue;
      }
      try {
        await entity.rename(target);
      } catch (_) {
        // 可能遇到被播放器占用的歌词；跳过后继续处理其它文件。
      }
    }
  }

  Future<List<LyricsLibraryFile>> listFiles({required String workId}) async {
    await _load();
    final base = await root;
    final id = workId.toUpperCase();
    return _listFiles(base, id);
  }

  /// 批量统计首页卡片的文件数。共享一次索引和根目录解析，避免首批卡片
  /// 同时重复创建歌词库目录并分别读取相同的作品目录记录。
  Future<Map<String, int>> countFilesForWorks(Iterable<String> workIds) async {
    final counts = await countFilesByTranslationForWorks(workIds);
    return counts.map((id, count) => MapEntry(id, count.total));
  }

  Future<Map<String, ({int total, int translated})>>
  countFilesByTranslationForWorks(Iterable<String> workIds) async {
    await _load();
    final ids = workIds.map((id) => id.toUpperCase()).toSet().toList();
    if (ids.isEmpty) return {};
    final base = await root;
    final result = <String, ({int total, int translated})>{};
    // Keep directory enumeration bounded when a page contains many works.
    for (var start = 0; start < ids.length; start += 4) {
      final end = math.min(start + 4, ids.length);
      await Future.wait(
        ids.sublist(start, end).map((id) async {
          final records = _workRecords(id);
          final hasLocal = records.any((record) => !record.online);
          final files = hasLocal
              ? await _listFiles(base, id)
              : const <LyricsLibraryFile>[];
          final online = _orderedOnlineRecords(records);
          final remoteCount = online.isEmpty ? 0 : online.first.fileCount;
          result[id] = (
            total: files.isNotEmpty ? files.length : remoteCount,
            translated: files.where((file) => file.isTranslated).length,
          );
        }),
      );
    }
    return result;
  }

  Future<List<LyricsLibraryFile>> _listFiles(String base, String id) {
    final cached = _fileCache.remove(id);
    if (cached != null) {
      _fileCache[id] = cached;
      return Future.value(cached);
    }
    final pending = _pendingFileScans[id];
    if (pending != null) return pending;
    final scan = _scanFiles(base, id, List.of(_workRecords(id)));
    _pendingFileScans[id] = scan;
    scan.then(
      (files) {
        if (identical(_pendingFileScans[id], scan)) {
          _pendingFileScans.remove(id);
          _cacheFiles(id, files);
        }
      },
      onError: (Object _) {
        if (identical(_pendingFileScans[id], scan)) {
          _pendingFileScans.remove(id);
        }
      },
    );
    return scan;
  }

  Future<List<LyricsLibraryFile>> _scanFiles(
    String base,
    String id,
    List<LyricsLibraryRecord> records,
  ) async {
    _onFileScan?.call(id);
    final out = <LyricsLibraryFile>[];
    final seen = <String>{};
    final translatedRoots = [
      for (final record in records)
        if (!record.online && record.isTranslated) '${record.relativePath}/',
    ];
    for (final record in records.where((r) => !r.online)) {
      final dir = Directory(_join(base, record.relativePath));
      if (!await dir.exists()) continue;
      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final ext = _extension(entity.path);
        if (!supportedExtensions.contains(ext)) continue;
        final relative = _relative(base, entity.path);
        if (!seen.add(relative)) continue;
        final title = entity.path.split(Platform.pathSeparator).last;
        out.add(
          LyricsLibraryFile(
            workId: id,
            relativePath: relative,
            name: title,
            extension: ext,
            absolutePath: entity.path,
            isTranslated: translatedRoots.any(relative.startsWith),
          ),
        );
      }
    }
    return List.unmodifiable(out);
  }

  Future<List<LyricsLibraryEntry>> listEntries({required String workId}) =>
      listFiles(workId: workId);

  /// 返回作品在歌词库中的来源类型。索引只在导入/删除时更新，因此无需在
  /// 首页卡片构建时扫描每个作品目录。
  Future<LyricsLibraryStatus> statusForWork(String workId) async {
    await _load();
    final id = workId.toUpperCase();
    final records = _workRecords(id);
    if (records.any((record) => record.isTranslated)) {
      return LyricsLibraryStatus.translated;
    }
    final localRecords = records.where((record) => !record.online);
    if (localRecords.isNotEmpty) {
      return localRecords.any((record) => record.isAi)
          ? LyricsLibraryStatus.ai
          : LyricsLibraryStatus.local;
    }
    final onlineRecords = _orderedOnlineRecords(_workRecords(id));
    if (onlineRecords.isEmpty) return LyricsLibraryStatus.none;
    return onlineRecords.first.isAi
        ? LyricsLibraryStatus.ai
        : LyricsLibraryStatus.online;
  }

  Future<List<LyricsLibraryFile>> matchingFiles({
    required String workId,
    String? trackTitle,
    String? trackPath,
  }) async {
    var files = await listFiles(workId: workId);
    if (files.isEmpty &&
        _workRecords(workId.toUpperCase()).any((record) => record.online)) {
      await _downloadOnlineWork(workId);
      files = await listFiles(workId: workId);
    }
    final candidates = files.toList();
    final language = AppLanguage.systemTranslationTag;
    final nameScores = {
      for (final file in candidates)
        file: ApiService.lyricMatchScore(trackTitle ?? '', file.name),
    };
    final languageScores = {
      for (final file in candidates)
        file: ApiService.lyricLanguagePriority(
          file.name,
          language: language,
          directoryLanguage: _fileDirectoryLanguage(file),
        ),
    };
    candidates.sort((a, b) {
      final nameScore = nameScores[b]!.compareTo(nameScores[a]!);
      if (nameScore != 0) return nameScore;
      final languageScore = languageScores[b]!.compareTo(languageScores[a]!);
      if (languageScore != 0) return languageScore;
      final aScore = _matchScore(a, trackPath);
      final bScore = _matchScore(b, trackPath);
      final score = bScore.compareTo(aScore);
      if (score != 0) return score;
      return a.relativePath.compareTo(b.relativePath);
    });
    return candidates;
  }

  Future<List<LyricLine>> loadFile(LyricsLibraryFile file) async {
    try {
      final bytes = await File(file.absolutePath).readAsBytes();
      final decoded = apiDecodeText(bytes: bytes, encoding: '');
      return ApiService.parseLyrics(decoded.text);
    } catch (_) {
      return const [];
    }
  }

  Future<LyricsTranslationInput?> readForTranslation({
    required String workId,
    required String relativePath,
  }) async {
    final base = await root;
    final clean = _cleanRelative(relativePath);
    final file = File(_join(base, clean));
    await _load();
    final allowed = _workRecords(
      workId.toUpperCase(),
    ).map((r) => _join(base, r.relativePath));
    if (!allowed.any((dir) => _isWithin(file.path, dir))) return null;
    if (!await file.exists()) return null;
    final sourceText = await file.readAsString();
    return LyricsTranslationInput(
      workId: workId.toUpperCase(),
      relativePath: clean,
      extension: _extension(clean),
      sourceText: sourceText,
      lines: ApiService.parseLyrics(sourceText),
    );
  }

  Future<LyricsLibraryRecord> saveTranslatedLyrics({
    required String workId,
    required String relativePath,
    required String content,
    bool isTranslated = false,
  }) async {
    final base = await root;
    final id = workId.toUpperCase();
    final clean = _cleanRelative(relativePath);
    if (!_isWorkId(id) ||
        clean.split('/').any((part) => part == '..' || part == '.')) {
      throw ArgumentError(
        appL10n.lyricsLibraryServiceSaveTranslatedLyricsArgumentError3,
      );
    }
    final target = File(_join(base, clean));
    await _load();
    final first = clean.split('/').first;
    final workDirs = isTranslated
        ? [if (translatedDirectoryName(id, first) != null) _join(base, first)]
        : [
            _join(base, id),
            ..._workRecords(id)
                .where((r) => !r.online && !r.isTranslated)
                .map((r) => _join(base, r.relativePath)),
          ];
    if (!workDirs.any((dir) => _isWithin(target.path, dir))) {
      throw ArgumentError(
        appL10n.lyricsLibraryServiceSaveTranslatedLyricsArgumentError3,
      );
    }
    if (!supportedExtensions.contains(_extension(clean))) {
      throw ArgumentError(
        appL10n.lyricsLibraryServiceSaveTranslatedLyricsArgumentError,
      );
    }
    if (ApiService.parseLyrics(content).isEmpty) {
      throw ArgumentError(
        appL10n.lyricsLibraryServiceSaveTranslatedLyricsArgumentError2,
      );
    }
    await target.parent.create(recursive: true);
    final staging = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await staging.writeAsString(content, flush: true);
      await staging.rename(target.path);
    } finally {
      if (await staging.exists()) await staging.delete();
    }
    final workDir = workDirs.firstWhere((dir) => _isWithin(target.path, dir));
    final relDir = _relative(base, workDir);
    final index = _records.indexWhere(
      (r) => !r.online && r.workId == id && r.relativePath == relDir,
    );
    final record = LyricsLibraryRecord(
      workId: id,
      relativePath: relDir,
      isAi: !isTranslated,
      isTranslated: isTranslated,
    );
    if (index >= 0) {
      _records[index] = record;
    } else {
      _records.add(record);
    }
    _records.removeWhere((r) => r.online && r.workId == id);
    await _save(changedWorkIds: {id});
    _notifyChanged();
    return record;
  }

  /// Same nested track layout as KT output, with a separate translation root.
  static String translationPath(
    String workId,
    String trackPath, {
    required String targetLanguage,
  }) {
    final code = TranslationLanguage.normalizeCode(targetLanguage);
    if (code == null) {
      throw ArgumentError.value(targetLanguage, 'targetLanguage');
    }
    final knownSuffix = _translatedSuffixes[code.toLowerCase()];
    final suffix = knownSuffix == null || knownSuffix == 'tl'
        ? 'tl-$code'
        : knownSuffix;
    final directory = '${workId.toUpperCase()}-$suffix';
    final parts = trackPath
        .replaceAll('\\', '/')
        .split('/')
        .where((part) => part.isNotEmpty && part != '.' && part != '..')
        .map(
          (part) => _shortenPathPart(
            part
                .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
                .replaceAll(RegExp(r'[. ]+$'), ''),
          ),
        )
        .where((part) => part.isNotEmpty)
        .toList();
    final leaf = parts.isEmpty ? 'track' : parts.removeLast();
    return [directory, ...parts, '${_fileStem(leaf)}.lrc'].join('/');
  }

  Future<void> importDirectory(
    String source, {
    LyricsImportConflict conflict = LyricsImportConflict.skip,
    void Function(LyricsImportProgress progress)? onProgress,
  }) async {
    await _load();
    final result = await _importDirectory(source, conflict, onProgress);
    await _updateImportedWorks(result.roots);
  }

  Future<_LyricsImportResult> _importDirectory(
    String source,
    LyricsImportConflict conflict,
    void Function(LyricsImportProgress progress)? onProgress,
  ) async {
    final sourceDir = Directory(source);
    if (!await sourceDir.exists()) return _LyricsImportResult({});
    final base = await root;
    final sourceName = sourceDir.path
        .replaceAll('\\', '/')
        .split('/')
        .where((e) => e.isNotEmpty)
        .last;
    final sourceWorkId = _workIdFromName(sourceName);
    final touched = <String>{};
    try {
      if (sourceWorkId != null) {
        final workRoot = _normalizedFolderName(sourceName);
        await _copyTree(
          sourceDir,
          Directory(_join(base, workRoot)),
          conflict,
          onProgress: onProgress,
          touchedRoots: touched,
          workRoot: workRoot,
        );
      } else {
        await _copyWorkRoots(
          sourceDir,
          Directory(base),
          conflict,
          onProgress: onProgress,
          touchedRoots: touched,
        );
      }
      return _LyricsImportResult(touched);
    } on _LyricsImportCancelled {
      return _LyricsImportResult(touched, cancelled: true);
    } catch (_) {
      await _updateImportedWorks(touched);
      rethrow;
    }
  }

  Future<void> refreshSyncedFiles(Iterable<String> paths) async {
    await _load();
    final roots = <String>{};
    for (final path in paths) {
      var parent = _parent(path);
      while (parent.isNotEmpty) {
        if (isWorkDirectoryName(parent.split('/').last)) roots.add(parent);
        parent = _parent(parent);
      }
    }
    await _updateImportedWorks(roots, removeMissing: true);
  }

  Future<void> _updateImportedWorks(
    Set<String> roots, {
    bool removeMissing = false,
  }) async {
    if (roots.isEmpty) return;
    final base = await root;
    final replacements = <LyricsLibraryRecord>[];
    for (final relative in roots) {
      final name = removeMissing ? relative.split('/').last : relative;
      final id = _workIdFromName(name);
      if (id == null) continue;
      final dir = Directory(_join(base, relative));
      if (!await dir.exists() || !await _containsSupportedFile(dir)) continue;
      final previous = _workRecords(id);
      replacements.add(
        LyricsLibraryRecord(
          workId: id,
          relativePath: relative,
          isAi: previous.any(
            (record) =>
                !record.online &&
                record.relativePath == relative &&
                record.isAi,
          ),
          isTranslated:
              translatedDirectoryName(id, name) != null ||
              (removeMissing &&
                  previous.any(
                    (record) =>
                        record.relativePath == relative && record.isTranslated,
                  )),
        ),
      );
    }
    final rootIds = replacements.map((record) => record.workId).toSet();
    final paths = removeMissing
        ? roots
        : replacements.map((record) => record.relativePath).toSet();
    final affectedIds = {
      ...rootIds,
      if (removeMissing)
        for (final record in _records)
          if (!record.online && roots.contains(record.relativePath))
            record.workId,
    };
    _records.removeWhere(
      (record) => record.online
          ? rootIds.contains(record.workId)
          : (removeMissing || rootIds.contains(record.workId)) &&
                paths.contains(record.relativePath),
    );
    _records.addAll(replacements);
    await _save(changedWorkIds: affectedIds);
    _notifyChanged();
  }

  Future<void> _copyWorkRoots(
    Directory source,
    Directory target,
    LyricsImportConflict conflict, {
    void Function(LyricsImportProgress progress)? onProgress,
    required Set<String> touchedRoots,
  }) async {
    await for (final entity in source.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = entity.path.split(Platform.pathSeparator).last;
      final workId = _workIdFromName(name);
      if (workId != null) {
        final workRoot = _normalizedFolderName(name);
        await _copyTree(
          entity,
          Directory(_join(target.path, workRoot)),
          conflict,
          onProgress: onProgress,
          touchedRoots: touchedRoots,
          workRoot: workRoot,
        );
      } else {
        await _copyWorkRoots(
          entity,
          target,
          conflict,
          onProgress: onProgress,
          touchedRoots: touchedRoots,
        );
      }
    }
  }

  /// 批量导入文件夹与 ZIP，供桌面端自定义选择器或未来平台 UI 使用。
  Future<void> importPaths(
    List<String> paths, {
    Map<String, String> sourceNames = const {},
    LyricsImportConflict conflict = LyricsImportConflict.skip,
    void Function(LyricsImportProgress progress)? onProgress,
  }) async {
    await _load();
    final touched = <String>{};
    try {
      for (final path in paths) {
        _LyricsImportResult result;
        if (_extension(path) == '.zip') {
          result = await _runArchiveWorker(
            path,
            sourceNames[path] ?? path,
            conflict,
            false,
            onProgress,
          );
        } else if (await Directory(path).exists()) {
          result = await _importDirectory(path, conflict, onProgress);
        } else {
          continue;
        }
        touched.addAll(result.roots);
        if (result.cancelled) break;
      }
    } finally {
      // Files written before a later failure must still become visible.
      await _updateImportedWorks(touched);
    }
  }

  /// 返回即将写入且已存在的目标文件路径。仅用于导入前询问冲突策略，
  /// 不会修改文件系统。
  Future<List<String>> findConflicts(
    List<String> paths, {
    Map<String, String> sourceNames = const {},
    void Function(LyricsImportProgress progress)? onProgress,
  }) async {
    final base = await root;
    final conflicts = <String>[];
    for (final source in paths) {
      final entity = await FileSystemEntity.type(source);
      if (entity == FileSystemEntityType.directory) {
        final sourceDir = Directory(source);
        await _collectDirectoryConflicts(sourceDir, base, conflicts);
      } else if (entity == FileSystemEntityType.file &&
          _extension(source) == '.zip') {
        try {
          final result = await _runArchiveWorker(
            source,
            sourceNames[source] ?? source,
            LyricsImportConflict.skip,
            true,
            onProgress,
          );
          conflicts.addAll(result.conflicts);
        } catch (_) {
          // Actual import reports invalid archives; preflight only finds conflicts.
        }
      }
    }
    return conflicts.toSet().toList();
  }

  Future<void> _collectDirectoryConflicts(
    Directory source,
    String base,
    List<String> conflicts,
  ) async {
    final name = source.path
        .replaceAll('\\', '/')
        .split('/')
        .where((e) => e.isNotEmpty)
        .last;
    final workId = _workIdFromName(name);
    if (workId != null) {
      await for (final item in source.list(
        recursive: true,
        followLinks: false,
      )) {
        if (item is! File) continue;
        if (!_isLyricFile(item.path)) continue;
        final relative = item.path
            .substring(source.path.length)
            .replaceAll('\\', '/')
            .replaceFirst(RegExp(r'^/'), '');
        final parts = relative.split('/');
        final outputPath = [
          for (var i = 0; i < parts.length; i++)
            _directoryImportPathPart(parts[i], directory: i < parts.length - 1),
        ].join('/');
        final target = File(
          _join(base, '${_normalizedFolderName(name)}/$outputPath'),
        );
        if (await target.exists()) conflicts.add(_relative(base, target.path));
      }
      return;
    }
    await for (final child in source.list(followLinks: false)) {
      if (child is Directory) {
        await _collectDirectoryConflicts(child, base, conflicts);
      }
    }
  }

  Future<void> _collectArchiveConflicts(
    Archive archive,
    String base,
    List<String> conflicts,
    int depth, {
    Set<String> workIds = const {},
    _ArchiveBudget? budget,
    void Function(LyricsImportProgress progress)? onProgress,
  }) async {
    final activeBudget = budget ?? _ArchiveBudget();
    if (depth > 8) return;
    var index = 0;
    for (final entry in archive) {
      index++;
      // 只展示最外层条目进度。内嵌作品包很小，若用它们的条目数重置
      // 进度条，会让数千包导入看起来像在反复倒退。
      if (depth == 0) {
        onProgress?.call(
          LyricsImportProgress(
            phase: appL10n.lyricsLibraryPageScanProgressPhase,
            current: index,
            total: archive.length,
            currentPath: entry.name,
          ),
        );
      }
      if (!activeBudget.accept(entry)) return;
      var clean = _safeArchivePath(entry.name);
      if (clean == null || clean.isEmpty || _ignored(clean)) continue;
      if (_extension(clean) == '.zip' && entry.isFile) {
        try {
          final nested = await _decodeZipBytes(entry.content as List<int>);
          final nestedWorkIds = _nestedArchiveWorkIds(nested, clean, workIds);
          await _collectArchiveConflicts(
            nested,
            // 前置包常用一个无作品号的总目录包住数千个 RJ/BJ 子 ZIP。
            // 子包的文件名或内容已能确定作品号，不能把总目录带入歌词库。
            base,
            conflicts,
            depth + 1,
            budget: activeBudget,
            workIds: nestedWorkIds,
            onProgress: onProgress,
          );
          entry.clear();
        } catch (_) {}
      } else if (entry.isFile) {
        final output = _archiveOutputPath(clean, workIds, isFile: true);
        if (output != null && await File(_join(base, output)).exists()) {
          conflicts.add(output);
        }
      }
    }
  }

  Future<void> importZip(
    String source, {
    String? sourceName,
    LyricsImportConflict conflict = LyricsImportConflict.skip,
    void Function(LyricsImportProgress progress)? onProgress,
  }) async {
    await _load();
    final result = await _runArchiveWorker(
      source,
      sourceName ?? source,
      conflict,
      false,
      onProgress,
    );
    await _updateImportedWorks(result.roots);
  }

  Future<_LyricsImportResult> _runArchiveWorker(
    String source,
    String sourceName,
    LyricsImportConflict conflict,
    bool conflictsOnly,
    void Function(LyricsImportProgress progress)? onProgress,
  ) async {
    final base = await root;
    final messages = ReceivePort();
    final done = Completer<_LyricsImportResult>();
    final subscription = messages.listen((dynamic message) async {
      if (message is! Map) {
        if (!done.isCompleted) {
          done.completeError(
            StateError(
              appL10n.lyricsLibraryServiceSubscriptionStateError(
                (message).toString(),
              ),
            ),
          );
        }
        return;
      }
      try {
        switch (message['type']) {
          case 'decode':
            final reply = message['reply'] as SendPort;
            final names = List<_ZipEntryName>.from(message['names'] as List);
            reply.send(await _decodeZipNames(names));
          case 'progress':
            onProgress?.call(message['progress'] as LyricsImportProgress);
          case 'done':
            if (!done.isCompleted) {
              done.complete(message['result'] as _LyricsImportResult);
            }
          case 'error':
            final touched = Set<String>.from(message['roots'] as Set);
            if (!conflictsOnly && touched.isNotEmpty) {
              await _updateImportedWorks(touched);
            }
            if (!done.isCompleted) {
              done.completeError(
                FileSystemException(message['error'] as String, source),
                StackTrace.fromString(message['stack'] as String),
              );
            }
        }
      } catch (error, stack) {
        if (!done.isCompleted) done.completeError(error, stack);
      }
    });
    Isolate? worker;
    try {
      worker = await Isolate.spawn(
        _lyricsArchiveWorker,
        <Object?>[
          messages.sendPort,
          source,
          sourceName,
          base,
          conflict,
          conflictsOnly,
        ],
        onError: messages.sendPort,
        errorsAreFatal: true,
      );
      return await done.future;
    } finally {
      worker?.kill(priority: Isolate.immediate);
      await subscription.cancel();
      messages.close();
    }
  }

  Future<void> _extractArchive(
    Archive archive,
    String base,
    LyricsImportConflict conflict,
    int depth, {
    Set<String> workIds = const {},
    required Set<String> touchedRoots,
    _ArchiveBudget? budget,
    void Function(LyricsImportProgress progress)? onProgress,
  }) async {
    final activeBudget = budget ?? _ArchiveBudget();
    if (depth > 8) return;
    var index = 0;
    for (final entry in archive) {
      index++;
      if (depth == 0) {
        onProgress?.call(
          LyricsImportProgress(
            phase: appL10n.lyricsLibraryServiceExtractArchivePhase,
            current: index,
            total: archive.length,
            currentPath: entry.name,
          ),
        );
      }
      if (!activeBudget.accept(entry)) return;
      var clean = _safeArchivePath(entry.name);
      if (clean == null || clean.isEmpty || _ignored(clean)) continue;
      if (entry.isFile) {
        final nested = _extension(clean) == '.zip';
        if (nested) {
          try {
            final nestedArchive = await _decodeZipBytes(
              entry.content as List<int>,
            );
            final nestedWorkIds = _nestedArchiveWorkIds(
              nestedArchive,
              clean,
              workIds,
            );
            await _extractArchive(
              nestedArchive,
              // 与冲突检测一致，内嵌作品包直接写入歌词库根目录，由
              // _archiveOutputPath 统一添加 RJ/VJ/BJ 作品目录。
              base,
              conflict,
              depth + 1,
              budget: activeBudget,
              onProgress: onProgress,
              workIds: nestedWorkIds,
              touchedRoots: touchedRoots,
            );
          } on _LyricsImportCancelled {
            rethrow;
          } catch (_) {}
          entry.clear();
          continue;
        }
        final output = _archiveOutputPath(clean, workIds, isFile: true);
        if (output == null) continue;
        final target = File(_join(base, output));
        touchedRoots.add(output.split('/').first);
        final exists = await target.exists();
        if (exists && conflict == LyricsImportConflict.skip) {
          entry.clear();
          continue;
        }
        if (exists && conflict == LyricsImportConflict.cancel) {
          throw const _LyricsImportCancelled();
        }
        await target.parent.create(recursive: true);
        await target.writeAsBytes(entry.content as List<int>, flush: true);
        entry.clear();
      }
    }
  }

  Future<void> _copyTree(
    Directory source,
    Directory target,
    LyricsImportConflict conflict, {
    void Function(LyricsImportProgress progress)? onProgress,
    required Set<String> touchedRoots,
    required String workRoot,
  }) async {
    await for (final entity in source.list(
      recursive: false,
      followLinks: false,
    )) {
      final name = _directoryImportPathPart(
        entity.path.split(Platform.pathSeparator).last,
        directory: entity is Directory,
      );
      final dst = entity is Directory
          ? Directory(_join(target.path, name))
          : File(_join(target.path, name));
      if (entity is Directory) {
        await _copyTree(
          entity,
          dst as Directory,
          conflict,
          onProgress: onProgress,
          touchedRoots: touchedRoots,
          workRoot: workRoot,
        );
      } else if (entity is File) {
        if (!_isLyricFile(entity.path)) continue;
        touchedRoots.add(workRoot);
        final exists = await dst.exists();
        if (exists && conflict == LyricsImportConflict.skip) {
          continue;
        }
        if (exists && conflict == LyricsImportConflict.cancel) {
          throw const _LyricsImportCancelled();
        }
        await dst.parent.create(recursive: true);
        await entity.copy(dst.path);
        onProgress?.call(
          LyricsImportProgress(
            phase: appL10n.lyricsLibraryServiceCopyTreePhase,
            current: 0,
            total: 0,
            currentPath: entity.path,
          ),
        );
      }
    }
  }

  Future<bool> _containsSupportedFile(Directory dir) async {
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is File && supportedExtensions.contains(_extension(e.path))) {
        return true;
      }
    }
    return false;
  }

  static String? _fileDirectoryLanguage(LyricsLibraryFile file) {
    final parts = file.relativePath.split('/')..removeLast();
    for (final folder in parts.reversed) {
      final translated = translatedDirectoryName(file.workId, folder);
      if (translated != null) {
        final suffix = translated.substring(file.workId.length + 1);
        if (suffix.startsWith('tl-')) return suffix.substring(3);
        return suffix == 'tl' ? 'und' : suffix;
      }
    }
    return file.isTranslated ? 'und' : null;
  }

  int _matchScore(LyricsLibraryFile file, String? path) {
    var score = ApiService.lyricFormatPriority(file.name) * 10;
    if (path != null &&
        _parent(file.relativePath).toLowerCase() ==
            _parent(path).toLowerCase()) {
      score += 100;
    }
    return score;
  }

  static String _cleanRelative(String value) => _normalizeRelative(value);

  static String _fileStem(String path) {
    final name = path.split('/').last;
    return name.replaceFirst(RegExp(r'\.[^.]*$'), '');
  }

  static final _workIdInName = RegExp(
    r'(?:^|[^A-Za-z0-9])((?:RJ|VJ|BJ)\d+)(?!\d)',
    caseSensitive: false,
  );

  static bool isWorkDirectoryName(String name) => _workIdFromName(name) != null;

  static String? _workIdFromName(String name) {
    final match = _workIdInName.firstMatch(name.trim());
    if (match == null) return null;
    final candidate = match.group(1)!.toUpperCase();
    return _isWorkId(candidate) ? candidate : null;
  }

  static bool _isWorkId(String value) {
    final normalized = value.trim().toUpperCase();
    return _workIdPattern.hasMatch(normalized);
  }

  static String _normalizedFolderName(String name) {
    final id = _workIdFromName(name);
    if (id == null) return name;
    return translatedDirectoryName(id, name) ?? id;
  }

  /// Custom targets use an explicit tl- prefix so folders such as RJ123-ai
  /// keep their existing meaning.
  static String? translatedDirectoryName(String workId, String name) {
    final prefix = '${workId.toLowerCase()}-';
    final normalized = name.trim().toLowerCase();
    if (!normalized.startsWith(prefix)) return null;
    final suffix = normalized.substring(prefix.length);
    final knownSuffix = _translatedSuffixes[suffix];
    if (knownSuffix != null) return '${workId.toUpperCase()}-$knownSuffix';
    if (!suffix.startsWith('tl-')) return null;
    final code = TranslationLanguage.normalizeCode(suffix.substring(3));
    return code == null ? null : '${workId.toUpperCase()}-tl-$code';
  }

  // Preflight and copying must map to the same destination. Only directory
  // names fold to work IDs; lyric filenames keep their titles and extensions.
  static String _directoryImportPathPart(
    String name, {
    required bool directory,
  }) => _shortenPathPart(directory ? _normalizedFolderName(name) : name);

  /// 将超长的目录或文件名缩短为“前缀-哈希.扩展名”。
  ///
  /// ZIP 中的歌词标题可能包含完整的演出说明，单个名称会超过 Android
  /// 文件系统的 255 字节限制。哈希避免截断后同名前缀的文件相互覆盖，
  /// 并保留常见歌词扩展名，使后续格式识别保持不变。
  static String _shortenPathPart(String value) {
    final bytes = utf8.encode(value);
    if (bytes.length <= _maxPathPartBytes) return value;

    final dot = value.lastIndexOf('.');
    var extension = dot > 0 ? value.substring(dot) : '';
    // 目录名里的点，或异常长的“扩展名”，不值得占用缩短后的名称空间。
    if (utf8.encode(extension).length > 24) extension = '';

    final hash = _pathHash(value);
    final suffix = '-$hash$extension';
    final prefixBudget = _maxPathPartBytes - utf8.encode(suffix).length;
    final prefix = StringBuffer();
    var usedBytes = 0;
    for (final rune in value.runes) {
      final char = String.fromCharCode(rune);
      final charBytes = utf8.encode(char).length;
      if (usedBytes + charBytes > prefixBudget) break;
      prefix.write(char);
      usedBytes += charBytes;
    }
    return '${prefix.toString()}$suffix';
  }

  static String _pathHash(String value) {
    // FNV-1a 的 32 位实现足以区分导入包内同前缀的超长文件名，且无需
    // 额外引入加密依赖。
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode(value)) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  /// archive 包目前会把未标记为 UTF-8 的 ZIP 文件名按单字节字符直接
  /// 转成 String。这里从中央目录取回原始字节，交给已有的编码探测器
  /// 解码，再将修复后的名称写回条目。文件内容仍完全由 archive 包解压。
  Future<void> _repairZipEntryNamesFromFile(
    Archive archive,
    String source,
  ) async {
    final names = await _readZipEntryNamesFromFile(source);
    await _repairZipEntryNames(archive, names);
  }

  Future<Archive> _decodeZipBytes(List<int> bytes) async {
    final archive = ZipDecoder().decodeBytes(bytes);
    await _repairZipEntryNames(archive, _readZipEntryNames(bytes));
    return archive;
  }

  Future<void> _repairZipEntryNames(
    Archive archive,
    List<_ZipEntryName> rawNames,
  ) async {
    if (rawNames.isEmpty ||
        archive.isEmpty ||
        !rawNames.any(
          (raw) => !raw.isUtf8 && raw.bytes.any((byte) => byte >= 0x80),
        )) {
      return;
    }
    final decoded = await (_zipNameDecoder ?? _decodeZipNames)(rawNames);
    final pending = <String, Queue<String?>>{};
    for (var index = 0; index < rawNames.length; index++) {
      (pending[_archivePackageName(rawNames[index].bytes)] ??= Queue()).add(
        decoded[index],
      );
    }
    for (final entry in archive) {
      final candidates = pending[entry.name];
      if (candidates == null || candidates.isEmpty) continue;
      final name = candidates.removeFirst();
      if (name != null && name.isNotEmpty && !name.contains('\u0000')) {
        entry.name = name;
      }
    }
  }

  static Future<List<String?>> _decodeZipNames(
    List<_ZipEntryName> rawNames,
  ) async {
    final archiveEncoding = _detectZipEntryEncoding(rawNames);
    final names = <String?>[];
    for (var index = 0; index < rawNames.length; index++) {
      final raw = rawNames[index];
      String? name;
      if (!raw.isUtf8 && raw.bytes.any((byte) => byte >= 0x80)) {
        try {
          name = apiDecodeText(
            bytes: raw.bytes,
            encoding: archiveEncoding ?? '',
          ).text;
        } catch (_) {}
      }
      names.add(name);
      // Rust's synchronous decoder stays on its initialized isolate; yield
      // between small batches so large legacy ZIPs do not monopolize UI frames.
      if (index % 64 == 63) await Future<void>.delayed(Duration.zero);
    }
    return names;
  }

  static String _archivePackageName(List<int> bytes) {
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return String.fromCharCodes(bytes);
    }
  }

  static String? _decodeLegacyZipNameWithEncoding(
    String value, {
    String? encoding,
  }) {
    final bytes = value.codeUnits;
    // String.fromCharCodes 的遗留乱码可无损还原为字节；合法的中日韩
    // 文件名不满足这个条件，因而不会被误处理。
    if (bytes.any((byte) => byte > 0xff) ||
        bytes.where((byte) => byte >= 0x80).length < 2) {
      return null;
    }
    try {
      final decoded = apiDecodeText(
        bytes: bytes,
        encoding: encoding ?? '',
      ).text;
      if (!_containsEastAsianText(decoded)) return null;
      return _shortenPathPart(decoded);
    } catch (_) {
      return null;
    }
  }

  static bool _containsEastAsianText(String value) =>
      RegExp(r'[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]').hasMatch(value);

  static String? _detectZipEntryEncoding(List<_ZipEntryName> rawNames) {
    const maxSampleBytes = 256 * 1024;
    final sample = <int>[];
    for (final entry in rawNames) {
      if (entry.isUtf8 || !entry.bytes.any((byte) => byte >= 0x80)) continue;
      final remaining = maxSampleBytes - sample.length;
      if (remaining <= 0) break;
      sample.addAll(entry.bytes.take(remaining));
      if (sample.length < maxSampleBytes) sample.add(0x0a);
    }
    if (sample.isEmpty) return null;
    try {
      final autoEncoding = apiDecodeText(bytes: sample, encoding: '').encoding;
      // GB18030 可以编码日文，而错误地按 Big5 解码时也往往不会产生替换
      // 字符，单靠通用探测器仍可能误判。对常见 ZIP 代码页进行一次比较：
      // 若某个候选明显还原出更多假名，就优先采用它。
      const candidates = ['gb18030', 'shift_jis', 'euc-jp', 'big5'];
      String? japaneseEncoding;
      var bestJapaneseScore = 0;
      for (final candidate in candidates) {
        final text = apiDecodeText(bytes: sample, encoding: candidate).text;
        final score = _japaneseTextScore(text);
        if (score > bestJapaneseScore) {
          bestJapaneseScore = score;
          japaneseEncoding = candidate;
        }
      }
      if (japaneseEncoding != null && bestJapaneseScore >= 20) {
        return japaneseEncoding;
      }
      // 未标记 UTF-8 的条目若真的可按 UTF-8 读取，archive 本来就已经
      // 正确处理；其余情况回退逐条探测，避免以 UTF-8 强制替换字符。
      return autoEncoding.toUpperCase() == 'UTF-8' ? null : autoEncoding;
    } catch (_) {
      return null;
    }
  }

  static int _japaneseTextScore(String value) {
    var score = 0;
    for (final rune in value.runes) {
      // 不计入日文标点（例如「・」）。错误的 EUC-JP 解码会产生大量
      // 该字符，若纳入评分反而会压过正确的 GB18030 结果。
      if ((rune >= 0x3041 && rune <= 0x3096) ||
          (rune >= 0x30a1 && rune <= 0x30fa)) {
        score += 4;
      } else if (rune == 0xfffd) {
        score -= 100;
      }
    }
    return score;
  }

  static Future<List<_ZipEntryName>> _readZipEntryNamesFromFile(
    String source,
  ) async {
    RandomAccessFile? file;
    try {
      file = await File(source).open();
      final length = await file.length();
      // EOCD 之后最多只有 65535 字节注释和 22 字节固定头。
      final tailLength = math.min(length, 0xffff + 22).toInt();
      await file.setPosition(length - tailLength);
      final tail = await file.read(tailLength);
      final directory = _zipCentralDirectory(tail);
      if (directory == null || directory.offset + directory.size > length) {
        return const [];
      }
      await file.setPosition(directory.offset);
      final data = await file.read(directory.size);
      if (data.length != directory.size) return const [];
      return _parseZipEntryNames(data);
    } catch (_) {
      return const [];
    } finally {
      await file?.close();
    }
  }

  static List<_ZipEntryName> _readZipEntryNames(List<int> bytes) {
    final directory = _zipCentralDirectory(bytes);
    if (directory == null || directory.offset + directory.size > bytes.length) {
      return const [];
    }
    return _parseZipEntryNames(
      bytes.sublist(directory.offset, directory.offset + directory.size),
    );
  }

  static _ZipCentralDirectory? _zipCentralDirectory(List<int> bytes) {
    // 从末尾倒找 EOCD，避免注释中恰好出现签名时误判。
    final first = math.max(0, bytes.length - 0xffff - 22);
    for (var index = bytes.length - 22; index >= first; index--) {
      if (_readUint32(bytes, index) != 0x06054b50) continue;
      final commentLength = _readUint16(bytes, index + 20);
      if (index + 22 + commentLength > bytes.length) continue;
      return _ZipCentralDirectory(
        _readUint32(bytes, index + 16),
        _readUint32(bytes, index + 12),
      );
    }
    return null;
  }

  static List<_ZipEntryName> _parseZipEntryNames(List<int> bytes) {
    final names = <_ZipEntryName>[];
    var offset = 0;
    while (offset + 46 <= bytes.length) {
      if (_readUint32(bytes, offset) != 0x02014b50) break;
      final flags = _readUint16(bytes, offset + 8);
      final filenameLength = _readUint16(bytes, offset + 28);
      final extraLength = _readUint16(bytes, offset + 30);
      final commentLength = _readUint16(bytes, offset + 32);
      final end = offset + 46 + filenameLength + extraLength + commentLength;
      if (end > bytes.length) return const [];
      names.add(
        _ZipEntryName(
          List<int>.from(
            bytes.sublist(offset + 46, offset + 46 + filenameLength),
          ),
          (flags & 0x800) != 0,
        ),
      );
      offset = end;
    }
    return names;
  }

  static int _readUint16(List<int> bytes, int offset) =>
      bytes[offset] | (bytes[offset + 1] << 8);

  static int _readUint32(List<int> bytes, int offset) =>
      _readUint16(bytes, offset) | (_readUint16(bytes, offset + 2) << 16);

  static String? _archiveOutputPath(
    String clean,
    Set<String> workIds, {
    required bool isFile,
  }) {
    if (isFile && !_isLyricFile(clean)) return null;
    final parts = clean.split('/');
    final index = parts.indexWhere((part) => _workIdFromName(part) != null);
    if (index >= 0) {
      final workId = _workIdFromName(parts[index])!;
      // `RJ12345.lrc` 是常见的单文件歌词包结构。它携带作品号，但它
      // 本身仍是文件而不是作品目录；保留完整文件名并创建作品目录。
      if (isFile && index == parts.length - 1) {
        return '$workId/${parts.last}';
      }
      return [
        _normalizedFolderName(parts[index]),
        ...parts.skip(index + 1),
      ].join('/');
    }
    if (isFile && _isLyricFile(clean) && workIds.length == 1) {
      return '${workIds.first}/$clean';
    }
    return null;
  }

  static bool _isLyricFile(String path) =>
      supportedExtensions.contains(_extension(path));

  static Set<String> _archiveWorkIds(Archive archive) {
    final ids = <String>{};
    for (final entry in archive) {
      final clean = _safeArchivePath(entry.name);
      if (clean == null || clean.isEmpty || _ignored(clean)) continue;
      for (final part in clean.split('/')) {
        final workId = _workIdFromName(part);
        if (workId != null) {
          ids.add(workId);
          break;
        }
      }
      if (entry.isFile && _extension(clean) == '.zip') {
        final fileId = _workIdFromName(_fileStem(clean));
        if (fileId != null) ids.add(fileId);
      }
      // 不在这里递归读取内嵌 ZIP。大型前置包可能包含数千个作品包，
      // 递归预扫描会阻塞 UI，使进度弹窗只能闪现。每个内嵌包在实际
      // 解压时会按其自身文件名（如 RJ01000571.zip）取得作品号。
    }
    return ids;
  }

  /// 若包内路径没有作品号，则使用 ZIP 文件名（例如 VJ012072.zip）。
  /// 许多歌词包只有曲目目录和文件名，旧逻辑会因没有输出目录而静默跳过。
  static Set<String> _archiveWorkIdsWithFallback(
    Archive archive,
    String archivePath,
  ) {
    final ids = _archiveWorkIds(archive);
    if (ids.isNotEmpty) return ids;
    final stem = _fileStem(archivePath.replaceAll('\\', '/'));
    return _workIdFromName(stem) == null ? ids : {_normalizedFolderName(stem)};
  }

  /// 内嵌 ZIP 未标注作品号时，沿用外层单一作品号，避免其歌词被跳过。
  static Set<String> _nestedArchiveWorkIds(
    Archive archive,
    String archivePath,
    Set<String> inheritedWorkIds,
  ) {
    final ids = _archiveWorkIdsWithFallback(archive, archivePath);
    return ids.isEmpty ? inheritedWorkIds : ids;
  }

  static String _join(String a, String b) =>
      '$a${Platform.pathSeparator}${b.replaceAll('/', Platform.pathSeparator)}';
  static String _relative(String base, String path) => path
      .substring(base.length)
      .replaceAll('\\', '/')
      .replaceFirst(RegExp(r'^/'), '');
  static String _extension(String path) {
    final i = path.lastIndexOf('.');
    return i < 0 ? '' : path.substring(i).toLowerCase();
  }

  static String _parent(String path) {
    final i = path.lastIndexOf('/');
    return i < 0 ? '' : path.substring(0, i);
  }

  static bool _ignored(String path) => path
      .split('/')
      .any((p) => p == '__MACOSX' || p == '.DS_Store' || p == 'Thumbs.db');
  static String? _safeArchivePath(String raw) {
    final p = _cleanRelative(raw);
    if (p.isEmpty || p.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(p)) {
      return null;
    }
    final parts = p.split('/');
    if (parts.any((part) => part == '..' || part.isEmpty)) return null;
    return parts
        .map(_normalizedArchivePathPart)
        .map(_shortenPathPart)
        .join('/');
  }

  /// 目录名可以把“RJ12345 作品名”折叠成作品号，但 ZIP 文件名的扩展名
  /// 是类型判断的一部分。此前对 `RJ12345.zip` 套用目录规则会丢掉
  /// `.zip`，导致内嵌作品包被当作普通、不可导入文件而跳过。
  static String _normalizedArchivePathPart(String name) =>
      _extension(name).isEmpty ? _normalizedFolderName(name) : name;

  static bool _isWithin(String path, String parent) {
    final a = File(path).absolute.path.toLowerCase();
    final b = Directory(parent).absolute.path.toLowerCase();
    return a == b || a.startsWith('$b${Platform.pathSeparator}');
  }
}

// Construct isolate closures in a scope that contains only the transferable
// argument; closures inside service methods can capture its unsendable futures.
Future<List<LyricsLibraryRecord>> _decodeLibraryRecordsInBackground(
  String raw,
) => Isolate.run(() => _decodeLibraryRecords(raw));

Future<String> _encodeLibraryRecordsInBackground(
  List<LyricsLibraryRecord> records,
) => Isolate.run(() => _encodeLibraryRecords(records));

List<LyricsLibraryRecord> _decodeLibraryRecords(String raw) =>
    (jsonDecode(raw) as List)
        .whereType<Map>()
        .map((e) => LyricsLibraryRecord.fromJson(Map<String, dynamic>.from(e)))
        .where((e) => e.workId.isNotEmpty && e.relativePath.isNotEmpty)
        .toList();

String _encodeLibraryRecords(List<LyricsLibraryRecord> records) =>
    jsonEncode(records.map((record) => record.toJson()).toList());

class _LyricsImportResult {
  final Set<String> roots;
  final List<String> conflicts;
  final bool cancelled;
  const _LyricsImportResult(
    this.roots, {
    this.conflicts = const [],
    this.cancelled = false,
  });
}

class _LyricsImportCancelled implements Exception {
  const _LyricsImportCancelled();
}

Future<void> _lyricsArchiveWorker(List<Object?> args) async {
  final output = args[0] as SendPort;
  final source = args[1] as String;
  final sourceName = args[2] as String;
  final base = args[3] as String;
  final conflict = args[4] as LyricsImportConflict;
  final conflictsOnly = args[5] as bool;
  final service = LyricsLibraryService._(
    zipNameDecoder: (names) async {
      final reply = ReceivePort();
      try {
        output.send({
          'type': 'decode',
          'names': names,
          'reply': reply.sendPort,
        });
        return List<String?>.from(await reply.first as List);
      } finally {
        reply.close();
      }
    },
  );
  DateTime? lastProgress;
  String? lastPhase;
  void progress(LyricsImportProgress value) {
    final now = DateTime.now();
    if (value.phase != lastPhase ||
        lastProgress == null ||
        now.difference(lastProgress!) >= const Duration(milliseconds: 100) ||
        value.current >= value.total) {
      lastProgress = now;
      lastPhase = value.phase;
      output.send({'type': 'progress', 'progress': value});
    }
  }

  InputFileStream? input;
  final touched = <String>{};
  final conflicts = <String>[];
  late Map<String, Object?> response;
  try {
    input = InputFileStream(source);
    final archive = ZipDecoder().decodeStream(input);
    await service._repairZipEntryNamesFromFile(archive, source);
    final ids = LyricsLibraryService._archiveWorkIdsWithFallback(
      archive,
      sourceName,
    );
    var cancelled = false;
    if (conflictsOnly) {
      await service._collectArchiveConflicts(
        archive,
        base,
        conflicts,
        0,
        workIds: ids,
        budget: _ArchiveBudget(),
        onProgress: progress,
      );
    } else {
      try {
        await service._extractArchive(
          archive,
          base,
          conflict,
          0,
          workIds: ids,
          budget: _ArchiveBudget(),
          onProgress: progress,
          touchedRoots: touched,
        );
      } on _LyricsImportCancelled {
        cancelled = true;
      }
    }
    response = {
      'type': 'done',
      'result': _LyricsImportResult(
        touched,
        conflicts: conflicts,
        cancelled: cancelled,
      ),
    };
  } catch (error, stack) {
    response = {
      'type': 'error',
      'roots': touched,
      'error': error.toString(),
      'stack': stack.toString(),
    };
  } finally {
    input?.closeSync();
  }
  output.send(response);
}
