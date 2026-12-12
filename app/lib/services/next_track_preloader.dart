import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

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
    required this.token,
    required this.sourceUrl,
    required this.upstreamUri,
    required this.upstreamHeaders,
    required this.isDlsite,
    required this.file,
    required this.cachedBytes,
    required this.totalBytes,
    required this.isComplete,
    required this.contentType,
    required this.etag,
    required this.lastModified,
    required this.createdAt,
  });

  final String token;
  final String sourceUrl;
  final Uri upstreamUri;
  final Map<String, String> upstreamHeaders;
  final bool isDlsite;
  final File file;
  final int cachedBytes;
  final int? totalBytes;
  final bool isComplete;
  final String? contentType;
  final String? etag;
  final String? lastModified;
  final DateTime createdAt;
}

class _ByteRange {
  const _ByteRange({
    required this.start,
    required this.end,
    required this.isRangeRequest,
  });

  final int start;
  final int end;
  final bool isRangeRequest;
}

/// 低内存下一首音频预加载器。
///
/// 参考 ExoPlayer (Media3) 的有界头部预缓存机制：
/// - 仅预加载队列中的下一首（不预加载后续多首）；
/// - 仅预加载开头的有界字节段（默认 2 MiB），直接流式写入临时磁盘文件；
/// - 驻留内存仅保存轻量元数据，不把整首音频缓存在内存；
/// - 完整文件 <= 2 MiB 时直接交由 mpv 打开磁盘文件；大于 2 MiB 时通过轻量
///   本地 HTTP Range 代理先读磁盘缓存段、再无缝拼接上游剩余 Range 流。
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

  static const int defaultMaxPreloadBytes = 2 * 1024 * 1024;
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
  final Map<String, _PreloadEntry> _servedEntries = {};

  HttpServer? _server;
  Future<HttpServer>? _serverStarting;
  bool _bound = false;
  bool _buffering = false;

  @visibleForTesting
  int get servedEntryCount => _servedEntries.length;

  @visibleForTesting
  bool get hasReadyEntry => _readyEntry != null;

  @visibleForTesting
  int? get readyCachedBytes => _readyEntry?.cachedBytes;

  @visibleForTesting
  bool? get readyIsComplete => _readyEntry?.isComplete;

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
    _retireEntry(_activeEntry);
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
    if (work != null) {
      final local = DownloadManager.instance.localPathFor(
        server: ApiService.resolveBase(app),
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
    if (!entry.file.existsSync()) return false;
    if (entry.isDlsite &&
        DateTime.now().difference(entry.createdAt) >= dlsiteUrlTtl) {
      return false;
    }
    return true;
  }

  /// 预加载指定网络媒体开头的有界字节段到临时磁盘文件。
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

      final dir = await _cacheDirResolver();
      if (opGeneration != _generation) return;
      await dir.create(recursive: true);

      final seq = ++_fileSeq;
      final token = '${DateTime.now().microsecondsSinceEpoch}_$seq';
      final ext = _extractAudioExt(sourceUrl);
      final targetFile = File(
        '${dir.path}${Platform.pathSeparator}$_filePrefix$seq$ext',
      );
      partFile = File('${targetFile.path}.part');
      _inflightPartFile = partFile;

      client = HttpClient()
        ..autoUncompress = false
        ..connectionTimeout = const Duration(seconds: 15)
        ..idleTimeout = const Duration(seconds: 30);
      _inflightClient = client;

      final req = await client.getUrl(upstream.uri);
      upstream.headers.forEach(req.headers.set);
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-${maxPreloadBytes - 1}');

      final resp = await req.close();
      if (opGeneration != _generation) {
        client.close(force: true);
        return;
      }

      final status = resp.statusCode;
      int? totalBytes;
      if (status == HttpStatus.partialContent) {
        final contentRange = resp.headers.value(
          HttpHeaders.contentRangeHeader,
        );
        totalBytes = _parseContentRangeTotal(contentRange);
      } else if (status == HttpStatus.ok) {
        final contentLen = resp.contentLength;
        if (contentLen <= 0 || contentLen > maxPreloadBytes) {
          // 服务端忽略 Range 且文件超过预加载上限（或长度未知）：立即放弃，避免整首下载。
          client.close(force: true);
          return;
        }
        totalBytes = contentLen;
      } else {
        client.close(force: true);
        return;
      }

      final encoding = resp.headers.value(HttpHeaders.contentEncodingHeader);
      if (encoding != null && encoding.toLowerCase() != 'identity') {
        client.close(force: true);
        return;
      }

      sink = partFile.openWrite();
      var written = 0;
      var abortedForOverflow = false;
      await for (final chunk in resp) {
        if (opGeneration != _generation) {
          abortedForOverflow = true;
          break;
        }
        final remaining = maxPreloadBytes - written;
        if (remaining <= 0) {
          abortedForOverflow = true;
          break;
        }
        if (chunk.length > remaining) {
          sink.add(chunk.sublist(0, remaining));
          written += remaining;
          abortedForOverflow = true;
          break;
        }
        sink.add(chunk);
        written += chunk.length;
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (opGeneration != _generation || written == 0) {
        await _safeDeleteFile(partFile);
        return;
      }
      if (abortedForOverflow && totalBytes == null) {
        await _safeDeleteFile(partFile);
        return;
      }

      final isComplete = totalBytes != null && written >= totalBytes;
      if (!isComplete && totalBytes == null) {
        // 无法得知总长度时无法构造精确 Content-Length / Range 拼接响应。
        await _safeDeleteFile(partFile);
        return;
      }

      if (await targetFile.exists()) {
        await _safeDeleteFile(targetFile);
      }
      await partFile.rename(targetFile.path);
      _inflightPartFile = null;

      final entry = _PreloadEntry(
        token: token,
        sourceUrl: sourceUrl,
        upstreamUri: upstream.uri,
        upstreamHeaders: Map<String, String>.unmodifiable(upstream.headers),
        isDlsite: upstream.isDlsite,
        file: targetFile,
        cachedBytes: written,
        totalBytes: totalBytes,
        isComplete: isComplete,
        contentType: resp.headers.value(HttpHeaders.contentTypeHeader),
        etag: resp.headers.value(HttpHeaders.etagHeader),
        lastModified: resp.headers.value(HttpHeaders.lastModifiedHeader),
        createdAt: DateTime.now(),
      );

      final prevReady = _readyEntry;
      _readyEntry = entry;
      if (prevReady != null && !identical(prevReady, entry)) {
        _deleteEntry(prevReady);
      }
      if (AppLog.enabled) {
        AppLog.record(
          'next-track preload ready bytes=$written total=$totalBytes complete=$isComplete',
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
        unawaited(_safeDeleteFile(partFile));
      }
    }
  }

  /// 消费命中当前曲目的预加载缓存；未命中时返回 null 并由常规流程打开。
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
      // 前台即将打开新媒体：立即取消未完成的后台预加载，避免抢占带宽。
      _generation++;
      _cancelInflight();
      if (ready != null && ready.sourceUrl != sourceUrl) {
        _deleteEntry(ready);
        _readyEntry = null;
      } else if (ready != null && !_isEntryFresh(ready)) {
        _deleteEntry(ready);
        _readyEntry = null;
      }
      _retireEntry(_activeEntry);
      _activeEntry = null;
      return null;
    }

    _readyEntry = null;
    _retireEntry(_activeEntry);
    _activeEntry = ready;

    if (ready.isComplete) {
      return Media(ready.file.path);
    }

    try {
      final server = await _ensureServer();
      _servedEntries[ready.token] = ready;
      return Media(
        'http://127.0.0.1:${server.port}/preload?token=${Uri.encodeQueryComponent(ready.token)}',
      );
    } catch (_) {
      _retireEntry(_activeEntry);
      _activeEntry = null;
      return null;
    }
  }

  /// 清理全部缓存与本地代理服务（主要用于测试退出或重置）。
  Future<void> dispose() async {
    onPlaybackStopped();
    final server = _server;
    _server = null;
    _serverStarting = null;
    if (server != null) {
      await server.close(force: true);
    }
    for (final entry in _servedEntries.values.toList()) {
      _deleteEntry(entry);
    }
    _servedEntries.clear();
  }

  Future<HttpServer> _ensureServer() async {
    final existing = _server;
    if (existing != null) return existing;
    final starting = _serverStarting;
    if (starting != null) return starting;
    final future = HttpServer.bind(InternetAddress.loopbackIPv4, 0).then((s) {
      _server = s;
      s.listen(_handleProxyRequest, onError: (_) {});
      return s;
    });
    _serverStarting = future;
    try {
      return await future;
    } finally {
      if (identical(_serverStarting, future)) {
        _serverStarting = null;
      }
    }
  }

  Future<void> _handleProxyRequest(HttpRequest request) async {
    final response = request.response;
    response.bufferOutput = false;
    try {
      if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        await response.close();
        return;
      }
      if (request.uri.path != '/preload') {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      final token = request.uri.queryParameters['token'];
      final entry = token == null ? null : _servedEntries[token];
      if (entry == null || !entry.file.existsSync() || entry.totalBytes == null) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }

      final total = entry.totalBytes!;
      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      final parsedRange = _parseRequestRange(rangeHeader, total);
      if (parsedRange == null) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
        response.contentLength = 0;
        await response.close();
        return;
      }

      final start = parsedRange.start;
      final end = parsedRange.end;
      final contentLength = end - start + 1;

      response.statusCode = parsedRange.isRangeRequest
          ? HttpStatus.partialContent
          : HttpStatus.ok;
      response.contentLength = contentLength;
      response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      if (entry.contentType != null && entry.contentType!.isNotEmpty) {
        response.headers.set(HttpHeaders.contentTypeHeader, entry.contentType!);
      }
      if (entry.etag != null && entry.etag!.isNotEmpty) {
        response.headers.set(HttpHeaders.etagHeader, entry.etag!);
      }
      if (entry.lastModified != null && entry.lastModified!.isNotEmpty) {
        response.headers.set(
          HttpHeaders.lastModifiedHeader,
          entry.lastModified!,
        );
      }
      if (parsedRange.isRangeRequest) {
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/$total',
        );
      }

      if (request.method == 'HEAD') {
        await response.close();
        return;
      }

      if (start < entry.cachedBytes) {
        final diskEnd = math.min(end, entry.cachedBytes - 1);
        await response.addStream(entry.file.openRead(start, diskEnd + 1));
      }

      if (end >= entry.cachedBytes) {
        final upstreamStart = math.max(start, entry.cachedBytes);
        await _pipeUpstreamRange(
          entry: entry,
          start: upstreamStart,
          end: end,
          response: response,
        );
      }

      await response.close();
    } catch (_) {
      try {
        await response.close();
      } catch (_) {}
    }
  }

  Future<void> _pipeUpstreamRange({
    required _PreloadEntry entry,
    required int start,
    required int end,
    required HttpResponse response,
  }) async {
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(minutes: 5);
    try {
      final req = await client.getUrl(entry.upstreamUri);
      entry.upstreamHeaders.forEach(req.headers.set);
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
      final validator = entry.etag ?? entry.lastModified;
      if (validator != null && validator.isNotEmpty) {
        req.headers.set(HttpHeaders.ifRangeHeader, validator);
      }
      final upstreamResp = await req.close();
      if (upstreamResp.statusCode == HttpStatus.partialContent) {
        await response.addStream(upstreamResp);
        return;
      }
      if (upstreamResp.statusCode == HttpStatus.ok && start == 0) {
        await response.addStream(upstreamResp);
        return;
      }
      // 上游状态异常时中止当前响应，交由播放器触发正常重连。
      client.close(force: true);
      throw HttpException('Unexpected upstream status ${upstreamResp.statusCode}');
    } finally {
      client.close(force: true);
    }
  }

  void _retireEntry(_PreloadEntry? entry) {
    if (entry == null) return;
    _servedEntries.remove(entry.token);
    _deleteEntry(entry);
  }

  void _deleteEntry(_PreloadEntry? entry) {
    if (entry == null) return;
    unawaited(_safeDeleteFile(entry.file));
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

  static _ByteRange? _parseRequestRange(String? header, int total) {
    if (total <= 0) return null;
    if (header == null || header.trim().isEmpty) {
      return _ByteRange(start: 0, end: total - 1, isRangeRequest: false);
    }
    final normalized = header.trim();
    if (!normalized.toLowerCase().startsWith('bytes=')) return null;
    final spec = normalized.substring(6).trim();
    if (spec.isEmpty || spec.contains(',')) return null;
    final dash = spec.indexOf('-');
    if (dash < 0) return null;
    final startPart = spec.substring(0, dash).trim();
    final endPart = spec.substring(dash + 1).trim();
    if (startPart.isEmpty) {
      final suffix = int.tryParse(endPart);
      if (suffix == null || suffix <= 0) return null;
      final start = math.max(0, total - suffix);
      return _ByteRange(start: start, end: total - 1, isRangeRequest: true);
    }
    final start = int.tryParse(startPart);
    if (start == null || start < 0 || start >= total) return null;
    if (endPart.isEmpty) {
      return _ByteRange(start: start, end: total - 1, isRangeRequest: true);
    }
    final parsedEnd = int.tryParse(endPart);
    if (parsedEnd == null || parsedEnd < start) return null;
    final end = math.min(parsedEnd, total - 1);
    return _ByteRange(start: start, end: end, isRangeRequest: true);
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
