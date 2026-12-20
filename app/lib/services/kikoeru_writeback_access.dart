import 'dart:convert';

import 'package:http/http.dart' as http;

enum KikoeruWritebackStatus {
  unknown,
  allowed,
  unsupported,
  remoteReadonly,
  loginRequired,
  roleForbidden,
  invalidRequest,
  sourceUnavailable,
  localLyricsMissing,
  conflict,
  insufficientStorage,
  networkError,
  failed,
}

enum KikoeruWritebackConflictStrategy {
  rename('rename'),
  overwrite('overwrite'),
  error('error');

  final String apiValue;
  const KikoeruWritebackConflictStrategy(this.apiValue);

  static KikoeruWritebackConflictStrategy fromStorage(String? value) =>
      KikoeruWritebackConflictStrategy.values
          .where((e) => e.apiValue == value)
          .firstOrNull ??
      KikoeruWritebackConflictStrategy.rename;
}

enum WritebackLocationMode {
  kikoetaLrc('kikoeta_lrc'),
  mediaDir('media_dir'),
  custom('custom');

  final String storageValue;
  const WritebackLocationMode(this.storageValue);

  static WritebackLocationMode fromStorage(String? value) =>
      WritebackLocationMode.values
          .where((e) => e.storageValue == value)
          .firstOrNull ??
      WritebackLocationMode.mediaDir;
}

enum WritebackCustomPathBase {
  workRoot('work_root'),
  mediaDir('media_dir');

  final String storageValue;
  const WritebackCustomPathBase(this.storageValue);

  static WritebackCustomPathBase fromStorage(String? value) =>
      WritebackCustomPathBase.values
          .where((e) => e.storageValue == value)
          .firstOrNull ??
      WritebackCustomPathBase.workRoot;
}

class WritebackDefaultLocation {
  final WritebackLocationMode mode;
  final WritebackCustomPathBase customBase;
  final String customFolder;

  const WritebackDefaultLocation({
    this.mode = WritebackLocationMode.mediaDir,
    this.customBase = WritebackCustomPathBase.workRoot,
    this.customFolder = '',
  });

  /// Resolves the default POSIX relative target directory for [trackPath].
  String resolveDirForTrack(String trackPath) => switch (mode) {
    WritebackLocationMode.kikoetaLrc => 'kikoeta.lrc',
    WritebackLocationMode.mediaDir => suggestedTrackDir(trackPath),
    WritebackLocationMode.custom => () {
      final sub = normalizeRelativeDir(customFolder) ?? '';
      if (customBase == WritebackCustomPathBase.workRoot) {
        return sub;
      }
      final trackDir = suggestedTrackDir(trackPath);
      if (sub.isEmpty) return trackDir;
      return trackDir.isEmpty ? sub : '$trackDir/$sub';
    }(),
  };
}

class KikoeruWritebackCredentials {
  final String? authorization;
  const KikoeruWritebackCredentials({this.authorization});

  Map<String, String> get headers => {
    if (authorization?.isNotEmpty == true) 'Authorization': authorization!,
  };
}

class KikoeruWorkTreeNode {
  final String name;
  final String relPath;
  final bool isDir;
  final List<KikoeruWorkTreeNode> children;

  const KikoeruWorkTreeNode({
    required this.name,
    required this.relPath,
    required this.isDir,
    this.children = const [],
  });
}

class KikoeruWorkFilesTree {
  final int workId;
  final String title;
  final String rootFolder;
  final String dir;
  final bool writable;
  final List<KikoeruWorkTreeNode> tree;

  const KikoeruWorkFilesTree({
    required this.workId,
    required this.title,
    required this.rootFolder,
    required this.dir,
    required this.writable,
    required this.tree,
  });

  /// All existing POSIX relative directory paths, starting with `""` (work root).
  List<String> get directoryPaths {
    final result = <String>[''];
    final seen = <String>{''};
    void visit(List<KikoeruWorkTreeNode> nodes) {
      for (final node in nodes) {
        if (!node.isDir) continue;
        final path = normalizeRelativeDir(node.relPath);
        if (path != null && seen.add(path)) {
          result.add(path);
        }
        visit(node.children);
      }
    }

    visit(tree);
    return result;
  }

  Set<String> get existingDirectories => directoryPaths.toSet();
}

final _controlCharPattern = RegExp(r'[\x00-\x1f\x7f]');
final _windowsDrivePattern = RegExp(r'^[A-Za-z]:');
final _invalidFileNameChars = RegExp(r'[<>:"/\\|?*]');
final _windowsReservedName = RegExp(
  r'^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?$',
  caseSensitive: false,
);

bool _isValidPathSegment(String segment) {
  if (segment.isEmpty || segment == '.' || segment == '..') return false;
  if (_controlCharPattern.hasMatch(segment)) return false;
  if (_invalidFileNameChars.hasMatch(segment)) return false;
  if (segment.endsWith(' ') || segment.endsWith('.')) return false;
  if (_windowsReservedName.hasMatch(segment)) return false;
  if (utf8.encode(segment).length > 255) return false;
  return true;
}

/// Normalizes a POSIX relative directory path inside a work directory.
///
/// Work root is represented as `""`. Rejects leading slashes, Windows drive
/// prefixes, control characters, empty segments (`//`), `.`, `..`, invalid
/// Windows characters, reserved names, trailing dots/spaces, and segments over
/// 255 UTF-8 bytes.
String? normalizeRelativeDir(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  if (_controlCharPattern.hasMatch(trimmed)) return null;
  final slashNormalized = trimmed.replaceAll('\\', '/');
  if (slashNormalized.startsWith('/') ||
      _windowsDrivePattern.hasMatch(slashNormalized)) {
    return null;
  }
  final withoutTrailing = slashNormalized.replaceFirst(RegExp(r'/+$'), '');
  if (withoutTrailing.isEmpty) return null;
  final segments = withoutTrailing.split('/');
  for (final segment in segments) {
    if (!_isValidPathSegment(segment)) {
      return null;
    }
  }
  return segments.join('/');
}

/// Validates a single file name (no directory separators, control chars,
/// reserved path characters, Windows reserved names, trailing dots/spaces, or
/// names over 255 UTF-8 bytes).
String? validateFileName(String raw) {
  final trimmed = raw.trim();
  if (!_isValidPathSegment(trimmed)) return null;
  return trimmed;
}

/// Joins a validated relative directory and file name into a POSIX path.
String joinWorkRelativePath(String relativeDir, String fileName) =>
    relativeDir.isEmpty ? fileName : '$relativeDir/$fileName';

/// Suggests the track's parent directory as a POSIX relative path (`""` for root).
String suggestedTrackDir(String trackPath) {
  final normalized = trackPath.trim().replaceAll('\\', '/');
  if (normalized.isEmpty) return '';
  final trimmed = normalized.replaceFirst(RegExp(r'^/+'), '');
  final slash = trimmed.lastIndexOf('/');
  if (slash <= 0) return '';
  final dir = trimmed.substring(0, slash);
  return normalizeRelativeDir(dir) ?? '';
}

/// Suggests a standard `<track_stem>.lrc` file name (no special suffix).
String suggestedLrcFileName(String trackPath) {
  final normalized = trackPath.trim().replaceAll('\\', '/');
  final leaf = normalized.split('/').last.trim();
  final dot = leaf.lastIndexOf('.');
  final stem = (dot > 0 ? leaf.substring(0, dot) : leaf).trim();
  final safeStem = stem
      .replaceAll(_invalidFileNameChars, '_')
      .replaceAll(_controlCharPattern, '_')
      .trim();
  final base = safeStem.isEmpty || safeStem == '.' || safeStem == '..'
      ? 'track'
      : safeStem;
  return '$base.lrc';
}

/// Kikoeru 作品文件管理接口（`/api/caniuse?apiName=work_files` 与 `/api/files/:id/*`）
/// 的能力探测、目录树读取、逐级创建目录与错误映射。
class KikoeruWritebackAccess {
  final Uri base;
  final KikoeruWritebackCredentials Function() credentials;
  final http.Client _client;
  final bool _ownsClient;
  KikoeruWritebackStatus status = KikoeruWritebackStatus.unknown;
  String? lastErrorMessage;

  KikoeruWritebackAccess._(this.base, this.credentials, http.Client? client)
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  /// 站点根地址（不含 `/api`），写回相关请求都挂在它下面。
  Uri get endpoint => base;

  static String? normalizeBase(String? sourceBase) {
    final base = sourceBase == null ? null : Uri.tryParse(sourceBase.trim());
    if (base == null ||
        !const {'http', 'https'}.contains(base.scheme) ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      return null;
    }
    final path = base.path.replaceFirst(RegExp(r'/+$'), '');
    return base.replace(path: path).toString();
  }

  static KikoeruWritebackAccess? connect(
    String? sourceBase,
    KikoeruWritebackCredentials Function() credentials, {
    http.Client? client,
  }) {
    final normalized = normalizeBase(sourceBase);
    if (normalized == null) return null;
    return KikoeruWritebackAccess._(
      Uri.parse(normalized),
      credentials,
      client,
    );
  }

  Uri uri(String path, {Map<String, String>? queryParameters}) => base.replace(
    path: '${base.path}$path',
    queryParameters: queryParameters,
  );

  /// Probes `GET /api/caniuse?apiName=work_files`.
  Future<KikoeruWritebackStatus> checkCapability() async {
    status = KikoeruWritebackStatus.unknown;
    lastErrorMessage = null;
    try {
      final response = await send(
        http.Request(
          'GET',
          uri('/api/caniuse', queryParameters: const {'apiName': 'work_files'}),
        ),
        timeout: const Duration(seconds: 6),
      );
      if (response.statusCode == 404) {
        return status = KikoeruWritebackStatus.unsupported;
      }
      if (response.statusCode == 401) {
        return status = KikoeruWritebackStatus.loginRequired;
      }
      if (response.statusCode != 200) {
        return status = failure(response);
      }
      final supported = _parseWorkFilesSupported(response.body);
      return status = supported
          ? KikoeruWritebackStatus.allowed
          : KikoeruWritebackStatus.unsupported;
    } on Exception {
      return status = KikoeruWritebackStatus.networkError;
    }
  }

  bool _parseWorkFilesSupported(String body) {
    try {
      final decoded = jsonDecode(body);
      final results = decoded is Map ? decoded['results'] : decoded;
      if (results is List) {
        for (final row in results) {
          if (row is Map) {
            final name = row['apiName']?.toString().toLowerCase() ?? '';
            if (name == 'work_files' && row['supported'] == true) {
              return true;
            }
          }
        }
      }
    } on FormatException {
      /* 非 JSON 响应按不支持处理 */
    }
    return false;
  }

  /// Fetches `GET /api/files/:id/tree`.
  ///
  /// When the server returns `writable: false`, [status] is set to
  /// [KikoeruWritebackStatus.remoteReadonly] and the tree is still returned so
  /// callers can show the read-only explanation.
  Future<KikoeruWorkFilesTree?> fetchTree(int workId) async {
    lastErrorMessage = null;
    try {
      final response = await send(
        http.Request('GET', uri('/api/files/$workId/tree')),
        timeout: const Duration(seconds: 15),
      );
      if (response.statusCode != 200) {
        status = failure(response);
        return null;
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        status = KikoeruWritebackStatus.failed;
        return null;
      }
      final tree = _parseTree(workId, decoded);
      status = tree.writable
          ? KikoeruWritebackStatus.allowed
          : KikoeruWritebackStatus.remoteReadonly;
      return tree;
    } on FormatException {
      status = KikoeruWritebackStatus.failed;
      return null;
    } on Exception {
      status = KikoeruWritebackStatus.networkError;
      return null;
    }
  }

  KikoeruWorkFilesTree _parseTree(int fallbackWorkId, Map raw) {
    final workId = (raw['workId'] as num?)?.toInt() ?? fallbackWorkId;
    final title = raw['title']?.toString() ?? '';
    final rootFolder = raw['rootFolder']?.toString() ?? '';
    final dir = raw['dir']?.toString() ?? '';
    final writable = raw['writable'] != false;
    final rawNodes = raw['tree'];
    final nodes = rawNodes is List
        ? rawNodes
              .whereType<Map>()
              .map((node) => _parseNode(node, ''))
              .toList()
        : const <KikoeruWorkTreeNode>[];
    return KikoeruWorkFilesTree(
      workId: workId,
      title: title,
      rootFolder: rootFolder,
      dir: dir,
      writable: writable,
      tree: nodes,
    );
  }

  KikoeruWorkTreeNode _parseNode(Map raw, String parentRelPath) {
    final name =
        raw['name']?.toString() ?? raw['title']?.toString() ?? '';
    final rawType = raw['type']?.toString().toLowerCase() ?? '';
    final rawChildren = raw['children'];
    final isDir =
        rawType == 'folder' ||
        rawType == 'dir' ||
        rawType == 'directory' ||
        rawChildren is List;
    final rawRelPath = raw['relPath']?.toString();
    final candidatePath = rawRelPath != null
        ? rawRelPath.trim().replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '').replaceFirst(RegExp(r'/+$'), '')
        : (parentRelPath.isEmpty ? name : '$parentRelPath/$name');
    final children = rawChildren is List
        ? rawChildren
              .whereType<Map>()
              .map((child) => _parseNode(child, candidatePath))
              .toList()
        : const <KikoeruWorkTreeNode>[];
    return KikoeruWorkTreeNode(
      name: name,
      relPath: candidatePath,
      isDir: isDir,
      children: children,
    );
  }

  /// Ensures a single or multi-level relative directory exists by calling
  /// `POST /api/files/:id/mkdir` segment by segment.
  ///
  /// HTTP `409` (already exists) is treated as ready and creation continues.
  Future<bool> ensureDirectory(
    int workId,
    String relativeDir, {
    Set<String>? knownExisting,
  }) async {
    lastErrorMessage = null;
    final normalized = normalizeRelativeDir(relativeDir);
    if (normalized == null) {
      status = KikoeruWritebackStatus.invalidRequest;
      return false;
    }
    if (normalized.isEmpty) {
      knownExisting?.add('');
      return true;
    }
    final segments = normalized.split('/');
    var currentParent = '';
    for (final segment in segments) {
      final currentPath = currentParent.isEmpty
          ? segment
          : '$currentParent/$segment';
      if (knownExisting != null && knownExisting.contains(currentPath)) {
        currentParent = currentPath;
        continue;
      }
      final request = http.Request('POST', uri('/api/files/$workId/mkdir'))
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode({'path': currentParent, 'name': segment});
      try {
        final response = await send(
          request,
          timeout: const Duration(seconds: 15),
        );
        if (response.statusCode == 200 ||
            response.statusCode == 201 ||
            response.statusCode == 409) {
          knownExisting?.add(currentPath);
          currentParent = currentPath;
          continue;
        }
        status = failure(response);
        return false;
      } on Exception {
        status = KikoeruWritebackStatus.networkError;
        return false;
      }
    }
    status = KikoeruWritebackStatus.allowed;
    return true;
  }

  KikoeruWritebackStatus failure(http.Response response) {
    final details = _parseErrorBody(response.body);
    lastErrorMessage = details.message;
    if (details.remoteReadonly || response.statusCode == 501) {
      return KikoeruWritebackStatus.remoteReadonly;
    }
    return switch (response.statusCode) {
      401 => KikoeruWritebackStatus.loginRequired,
      403 => KikoeruWritebackStatus.roleForbidden,
      400 => KikoeruWritebackStatus.invalidRequest,
      404 => KikoeruWritebackStatus.sourceUnavailable,
      409 => KikoeruWritebackStatus.conflict,
      507 => KikoeruWritebackStatus.insufficientStorage,
      _ => KikoeruWritebackStatus.failed,
    };
  }

  ({bool remoteReadonly, String? message}) _parseErrorBody(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final remoteReadonly = decoded['remoteReadonly'] == true;
        final msg =
            decoded['error']?.toString().trim() ??
            decoded['message']?.toString().trim();
        return (
          remoteReadonly: remoteReadonly,
          message: msg != null && msg.isNotEmpty ? msg : null,
        );
      }
    } on FormatException {
      /* 非 JSON 错误响应 */
    }
    return (remoteReadonly: false, message: null);
  }

  Future<http.Response> send(
    http.BaseRequest request, {
    bool authenticated = true,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    request.followRedirects = false;
    if (authenticated) request.headers.addAll(credentials().headers);
    final streamed = await _client.send(request).timeout(timeout);
    return http.Response.fromStream(streamed).timeout(timeout);
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}
