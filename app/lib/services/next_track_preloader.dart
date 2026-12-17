import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:media_kit/media_kit.dart' hide Track;
import 'package:path_provider/path_provider.dart';

import '../data.dart';
import '../src/rust/api/proxy.dart';
import '../src/rust/api/simple.dart';
import 'api_service.dart';
import 'app_log.dart';
import 'download_service.dart';
import 'player_service.dart';

/// 预加载请求解析出的真实上游地址与请求头。
class UpstreamMediaTarget {
  const UpstreamMediaTarget({
    required this.uri,
    this.headers = const {},
    this.isDlsite = false,
  });

  final Uri uri;
  final Map<String, String> headers;
  final bool isDlsite;
}

class _PreloadEntry {
  _PreloadEntry({
    required this.sourceUrl,
    required this.upstreamUri,
    required this.isDlsite,
    required this.file,
    required this.cachedBytes,
    required this.totalBytes,
    required this.createdAt,
  });

  final String sourceUrl;
  final Uri upstreamUri;
  final bool isDlsite;
  final File? file;
  final int cachedBytes;
  final int? totalBytes;
  final DateTime createdAt;

  bool get hasLocalFile => file != null;
}

/// 低内存下一首音频预加载器（无本地 HTTP 拼接代理）。
///
/// - 仅在当前曲目缓冲充足、防抖后预热下一首；
/// - 先发轻量 `HEAD`（或 `bytes=0-0` 探测）预热连接与 TLS 会话并校验总长度；
/// - 仅当整首音频 `<= maxPreloadBytes`（默认 8 MiB）时，单次完整下载到
///   临时磁盘文件并严格校验 `written == totalBytes` 后再供播放器直接打开；
/// - 大于阈值或长度未知的音频不做分片/Range 拼接，只保留连接预热与
///   DLsite 签名地址预解析，仍交由 mpv 原生流式读取，确保音频帧零错位。
class NextTrackPreloader {
  NextTrackPreloader._({
    Future<Directory> Function()? cacheDirResolver,
    Future<UpstreamMediaTarget> Function(String sourceUrl)? resolveUpstream,
    this.maxPreloadBytes = defaultMaxPreloadBytes,
    this.debounce = defaultDebounce,
    this.dlsiteUrlTtl = dlsiteSignedUrlTtl,
  }) : _cacheDirResolver = cacheDirResolver ?? getTemporaryDirectory,
       _resolveUpstream = resolveUpstream ?? _defaultResolveUpstream;

  @visibleForTesting
  factory NextTrackPreloader.forTesting({
    required Directory cacheDir,
    Future<UpstreamMediaTarget> Function(String sourceUrl)? resolveUpstream,
    int maxPreloadBytes = defaultMaxPreloadBytes,
    Duration debounce = Duration.zero,
    Duration dlsiteUrlTtl = dlsiteSignedUrlTtl,
  }) => NextTrackPreloader._(
    cacheDirResolver: () async => cacheDir,
    resolveUpstream: resolveUpstream,
    maxPreloadBytes: maxPreloadBytes,
    debounce: debounce,
    dlsiteUrlTtl: dlsiteUrlTtl,
  );

  static final NextTrackPreloader instance = NextTrackPreloader._();

  static const int defaultMaxPreloadBytes = 8 * 1024 * 1024;
  static const Duration defaultDebounce = Duration(seconds: 3);
  static const Duration dlsiteSignedUrlTtl = Duration(minutes: 5);
  static const String _filePrefix = 'kikoeta_preload_';
  static final RegExp _audioExtPattern = RegExp(
    r'\.(mp3|wav|flac|m4a|aac|ogg|opus)$',
    caseSensitive: false,
  );

  final Future<Directory> Function() _cacheDirResolver;
  final Future<UpstreamMediaTarget> Function(String sourceUrl) _resolveUpstream;
  final int maxPreloadBytes;
  final Duration debounce;
  final Duration dlsiteUrlTtl;

  AppState? _app;
  final List<StreamSubscription> _subs = [];
  Timer? _debounceTimer;
  int _generation = 0;
  int _fileSeq = 0;

  String? _targetUrl;
  String? _inflightUrl;
  HttpClient? _inflightClient;
  File? _inflightPartFile;

  _PreloadEntry? _readyEntry;
  _PreloadEntry? _activeEntry;
  bool _bound = false;
  bool _buffering = false;

  @visibleForTesting
  bool get hasReadyEntry => _readyEntry != null;

  @visibleForTesting
  bool get hasReadyLocalFile => _readyEntry?.hasLocalFile ?? false;

  @visibleForTesting
  int? get readyCachedBytes => _readyEntry?.cachedBytes;

  @visibleForTesting
  int? get readyTotalBytes => _readyEntry?.totalBytes;

  /// 根据当前播放模式与队列计算需要预加载的下一首曲目。
  static MediaNode? resolveNextTrack(AppState app) {
    final queue = app.queue;
    if (queue.isEmpty) return null;
    if (app.playMode == 2) return null; // 单曲循环不预加载下一首
    final idx = app.trackIdx;
    if (idx < 0 || idx >= queue.length) return null;
    if (app.playMode == 1) {
      if (queue.length <= 1) return null;
      return queue[(idx + 1) % queue.length];
    }
    if (idx + 1 >= queue.length) return null;
    return queue[idx + 1];
  }

  /// 绑定全局播放状态与播放器生命周期事件（幂等）。
  void bind(AppState app) {
    if (_bound && identical(_app, app)) return;
    _app?.removeListener(_scheduleEvaluate);
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();

    _app = app;
    _bound = true;
    unawaited(_cleanupStaleFiles());

    app.addListener(_scheduleEvaluate);
    _subs.add(
      AppPlayer.instance.playing.listen((_) => _scheduleEvaluate()),
    );
    _subs.add(
      AppPlayer.instance.buffering.listen((b) {
        _buffering = b;
        _scheduleEvaluate();
      }),
    );
    _subs.add(
      AppPlayer.instance.buffer.listen((_) => _scheduleEvaluate()),
    );
    _subs.add(
      AppPlayer.instance.released.listen((_) => onPlaybackStopped()),
    );
    _scheduleEvaluate();
  }

  /// 停止播放或释放媒体时清理挂起与已缓存的预加载状态。
  void onPlaybackStopped() {
    _generation++;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _targetUrl = null;
    _cancelInflight();
    _deleteEntry(_readyEntry);
    _readyEntry = null;
    _deleteEntry(_activeEntry);
    _activeEntry = null;
  }

  void _scheduleEvaluate() {
    final app = _app;
    if (app == null) return;
    final player = AppPlayer.instance;
    if (!player.opened ||
        !player.isNowPlaying ||
        player.isReconnecting ||
        _buffering) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
      return;
    }

    final nextTrack = resolveNextTrack(app);
    final url = nextTrack?.url;
    if (nextTrack == null || url == null || url.isEmpty) {
      _clearPendingTarget();
      return;
    }

    final work = app.currentWork;
    final server = work == null ? '' : ApiService.resolveBase(app);
    final currentTrack =
        app.trackIdx >= 0 && app.trackIdx < app.queue.length
        ? app.queue[app.trackIdx]
        : null;
    final currentLocal =
        work != null &&
        currentTrack != null &&
        DownloadManager.instance.localPathFor(
              server: server,
              work: work,
              node: currentTrack,
            ) !=
            null;
    final dur = player.currentDuration;
    if (!currentLocal && dur > 0) {
      final bufferedAhead = player.currentBuffer - player.currentPosition;
      final remaining = dur - player.currentPosition;
      if (bufferedAhead < 30 &&
          remaining > 30 &&
          player.currentBuffer < dur - 2) {
        _debounceTimer?.cancel();
        _debounceTimer = null;
        return;
      }
    }

    if (work != null) {
      final local = DownloadManager.instance.localPathFor(
        server: server,
        work: work,
        node: nextTrack,
      );
      if (local != null) {
        _clearPendingTarget();
        return;
      }
    }

    if (_readyEntry?.sourceUrl == url && _isEntryFresh(_readyEntry!)) {
      _targetUrl = url;
      return;
    }
    if (_targetUrl == url &&
        (_inflightUrl == url || (_debounceTimer?.isActive ?? false))) {
      return;
    }

    _clearPendingTarget();
    _targetUrl = url;
    final generation = ++_generation;
    _debounceTimer = Timer(debounce, () {
      if (generation != _generation || _targetUrl != url) return;
      unawaited(preloadUrl(url, generation: generation));
    });
  }

  void _clearPendingTarget() {
    _generation++;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _targetUrl = null;
    _cancelInflight();
    _deleteEntry(_readyEntry);
    _readyEntry = null;
  }

  void _cancelInflight() {
    _inflightUrl = null;
    final client = _inflightClient;
    _inflightClient = null;
    if (client != null) {
      try {
        client.close(force: true);
      } catch (_) {}
    }
    final part = _inflightPartFile;
    _inflightPartFile = null;
    if (part != null) {
      unawaited(_safeDeleteFile(part));
    }
  }

  bool _isEntryFresh(_PreloadEntry entry) {
    final file = entry.file;
    if (file != null && !file.existsSync()) return false;
    if (entry.isDlsite &&
        DateTime.now().difference(entry.createdAt) >= dlsiteUrlTtl) {
      return false;
    }
    return true;
  }

  /// 预热下一首连接并在体积 `<= maxPreloadBytes` 时完整落盘缓存。
  Future<void> preloadUrl(String sourceUrl, {int? generation}) async {
    final opGeneration = generation ?? ++_generation;
    if (_readyEntry?.sourceUrl == sourceUrl && _isEntryFresh(_readyEntry!)) {
      return;
    }
    _cancelInflight();
    _inflightUrl = sourceUrl;

    HttpClient? client;
    IOSink? sink;
    File? partFile;
    try {
      final upstream = await _resolveUpstream(sourceUrl);
      if (opGeneration != _generation) return;

      client = HttpClient()
        ..autoUncompress = false
        ..connectionTimeout = const Duration(seconds: 15)
        ..idleTimeout = const Duration(seconds: 30);
      _inflightClient = client;

      final totalBytes = await _probeTotalBytes(
        client: client,
        upstream: upstream,
      );
      if (opGeneration != _generation) return;

      if (totalBytes == null ||
          totalBytes <= 0 ||
          totalBytes > maxPreloadBytes) {
        // 大文件或未知大小：不做部分分片代理，仅保留连接预热与签名地址预解析。
        final entry = _PreloadEntry(
          sourceUrl: sourceUrl,
          upstreamUri: upstream.uri,
          isDlsite: upstream.isDlsite,
          file: null,
          cachedBytes: 0,
          totalBytes: totalBytes,
          createdAt: DateTime.now(),
        );
        final prevReady = _readyEntry;
        _readyEntry = entry;
        if (prevReady != null && !identical(prevReady, entry)) {
          _deleteEntry(prevReady);
        }
        if (AppLog.enabled) {
          AppLog.record(
            'next-track prewarmed total=${totalBytes ?? -1} dlsite=${upstream.isDlsite}',
          );
        }
        return;
      }

      final dir = await _cacheDirResolver();
      if (opGeneration != _generation) return;
      await dir.create(recursive: true);

      final seq = ++_fileSeq;
      final ext = _extractAudioExt(sourceUrl);
      final targetFile = File(
        '${dir.path}${Platform.pathSeparator}$_filePrefix$seq$ext',
      );
      partFile = File('${targetFile.path}.part');
      _inflightPartFile = partFile;

      final req = await client.getUrl(upstream.uri);
      upstream.headers.forEach(req.headers.set);
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');

      final resp = await req.close();
      if (opGeneration != _generation) {
        client.close(force: true);
        return;
      }
      if (resp.statusCode != HttpStatus.ok) {
        client.close(force: true);
        return;
      }
      final encoding = resp.headers.value(HttpHeaders.contentEncodingHeader);
      if (encoding != null && encoding.toLowerCase() != 'identity') {
        client.close(force: true);
        return;
      }
      if (resp.contentLength > 0 && resp.contentLength != totalBytes) {
        client.close(force: true);
        return;
      }

      sink = partFile.openWrite();
      var written = 0;
      var aborted = false;
      await for (final chunk in resp) {
        if (opGeneration != _generation) {
          aborted = true;
          break;
        }
        if (written + chunk.length > totalBytes ||
            written + chunk.length > maxPreloadBytes) {
          aborted = true;
          break;
        }
        sink.add(chunk);
        written += chunk.length;
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (aborted || opGeneration != _generation || written != totalBytes) {
        await _safeDeleteFile(partFile);
        return;
      }

      if (await targetFile.exists()) {
        await _safeDeleteFile(targetFile);
      }
      await partFile.rename(targetFile.path);
      _inflightPartFile = null;

      final entry = _PreloadEntry(
        sourceUrl: sourceUrl,
        upstreamUri: upstream.uri,
        isDlsite: upstream.isDlsite,
        file: targetFile,
        cachedBytes: written,
        totalBytes: totalBytes,
        createdAt: DateTime.now(),
      );

      final prevReady = _readyEntry;
      _readyEntry = entry;
      if (prevReady != null && !identical(prevReady, entry)) {
        _deleteEntry(prevReady);
      }
      if (AppLog.enabled) {
        AppLog.record(
          'next-track preload complete bytes=$written total=$totalBytes',
        );
      }
    } catch (_) {
      // 预加载属于尽力优化，失败静默退回普通点播流程。
    } finally {
      if (sink != null) {
        try {
          await sink.close();
        } catch (_) {}
      }
      if (identical(_inflightClient, client)) {
        _inflightClient = null;
      }
      try {
        client?.close(force: true);
      } catch (_) {}
      if (_inflightUrl == sourceUrl) {
        _inflightUrl = null;
      }
      if (partFile != null && identical(_inflightPartFile, partFile)) {
        _inflightPartFile = null;
        await _safeDeleteFile(partFile);
      }
    }
  }

  Future<int?> _probeTotalBytes({
    required HttpClient client,
    required UpstreamMediaTarget upstream,
  }) async {
    try {
      final headReq = await client.openUrl('HEAD', upstream.uri);
      upstream.headers.forEach(headReq.headers.set);
      headReq.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final headResp = await headReq.close();
      await headResp.drain<void>();
      if ((headResp.statusCode == HttpStatus.ok ||
              headResp.statusCode == HttpStatus.partialContent) &&
          headResp.contentLength > 0) {
        return headResp.contentLength;
      }
      if (headResp.statusCode != HttpStatus.methodNotAllowed &&
          headResp.statusCode != HttpStatus.notImplemented &&
          headResp.statusCode != HttpStatus.ok) {
        return null;
      }
    } catch (_) {
      return null;
    }

    // 部分站点不支持 HEAD 或省略 Content-Length 时，仅探测 1 字节读取总长度。
    final probeReq = await client.getUrl(upstream.uri);
    upstream.headers.forEach(probeReq.headers.set);
    probeReq.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    probeReq.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
    final probeResp = await probeReq.close();
    int? total;
    if (probeResp.statusCode == HttpStatus.partialContent) {
      total = _parseContentRangeTotal(
        probeResp.headers.value(HttpHeaders.contentRangeHeader),
      );
    } else if (probeResp.statusCode == HttpStatus.ok &&
        probeResp.contentLength > 0) {
      total = probeResp.contentLength;
    }
    final sub = probeResp.listen((_) {});
    await sub.cancel();
    return total;
  }

  /// 消费命中当前曲目的预加载资源；仅返回完整磁盘文件或已签名直连地址。
  Future<Media?> consumePreloadedMedia(String sourceUrl) async {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    if (_targetUrl == sourceUrl) {
      _targetUrl = null;
    }

    final ready = _readyEntry;
    if (ready == null ||
        ready.sourceUrl != sourceUrl ||
        !_isEntryFresh(ready)) {
      _generation++;
      _cancelInflight();
      if (ready != null) {
        _deleteEntry(ready);
        _readyEntry = null;
      }
      _deleteEntry(_activeEntry);
      _activeEntry = null;
      return null;
    }

    _readyEntry = null;
    _deleteEntry(_activeEntry);
    _activeEntry = null;

    final file = ready.file;
    if (file != null) {
      _activeEntry = ready;
      return Media(file.path);
    }
    if (ready.isDlsite) {
      return Media(ready.upstreamUri.toString());
    }
    return null;
  }

  /// 清理全部缓存（主要用于测试退出或重置）。
  Future<void> dispose() async {
    _generation++;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _targetUrl = null;
    _cancelInflight();
    final readyFile = _readyEntry?.file;
    _readyEntry = null;
    final activeFile = _activeEntry?.file;
    _activeEntry = null;
    if (readyFile != null) await _safeDeleteFile(readyFile);
    if (activeFile != null) await _safeDeleteFile(activeFile);
  }

  void _deleteEntry(_PreloadEntry? entry) {
    final file = entry?.file;
    if (file == null) return;
    unawaited(_safeDeleteFile(file));
  }

  Future<void> _cleanupStaleFiles() async {
    try {
      final dir = await _cacheDirResolver();
      if (!await dir.exists()) return;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          final name = entity.uri.pathSegments.isEmpty
              ? ''
              : entity.uri.pathSegments.last;
          if (name.startsWith(_filePrefix)) {
            await _safeDeleteFile(entity);
          }
        }
      }
    } catch (_) {}
  }

  static Future<void> _safeDeleteFile(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Windows 下文件句柄刚释放时可能短暂占用，忽略即可。
    }
  }

  static String _extractAudioExt(String url) {
    final uri = Uri.tryParse(url);
    final path = uri?.path ?? url;
    final match = _audioExtPattern.firstMatch(path);
    return match?.group(0) ?? '.bin';
  }

  static int? _parseContentRangeTotal(String? header) {
    if (header == null) return null;
    final slash = header.lastIndexOf('/');
    if (slash < 0) return null;
    final raw = header.substring(slash + 1).trim();
    if (raw == '*') return null;
    final total = int.tryParse(raw);
    return total != null && total > 0 ? total : null;
  }

  static Future<UpstreamMediaTarget> _defaultResolveUpstream(
    String sourceUrl,
  ) async {
    if (sourceUrl.startsWith('dlsite-play:')) {
      final signedUrl = await ApiService.resolveActiveMediaUrl(sourceUrl);
      return UpstreamMediaTarget(
        uri: Uri.parse(signedUrl),
        headers: const {},
        isDlsite: true,
      );
    }
    final httpProxy = await httpProxyConfig();
    final direct = Platform.isAndroid && httpProxy == null;
    final mediaUrl = direct ? sourceUrl : apiStreamProxyUrl(url: sourceUrl);
    final uri = Uri.tryParse(sourceUrl);
    final base = uri == null || !uri.hasScheme
        ? ''
        : '${uri.scheme}://${uri.authority}';
    final token = base.isNotEmpty ? getToken(base: base) : null;
    return UpstreamMediaTarget(
      uri: Uri.parse(mediaUrl),
      headers: direct && token != null && token.isNotEmpty
          ? {'Authorization': 'Bearer $token'}
          : const {},
    );
  }
}
