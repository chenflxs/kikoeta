import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'portable_backup.dart';

enum SyncResolution { local, cloud, merge }

class WebDavException implements Exception {
  final String code;
  final int? status;
  const WebDavException(this.code, [this.status]);
  @override
  String toString() => status == null ? code : '$code (HTTP $status)';
}

class WebDavCancellation {
  final _listeners = <void Function()>{};
  bool _cancelled = false;
  bool get cancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    for (final abort in _listeners) {
      abort();
    }
  }

  void check() {
    if (_cancelled) throw const WebDavException('webdavSyncCancelled');
  }
}

class WebDavConfig {
  static final _schemePrefix = RegExp(
    r'^[a-z][a-z0-9+.-]*://|^https?:(?![0-9])',
    caseSensitive: false,
  );
  final String url;
  final String username;
  final String password;
  final String folder;
  const WebDavConfig({
    required this.url,
    required this.username,
    required this.password,
    this.folder = 'Kikoeta',
  });

  String get normalizedUrl {
    final input = url.trim();
    if (_schemePrefix.hasMatch(input)) return input;
    return input.startsWith('//') ? 'http:$input' : 'http://$input';
  }

  Uri get directory {
    final base = Uri.tryParse(normalizedUrl);
    if (base == null ||
        (base.scheme != 'http' && base.scheme != 'https') ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        username.trim().isEmpty ||
        username.contains(':') ||
        password.isEmpty ||
        folder.isEmpty ||
        folder == '.' ||
        folder == '..' ||
        folder.contains(RegExp(r'[/\\]'))) {
      throw const WebDavException('webdavInvalidConfig');
    }
    return base.replace(
      pathSegments: [
        ...base.pathSegments.where((s) => s.isNotEmpty),
        folder,
        '',
      ],
    );
  }
}

class WebDavFile {
  final Uint8List bytes;
  final String? etag;
  const WebDavFile(this.bytes, this.etag);
}

/// RFC 4918 collections and RFC 9110 conditional writes. No redirect may
/// forward the Basic credential.
class WebDavClient {
  final WebDavConfig config;
  final http.Client Function() _createClient;
  final http.Client? _session;
  final WebDavCancellation? _cancellation;
  static const _timeout = Duration(seconds: 45);
  static const _uploadTimeout = Duration(minutes: 10);
  static const _uploadIdleTimeout = Duration(seconds: 60);

  WebDavClient(this.config, {http.Client Function()? createClient})
    : _createClient =
          createClient ??
          (() => IOClient(
            HttpClient()..connectionTimeout = const Duration(seconds: 15),
          )),
      _session = null,
      _cancellation = null;

  WebDavClient._(
    this.config,
    this._createClient,
    this._session,
    this._cancellation,
  );

  WebDavClient withCancellation(WebDavCancellation cancellation) =>
      WebDavClient._(config, _createClient, _session, cancellation);

  void checkCancelled() => _cancellation?.check();

  bool get cancelled => _cancellation?.cancelled ?? false;

  Future<T> withSession<T>(Future<T> Function(WebDavClient) operation) async {
    final client = _createClient();
    try {
      return await operation(
        WebDavClient._(config, _createClient, client, _cancellation),
      );
    } finally {
      client.close();
    }
  }

  Uri get fileUri => config.directory.resolve('backup-v1.json');

  Future<T> _run<T>(
    Future<T> Function(http.Client, Completer<void>) operation, {
    bool finishOnCancel = false,
  }) async {
    final cancellation = finishOnCancel ? null : _cancellation;
    cancellation?.check();
    final client = _session ?? _createClient();
    final abort = Completer<void>();
    void cancelRequest() {
      if (!abort.isCompleted) abort.complete();
    }

    cancellation?._listeners.add(cancelRequest);
    try {
      final result = await operation(client, abort);
      cancellation?.check();
      return result;
    } on TimeoutException {
      cancellation?.check();
      throw const WebDavException('webdavTimeout');
    } on http.RequestAbortedException {
      cancellation?.check();
      throw const WebDavException('webdavNetworkError');
    } on http.ClientException {
      cancellation?.check();
      throw const WebDavException('webdavNetworkError');
    } on SocketException {
      cancellation?.check();
      throw const WebDavException('webdavNetworkError');
    } on HandshakeException {
      cancellation?.check();
      throw const WebDavException('webdavNetworkError');
    } finally {
      cancellation?._listeners.remove(cancelRequest);
      if (_session == null) client.close();
    }
  }

  void _authorize(http.BaseRequest request, Map<String, String> headers) {
    request
      ..followRedirects = false
      ..headers.addAll({
        'Authorization':
            'Basic ${base64Encode(utf8.encode('${config.username}:${config.password}'))}',
        ...headers,
      });
  }

  Future<http.Response> request(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    List<int>? bytes,
    int maxResponseBytes = PortableBackup.maxBytes,
    bool finishOnCancel = false,
    void Function(int received, int total)? onReadProgress,
  }) => _run((client, abort) async {
    return await (() async {
      final request = http.AbortableRequest(
        method,
        uri,
        abortTrigger: abort.future,
      );
      _authorize(request, headers);
      if (bytes != null) request.bodyBytes = bytes;
      final response = await client.send(request);
      final total = response.statusCode == 200 ? response.contentLength : null;
      if (method != 'HEAD' &&
          (response.contentLength ?? 0) > maxResponseBytes) {
        throw const WebDavException('backupTooLarge');
      }
      final body = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        body.add(chunk);
        if (body.length > maxResponseBytes) {
          throw const WebDavException('backupTooLarge');
        }
        if (total != null && total > 0) {
          onReadProgress?.call(body.length, total);
        }
      }
      return http.Response.bytes(
        body.takeBytes(),
        response.statusCode,
        headers: response.headers,
      );
    })().timeout(
      _timeout,
      onTimeout: () {
        if (!abort.isCompleted) abort.complete();
        throw TimeoutException('WebDAV request');
      },
    );
  }, finishOnCancel: finishOnCancel);

  void _check(http.BaseResponse response, Set<int> accepted) {
    if (accepted.contains(response.statusCode)) return;
    throw WebDavException(switch (response.statusCode) {
      401 => 'webdavAuthError',
      403 => 'webdavPermissionDenied',
      412 => 'webdavConflict',
      429 => 'webdavRateLimited',
      507 => 'webdavNoSpace',
      _ => 'webdavRequestFailed',
    }, response.statusCode);
  }

  Future<void> ensureDirectory({String resource = ''}) async {
    final response = await request('MKCOL', config.directory.resolve(resource));
    _check(response, {201, 405});
  }

  Future<WebDavFile?> read({
    String? resource,
    int maxBytes = PortableBackup.maxBytes,
    void Function(int received, int total)? onReadProgress,
  }) async {
    final uri = resource == null ? fileUri : config.directory.resolve(resource);
    final response = await request(
      'GET',
      uri,
      maxResponseBytes: maxBytes,
      onReadProgress: onReadProgress,
    );
    if (response.statusCode == 404) return null;
    _check(response, {200});
    return WebDavFile(response.bodyBytes, response.headers['etag']);
  }

  Future<void> write(
    List<int> bytes, {
    required String? etag,
    required bool create,
    String? resource,
  }) async {
    checkCancelled();
    final uri = resource == null ? fileUri : config.directory.resolve(resource);
    const contentType = 'application/json; charset=utf-8';
    if (create) {
      final temp = _temporaryUri(uri, 'json');
      try {
        _check(
          await request(
            'PUT',
            temp,
            bytes: bytes,
            headers: {'Content-Type': contentType, 'If-None-Match': '*'},
          ),
          {200, 201, 204},
        );
        // RFC 4918 MOVE with Overwrite:F publishes a new backup without
        // replacing one created concurrently. Nutstore ignores If-None-Match:*.
        await _publish(temp, uri);
      } finally {
        try {
          _check(await request('DELETE', temp, finishOnCancel: true), {
            200,
            204,
            404,
          });
        } on WebDavException {
          if (_cancellation?.cancelled != true) rethrow;
        }
      }
      return;
    }
    if (!create && (etag == null || etag.startsWith('W/'))) {
      throw const WebDavException('webdavNoEtag');
    }
    final response = await request(
      'PUT',
      uri,
      bytes: bytes,
      finishOnCancel: true,
      headers: {
        'Content-Type': contentType,
        if (create) 'If-None-Match': '*' else 'If-Match': etag!,
      },
    );
    _check(response, {200, 201, 204});
  }

  Uri _temporaryUri(Uri target, String extension) {
    final random = Random.secure();
    final nonce = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return target.resolve('upload-$nonce.$extension');
  }

  Future<void> _publish(Uri temp, Uri target) async {
    checkCancelled();
    final response = await request(
      'MOVE',
      temp,
      finishOnCancel: true,
      headers: {'Destination': target.toString(), 'Overwrite': 'F'},
    );
    if (response.statusCode == 409) {
      throw const WebDavException('webdavConflict', 409);
    }
    _check(response, {201, 204});
  }

  /// Objects are content-addressed and published only through the index, so
  /// writing the target directly is safe: an interrupted transfer is never
  /// referenced and the next sync replaces it. This saves a HEAD and a MOVE
  /// round trip per lyric, which dominates on NAS servers.
  Future<void> uploadObject(
    String resource,
    Stream<List<int>> source, {
    required String hash,
    required int size,
    void Function(int bytes)? onBytes,
  }) => _run((client, abort) async {
    final target = config.directory.resolve(resource);
    final request = http.AbortableStreamedRequest(
      'PUT',
      target,
      abortTrigger: abort.future,
    )..contentLength = size;
    _authorize(request, {'Content-Type': 'application/octet-stream'});
    final digest = _DigestSink();
    final hasher = sha256.startChunkedConversion(digest);
    var sent = 0;
    var lastActivity = DateTime.now();
    var stalled = false;
    // A server that stops reading must not leave the sync waiting for the
    // overall request limit.
    final watchdog = Timer.periodic(const Duration(seconds: 5), (_) {
      if (DateTime.now().difference(lastActivity) < _uploadIdleTimeout) return;
      stalled = true;
      if (!abort.isCompleted) abort.complete();
    });
    try {
      final send = client
          .send(request)
          .timeout(
            _uploadTimeout,
            onTimeout: () {
              if (!abort.isCompleted) abort.complete();
              throw TimeoutException('WebDAV upload');
            },
          );
      final pump = () async {
        try {
          await request.sink.addStream(
            source.map((chunk) {
              sent += chunk.length;
              if (sent > size) {
                throw const WebDavException('webdavConflict');
              }
              lastActivity = DateTime.now();
              hasher.add(chunk);
              onBytes?.call(chunk.length);
              return chunk;
            }),
          );
        } finally {
          unawaited(request.sink.close().catchError((_) {}));
        }
      }();
      try {
        await Future.wait<void>([
          pump,
          send.then((response) async {
            await response.stream.timeout(_timeout).drain<void>();
            _check(response, {200, 201, 204});
          }),
        ], eagerError: true);
      } on WebDavException {
        rethrow;
      } catch (_) {
        if (stalled) throw const WebDavException('webdavTimeout');
        rethrow;
      }
    } finally {
      watchdog.cancel();
      if (!abort.isCompleted) abort.complete();
    }
    hasher.close();
    if (sent != size || digest.value?.toString() != hash) {
      throw const WebDavException('webdavConflict');
    }
  });

  Future<void> downloadObject(
    String resource,
    File file, {
    required String hash,
    required int size,
    void Function(int bytes)? onBytes,
  }) => _readObject(
    config.directory.resolve(resource),
    file: file,
    hash: hash,
    size: size,
    onBytes: onBytes,
  );

  Future<void> _readObject(
    Uri uri, {
    File? file,
    required String hash,
    required int size,
    void Function(int bytes)? onBytes,
  }) => _run((client, abort) async {
    final request = http.AbortableRequest(
      'GET',
      uri,
      abortTrigger: abort.future,
    );
    _authorize(request, const {});
    final response = await client
        .send(request)
        .timeout(
          _timeout,
          onTimeout: () {
            if (!abort.isCompleted) abort.complete();
            throw TimeoutException('WebDAV download');
          },
        );
    if (response.statusCode != 200) {
      await response.stream.timeout(_timeout).drain<void>();
      _check(response, {200});
    }
    final digest = _DigestSink();
    final hasher = sha256.startChunkedConversion(digest);
    var received = 0;
    final output = await file?.open(mode: FileMode.write);
    try {
      await for (final chunk in response.stream.timeout(_timeout)) {
        received += chunk.length;
        if (received > size) throw const FormatException('backupInvalid');
        hasher.add(chunk);
        if (output != null) await output.writeFrom(chunk);
        onBytes?.call(chunk.length);
      }
      hasher.close();
      if (received != size || digest.value?.toString() != hash) {
        throw const FormatException('backupInvalid');
      }
      await output?.flush();
    } finally {
      await output?.close();
    }
  });

  /// Initializes the actual sync folder, then removes a unique synthetic file.
  /// Never creates temporary top-level collections (Nutstore cannot delete them).
  Future<void> testConnection() async {
    await ensureDirectory();
    final uri = config.directory.resolve(
      'connection-test-${DateTime.now().microsecondsSinceEpoch}.json',
    );
    final bytes = utf8.encode('{"kikoeta":"connection-test"}');
    var attempted = false;
    try {
      attempted = true;
      final put = await request(
        'PUT',
        uri,
        bytes: bytes,
        headers: {'If-None-Match': '*', 'Content-Type': 'application/json'},
      );
      if ({401, 403, 412}.contains(put.statusCode)) attempted = false;
      _check(put, {200, 201, 204});
      final get = await request('GET', uri);
      _check(get, {200});
      if (base64Encode(get.bodyBytes) != base64Encode(bytes)) {
        throw const WebDavException('webdavRequestFailed');
      }
    } finally {
      if (attempted) {
        final deleted = await request('DELETE', uri);
        if (deleted.statusCode == 403) {
          throw const WebDavException('webdavTestDeleteDenied', 403);
        }
        _check(deleted, {200, 204, 404});
        final verify = await request('GET', uri);
        if (verify.statusCode != 404) {
          throw const WebDavException('webdavCleanupFailed');
        }
      }
    }
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
