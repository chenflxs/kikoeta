import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'lyrics_library_service.dart';
import 'webdav_client.dart';

typedef _Lyric = ({String hash, int size});
typedef _Snapshot = Map<String, _Lyric>;
typedef _LocalLyric = ({_Lyric lyric, int modified});

class WebDavLyricsSync {
  static const _directory = 'lyrics-v2/';
  static const resource = '${_directory}index.json';
  static const _legacyResource = 'lyrics-v1.json.gz';
  static const _baseVersion = 'v2:';
  final LyricsLibraryService _library;

  WebDavLyricsSync({LyricsLibraryService? library})
    : _library = library ?? LyricsLibraryService.instance;

  Future<String> sync(
    WebDavClient client,
    String base,
    SyncResolution? resolution, {
    String scanCache = '',
    void Function(String)? saveScanCache,
    void Function(double)? onProgress,
  }) => client.withSession(
    (session) =>
        _sync(session, base, resolution, scanCache, saveScanCache, onProgress),
  );

  Future<String> _sync(
    WebDavClient client,
    String base,
    SyncResolution? resolution,
    String scanCache,
    void Function(String)? saveScanCache,
    void Function(double)? onProgress,
  ) async {
    final WebDavFile? remoteFile;
    try {
      remoteFile = await client.read(
        resource: resource,
        maxBytes: _maxIndexBytes,
      );
    } on WebDavException catch (e) {
      if (e.code != 'backupTooLarge') rethrow;
      throw const WebDavException('webdavLyricsTooLarge');
    }
    final hasV2Base = base.startsWith(_baseVersion);
    // A missing v2 index can mean cloud deletion. An older archive must
    // never become authoritative again after this device has synced v2.
    final legacyFile =
        remoteFile == null && !hasV2Base && resolution != SyncResolution.local
        ? await client.read(resource: _legacyResource)
        : null;
    final hasRemote = remoteFile != null || legacyFile != null;
    if (!hasRemote && resolution == SyncResolution.cloud) return base;
    if (!hasRemote && base.isNotEmpty && resolution == null) {
      throw const WebDavException('webdavConflict');
    }
    final legacy = legacyFile == null
        ? null
        : await _readLegacy(legacyFile.bytes);
    var remote = legacy?.index ?? <String, _Lyric>{};
    var replaceUnreadableIndex = false;
    if (remoteFile != null) {
      try {
        remote = await _readIndex(remoteFile.bytes);
      } on FormatException {
        if (resolution != SyncResolution.local) rethrow;
        replaceUnreadableIndex = true;
      } on WebDavException {
        if (resolution != SyncResolution.local) rethrow;
        replaceUnreadableIndex = true;
      }
    }
    onProgress?.call(.04);
    final root = await _library.root;
    client.checkCancelled();
    final revision = _library.revision.value;
    final scanned = await _captureInBackground(
      root,
      scanCache,
      onProgress: (value) => onProgress?.call(.04 + .04 * value),
      cancelled: () => client.cancelled,
    );
    client.checkCancelled();
    onProgress?.call(.08);
    final local = scanned.entries.map(
      (path, item) => MapEntry(path, item.lyric),
    );
    if (scanned.cache != scanCache) saveScanCache?.call(scanned.cache);
    final plan = await _makePlan(
      local,
      remote,
      hasV2Base ? base.substring(_baseVersion.length) : base,
      resolution,
      hasRemote: hasRemote,
      publish:
          replaceUnreadableIndex ||
          (remoteFile == null &&
              (hasRemote ||
                  base.isNotEmpty ||
                  resolution == SyncResolution.local)),
    );
    client.checkCancelled();
    final published = {
      if (plan.index != null && remoteFile != null)
        for (final lyric in remote.values) lyric.hash,
    };
    final uploads = <String, _Lyric>{
      if (plan.index != null)
        for (final lyric in plan.agreed.values)
          if (!published.contains(lyric.hash)) lyric.hash: lyric,
    };
    final downloads = {
      for (final entry in plan.agreed.entries)
        if (local[entry.key] != entry.value) entry.key: entry.value,
    };
    final removed = local.keys.where((path) => !plan.agreed.containsKey(path));
    final transferBytes =
        uploads.values.fold(0, (total, lyric) => total + lyric.size) +
        downloads.values.fold(0, (total, lyric) => total + lyric.size);
    // The transfer denominator is fixed once both sides have been compared.
    // Keep space for the index and local bookkeeping after payload transfer.
    onProgress?.call(transferBytes == 0 ? .95 : .12);
    var transferred = 0;
    void onBytes(int bytes) {
      transferred += bytes;
      if (transferBytes > 0) {
        onProgress?.call(.12 + .83 * transferred / transferBytes);
      }
    }

    if (plan.index != null) {
      if (remoteFile != null) {
        final etag = remoteFile.etag;
        if (etag == null || etag.startsWith('W/')) {
          throw const WebDavException('webdavNoEtag');
        }
      } else {
        await client.ensureDirectory();
        await client.ensureDirectory(resource: _directory);
      }
      // An explicitly replaced, readable remote index can still supply the
      // hashes already published by another device.
      await _upload(
        client,
        root,
        uploads.values,
        local,
        legacy?.objects ?? const {},
        onBytes,
      );
      if (_library.revision.value != revision) {
        throw const WebDavException('webdavConflict');
      }
      await client.write(
        plan.index!,
        etag: remoteFile?.etag,
        create: remoteFile == null,
        resource: resource,
      );
    }
    if (downloads.isNotEmpty || local.length != plan.agreed.length) {
      if (_library.revision.value != revision) {
        throw const WebDavException('webdavConflict');
      }
      try {
        await _apply(
          client,
          root,
          scanned.entries,
          downloads,
          removed,
          onBytes,
        );
      } finally {
        final nextCache = await _encodeCacheInBackground(scanned.entries);
        if (nextCache != scanned.cache) saveScanCache?.call(nextCache);
      }
    }
    return remoteFile == null && plan.index == null
        ? ''
        : '$_baseVersion${plan.base}';
  }

  Future<void> _upload(
    WebDavClient client,
    String root,
    Iterable<_Lyric> pending,
    _Snapshot local,
    Map<String, Uint8List> legacy,
    void Function(int) onBytes,
  ) async {
    final sources = <String, String>{
      for (final entry in local.entries) entry.value.hash: entry.key,
    };
    final folders = <String, Future<void>>{};
    await _transfer(pending, (lyric) async {
      final folder = _objectFolder(lyric.hash);
      await folders.putIfAbsent(
        folder,
        () => client.ensureDirectory(resource: folder),
      );
      final path = sources[lyric.hash];
      final source = path == null
          ? Stream<List<int>>.value(legacy[lyric.hash]!)
          : _fileAt(root, path).openRead();
      await client.uploadObject(
        '$folder${lyric.hash}',
        source,
        hash: lyric.hash,
        size: lyric.size,
        onBytes: onBytes,
      );
    });
  }

  Future<void> _apply(
    WebDavClient client,
    String root,
    Map<String, _LocalLyric> local,
    _Snapshot downloads,
    Iterable<String> removed,
    void Function(int) onBytes,
  ) async {
    final applied = <String>[];
    Future<void> apply(String path) async {
      final contents = downloads[path];
      final modified = await _applyFile(
        client,
        root,
        path,
        local[path]?.lyric,
        contents,
        onBytes,
      );
      if (contents == null) {
        local.remove(path);
      } else {
        local[path] = (lyric: contents, modified: modified!);
      }
      applied.add(path);
    }

    try {
      await _transfer(removed, apply);
      await _transfer(downloads.keys, apply);
    } finally {
      // Refresh file caches even when a later file could not be applied.
      await _library.refreshSyncedFiles(applied);
    }
  }

  Future<int?> _applyFile(
    WebDavClient client,
    String root,
    String path,
    _Lyric? previous,
    _Lyric? contents,
    void Function(int) onBytes,
  ) async {
    client.checkCancelled();
    final parts = path.split('/');
    var dir = Directory(root);
    for (final part in parts.take(parts.length - 1)) {
      await _requireDirectory(dir, create: contents != null);
      dir = Directory('${dir.path}${Platform.pathSeparator}$part');
    }
    await _requireDirectory(dir, create: contents != null);
    final file = File('${dir.path}${Platform.pathSeparator}${parts.last}');
    if (contents == null) {
      await _verifyCurrent(file, previous);
      client.checkCancelled();
      await file.delete();
      return null;
    }
    final staging = await dir.createTemp('.webdav-');
    final temp = File('${staging.path}${Platform.pathSeparator}lyric');
    try {
      await client.downloadObject(
        '${_objectFolder(contents.hash)}${contents.hash}',
        temp,
        hash: contents.hash,
        size: contents.size,
        onBytes: onBytes,
      );
      await _verifyCurrent(file, previous);
      final modified = (await temp.lastModified()).microsecondsSinceEpoch;
      client.checkCancelled();
      await temp.rename(file.path);
      return modified;
    } finally {
      if (await temp.exists()) await temp.delete();
      await staging.delete();
    }
  }

  Future<void> _verifyCurrent(File file, _Lyric? previous) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound && previous == null) return;
    if (type == FileSystemEntityType.file &&
        previous != null &&
        (await sha256.bind(file.openRead()).first).toString() ==
            previous.hash) {
      return;
    }
    throw const WebDavException('webdavConflict');
  }

  Future<void> _requireDirectory(Directory dir, {required bool create}) async {
    final type = await FileSystemEntity.type(dir.path, followLinks: false);
    if (type == FileSystemEntityType.notFound && create) {
      await dir.create();
    } else if (type != FileSystemEntityType.directory) {
      throw const WebDavException('webdavConflict');
    }
  }
}

// Only index metadata is buffered. Lyric data goes through streamed requests.
const _maxIndexBytes = 64 * 1024 * 1024;
final _hashPattern = RegExp(r'^[0-9a-f]{64}$');

String _objectFolder(String hash) =>
    '${WebDavLyricsSync._directory}${hash[0]}/';

File _fileAt(String root, String path) => File(
  '$root${Platform.pathSeparator}${path.replaceAll('/', Platform.pathSeparator)}',
);

Future<void> _transfer<T>(
  Iterable<T> entries,
  Future<void> Function(T) transfer,
) async {
  final pending = entries.iterator;
  var failed = false;
  Future<void> worker() async {
    try {
      while (!failed && pending.moveNext()) {
        await transfer(pending.current);
      }
    } catch (_) {
      failed = true;
      rethrow;
    }
  }

  await Future.wait(List.generate(4, (_) => worker()));
}

final _unsafePart = RegExp(
  r'[\x00-\x1f<>:"\\|?*]|[. ]$|^(?:con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³]|conin\$|conout\$) *(?:\.|$)',
  caseSensitive: false,
);

bool _supported(String path) {
  final filename = path.split('/').last;
  final dot = filename.lastIndexOf('.');
  return dot >= 0 &&
      LyricsLibraryService.supportedExtensions.contains(
        filename.substring(dot).toLowerCase(),
      );
}

bool _inWorkDirectory(List<String> parts) =>
    parts.length > 1 &&
    !parts.first.startsWith('.') &&
    parts.take(parts.length - 1).any(LyricsLibraryService.isWorkDirectoryName);

void _validatePaths(Iterable<String> paths) {
  // Android can distinguish case on disk, but Windows cannot. Validate the
  // whole tree, including directories, before restoring even one file.
  final seen = <String, ({String path, bool directory})>{};
  for (final path in paths) {
    final parts = path.split('/');
    if (path.length > 4096 ||
        !_inWorkDirectory(parts) ||
        !_supported(path) ||
        parts.any(
          (part) =>
              part.isEmpty || part.length > 255 || _unsafePart.hasMatch(part),
        )) {
      throw const FormatException('backupInvalid');
    }
    var prefix = '';
    for (var i = 0; i < parts.length; i++) {
      prefix = i == 0 ? parts[i] : '$prefix/${parts[i]}';
      final node = (path: prefix, directory: i < parts.length - 1);
      if (seen.putIfAbsent(prefix.toLowerCase(), () => node) != node) {
        throw const WebDavException('webdavConflict');
      }
    }
  }
}

bool _sameContents(_Snapshot a, _Snapshot b) =>
    a.length == b.length &&
    a.entries.every((entry) => b[entry.key] == entry.value);

typedef _Scan = ({Map<String, _LocalLyric> entries, String cache});
typedef _ScanError = ({String code, bool invalid});
typedef _ScanEntry = ({
  String path,
  File file,
  int size,
  int modified,
  _LocalLyric? cached,
});

/// Walks and hashes the library in a worker isolate. Progress is streamed back
/// so the settings row can show movement, and the worker is killed when the
/// user cancels instead of finishing an unresponsive scan.
Future<_Scan> _captureInBackground(
  String root,
  String cache, {
  void Function(double)? onProgress,
  bool Function()? cancelled,
}) async {
  final port = ReceivePort();
  final done = Completer<_Scan>();
  Isolate? worker;
  Timer? poll;
  late final StreamSubscription<Object?> subscription;

  void finish() {
    poll?.cancel();
    unawaited(subscription.cancel());
    port.close();
  }

  subscription = port.listen((message) {
    if (done.isCompleted) return;
    if (message is double) {
      onProgress?.call(message.clamp(0.0, 1.0));
    } else if (message is _Scan) {
      done.complete(message);
      finish();
    } else if (message is _ScanError) {
      done.completeError(
        message.invalid
            ? FormatException(message.code)
            : WebDavException(message.code),
      );
      finish();
    } else {
      // The worker exited or failed before reporting a result.
      done.completeError(const WebDavException('webdavRequestFailed'));
      finish();
    }
  });
  try {
    worker = await Isolate.spawn(
      _scanEntry,
      (port.sendPort, root, cache),
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    poll = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (done.isCompleted || cancelled?.call() != true) return;
      worker?.kill(priority: Isolate.immediate);
      done.completeError(const WebDavException('webdavSyncCancelled'));
      finish();
    });
    return await done.future;
  } finally {
    finish();
    worker?.kill(priority: Isolate.immediate);
  }
}

double _walkProgress(int visited, int known) => known > 0
    ? .2 * (visited / known).clamp(0.0, 1.0)
    : .2 * visited / (visited + 512);

Future<void> _scanEntry((SendPort, String, String) request) async {
  final (port, root, cache) = request;
  try {
    if (FileSystemEntity.typeSync(root, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const WebDavException('webdavConflict');
    }
    final previous = _readCache(cache);
    final files = <_ScanEntry>[];
    final pending = [Directory(root)];
    while (pending.isNotEmpty) {
      for (final entity in pending.removeLast().listSync(followLinks: false)) {
        final path = entity.path
            .substring(root.length + 1)
            .replaceAll(Platform.pathSeparator, '/');
        if (path.startsWith('.')) continue;
        if (entity is Directory) {
          pending.add(entity);
        } else if (entity is File &&
            _supported(path) &&
            _inWorkDirectory(path.split('/'))) {
          final stat = entity.statSync();
          files.add((
            path: path,
            file: entity,
            size: stat.size,
            modified: stat.modified.microsecondsSinceEpoch,
            cached: previous[path],
          ));
          if (files.length % 64 == 0) {
            port.send(_walkProgress(files.length, previous.length));
          }
        }
      }
    }
    final result = SplayTreeMap<String, _LocalLyric>();
    final total = files.length;
    for (var index = 0; index < total; index++) {
      final item = files[index];
      final cached = item.cached;
      if (cached != null &&
          cached.modified == item.modified &&
          cached.lyric.size == item.size) {
        result[item.path] = cached;
      } else {
        final hash = (await sha256.bind(
          item.file.openRead(),
        ).first).toString();
        final latest = item.file.statSync();
        if (latest.type != FileSystemEntityType.file ||
            latest.modified.microsecondsSinceEpoch != item.modified ||
            latest.size != item.size) {
          throw const WebDavException('webdavConflict');
        }
        result[item.path] = (
          lyric: (hash: hash, size: item.size),
          modified: item.modified,
        );
      }
      if (index % 16 == 15 && total > 0) {
        port.send(.2 + .8 * (index + 1) / total);
      }
    }
    _validatePaths(result.keys);
    port.send((entries: result, cache: _encodeCache(result)));
  } on WebDavException catch (error) {
    port.send((code: error.code, invalid: false));
  } on FormatException catch (error) {
    port.send((code: error.message, invalid: true));
  } catch (_) {
    port.send((code: 'webdavRequestFailed', invalid: false));
  }
}

Map<String, _LocalLyric> _readCache(String cache) {
  if (cache.isEmpty) return {};
  try {
    final data = jsonDecode(cache);
    if (data is Map<String, dynamic>) {
      return {
        for (final entry in data.entries)
          if (entry.value case [
            String hash,
            int size,
            int modified,
          ] when hash.length == 64 && _hashPattern.hasMatch(hash) && size >= 0)
            entry.key: (lyric: (hash: hash, size: size), modified: modified),
      };
    }
  } on FormatException {
    // This cache can always be rebuilt from local files.
  }
  return {};
}

String _encodeCache(Map<String, _LocalLyric> entries) => entries.isEmpty
    ? ''
    : jsonEncode(
        entries.map(
          (path, item) =>
              MapEntry(path, [item.lyric.hash, item.lyric.size, item.modified]),
        ),
      );

Future<String> _encodeCacheInBackground(Map<String, _LocalLyric> entries) =>
    Isolate.run(() => _encodeCache(entries));

Future<_Snapshot> _readIndex(Uint8List bytes) => Isolate.run(() {
  final contents = jsonDecode(utf8.decode(bytes));
  if (contents is! Map<String, dynamic>) {
    throw const FormatException('backupInvalid');
  }
  _validatePaths(contents.keys);
  final sizes = <String, int>{};
  return contents.map((path, value) {
    if (value case [
      String hash,
      int size,
    ] when hash.length == 64 && _hashPattern.hasMatch(hash) && size >= 0) {
      if (sizes.putIfAbsent(hash, () => size) == size) {
        return MapEntry(path, (hash: hash, size: size));
      }
    }
    throw const FormatException('backupInvalid');
  });
});

typedef _Plan = ({_Snapshot agreed, Uint8List? index, String base});

Future<_Plan> _makePlan(
  _Snapshot local,
  _Snapshot remote,
  String base,
  SyncResolution? resolution, {
  required bool hasRemote,
  required bool publish,
}) => Isolate.run(() {
  final previous = base.isEmpty
      ? const <String, String>{}
      : (jsonDecode(base) as Map).cast<String, String>();
  final agreed = !hasRemote
      ? local
      : switch (resolution) {
          SyncResolution.local => local,
          SyncResolution.cloud => remote,
          _ => _merge(local, remote, previous, resolution),
        };
  _validatePaths(agreed.keys);
  final sorted = SplayTreeMap.of(agreed);
  final Uint8List? index;
  if (publish || !_sameContents(agreed, remote)) {
    index = utf8.encode(
      jsonEncode(
        sorted.map((path, lyric) => MapEntry(path, [lyric.hash, lyric.size])),
      ),
    );
    if (index.length > _maxIndexBytes) {
      throw const WebDavException('webdavLyricsTooLarge');
    }
  } else {
    index = null;
  }
  return (
    agreed: agreed,
    index: index,
    base: jsonEncode(sorted.map((path, lyric) => MapEntry(path, lyric.hash))),
  );
});

_Snapshot _merge(
  _Snapshot local,
  _Snapshot remote,
  Map<String, String> base,
  SyncResolution? resolution,
) {
  final merged = <String, _Lyric>{};
  for (final path in {...local.keys, ...remote.keys}) {
    final mine = local[path];
    final theirs = remote[path];
    final previous = base[path];
    final _Lyric? result;
    if (mine == theirs || theirs?.hash == previous) {
      result = mine;
    } else if (mine?.hash == previous) {
      result = theirs;
    } else if (resolution == SyncResolution.merge) {
      result = mine ?? theirs;
    } else {
      throw const WebDavException('webdavConflict');
    }
    if (result != null) merged[path] = result;
  }
  return merged;
}

// Only used to migrate an already-published v1 archive.
Future<({_Snapshot index, Map<String, Uint8List> objects})> _readLegacy(
  Uint8List bytes,
) => Isolate.run(() async {
  const maxExpandedBytes = 64 * 1024 * 1024;
  const chunkSize = 16 * 1024;
  final expanded = BytesBuilder(copy: false);
  await for (final chunk in Stream<List<int>>.fromIterable([
    for (var start = 0; start < bytes.length; start += chunkSize)
      Uint8List.sublistView(
        bytes,
        start,
        start + chunkSize < bytes.length ? start + chunkSize : bytes.length,
      ),
  ]).transform(gzip.decoder)) {
    if (expanded.length + chunk.length > maxExpandedBytes) {
      throw const FormatException('backupTooLarge');
    }
    expanded.add(chunk);
  }
  final contents = jsonDecode(utf8.decode(expanded.takeBytes()));
  if (contents is! Map<String, dynamic> ||
      contents.values.any((value) => value is! String)) {
    throw const FormatException('backupInvalid');
  }
  _validatePaths(contents.keys);
  final objects = <String, Uint8List>{};
  final index = contents.map((path, content) {
    final data = base64Decode(content as String);
    final hash = sha256.convert(data).toString();
    objects.putIfAbsent(hash, () => data);
    return MapEntry(path, (hash: hash, size: data.length));
  });
  return (index: index, objects: objects);
});
