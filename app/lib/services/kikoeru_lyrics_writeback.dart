import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'kikoeru_writeback_access.dart';

class KikoeruWritebackUploadResult {
  final bool success;
  final KikoeruWritebackStatus status;
  final String? savedPath;
  final String? savedName;
  final String? errorMessage;
  final bool? isContainLyric;
  final bool? workScanQueued;

  const KikoeruWritebackUploadResult({
    required this.success,
    required this.status,
    this.savedPath,
    this.savedName,
    this.errorMessage,
    this.isContainLyric,
    this.workScanQueued,
  });
}

/// Uploads translated `.lrc` files to a Kikoeru server using `/api/files/:id/*`.
class KikoeruLyricsWriteback {
  KikoeruLyricsWriteback._(this._access);

  final KikoeruWritebackAccess _access;
  Uri get endpoint => _access.endpoint;
  KikoeruWritebackStatus get status => _access.status;
  String? get lastErrorMessage => _access.lastErrorMessage;
  Future<KikoeruWritebackStatus>? _capabilityCheck;

  static KikoeruLyricsWriteback? connect(
    String? sourceBase, {
    required KikoeruWritebackCredentials Function() credentials,
    http.Client? client,
  }) {
    final access = KikoeruWritebackAccess.connect(
      sourceBase,
      credentials,
      client: client,
    );
    return access == null ? null : KikoeruLyricsWriteback._(access);
  }

  Future<KikoeruWritebackStatus> checkCapability({bool forceRefresh = false}) {
    if (forceRefresh) {
      _capabilityCheck = null;
    }
    return _capabilityCheck ??= _access.checkCapability();
  }

  Future<KikoeruWorkFilesTree?> fetchTree(int workId) =>
      _access.fetchTree(workId);

  Future<bool> ensureDirectory(
    int workId,
    String relativeDir, {
    Set<String>? knownExisting,
  }) => _access.ensureDirectory(
    workId,
    relativeDir,
    knownExisting: knownExisting,
  );

  Future<KikoeruWritebackUploadResult> upload({
    required int workId,
    required String targetDir,
    required String fileName,
    required String content,
    KikoeruWritebackConflictStrategy onConflict =
        KikoeruWritebackConflictStrategy.rename,
    Set<String>? knownExistingDirs,
    bool createMissingDirs = true,
  }) async {
    final normalizedDir = normalizeRelativeDir(targetDir);
    final cleanFileName = validateFileName(fileName);
    if (normalizedDir == null || cleanFileName == null) {
      _access.status = KikoeruWritebackStatus.invalidRequest;
      return const KikoeruWritebackUploadResult(
        success: false,
        status: KikoeruWritebackStatus.invalidRequest,
      );
    }

    if (createMissingDirs && normalizedDir.isNotEmpty) {
      final created = await _access.ensureDirectory(
        workId,
        normalizedDir,
        knownExisting: knownExistingDirs,
      );
      if (!created) {
        return KikoeruWritebackUploadResult(
          success: false,
          status: _access.status,
          errorMessage: _access.lastErrorMessage,
        );
      }
    }

    final request =
        http.MultipartRequest('POST', _access.uri('/api/files/$workId/upload'))
          ..fields['path'] = normalizedDir
          ..fields['onConflict'] = onConflict.apiValue
          ..files.add(
            http.MultipartFile.fromBytes(
              'files',
              utf8.encode(content),
              filename: cleanFileName,
            ),
          );

    try {
      final response = await _access.send(
        request,
        timeout: const Duration(seconds: 30),
      );
      if (response.statusCode != 200) {
        final status = _access.failure(response);
        _access.status = status;
        return KikoeruWritebackUploadResult(
          success: false,
          status: status,
          errorMessage: _access.lastErrorMessage,
        );
      }
      return _parseUploadResponse(response.body, onConflict);
    } on Exception {
      _access.status = KikoeruWritebackStatus.networkError;
      return const KikoeruWritebackUploadResult(
        success: false,
        status: KikoeruWritebackStatus.networkError,
      );
    }
  }

  /// Parses an HTTP 200 upload response.
  ///
  /// The server can return HTTP 200 with `success: false` and non-empty
  /// `errors` when `onConflict=error` hits an existing file or
  /// `onConflict=overwrite` collides with a directory/symlink.
  KikoeruWritebackUploadResult _parseUploadResponse(
    String body,
    KikoeruWritebackConflictStrategy onConflict,
  ) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      _access.status = KikoeruWritebackStatus.failed;
      return const KikoeruWritebackUploadResult(
        success: false,
        status: KikoeruWritebackStatus.failed,
      );
    }
    if (decoded is! Map) {
      _access.status = KikoeruWritebackStatus.failed;
      return const KikoeruWritebackUploadResult(
        success: false,
        status: KikoeruWritebackStatus.failed,
      );
    }
    final rawErrors = decoded['errors'];
    final errors = rawErrors is List ? rawErrors : const [];
    final isSuccess = decoded['success'] == true && errors.isEmpty;
    if (!isSuccess) {
      final errorMessages = <String>[];
      for (final err in errors) {
        if (err is Map) {
          final name = err['name']?.toString().trim() ?? '';
          final detail = err['error']?.toString().trim() ?? '';
          if (name.isNotEmpty && detail.isNotEmpty) {
            errorMessages.add('$name: $detail');
          } else if (detail.isNotEmpty) {
            errorMessages.add(detail);
          } else if (name.isNotEmpty) {
            errorMessages.add(name);
          }
        } else if (err != null) {
          final text = err.toString().trim();
          if (text.isNotEmpty) errorMessages.add(text);
        }
      }
      final joined = errorMessages.isNotEmpty
          ? errorMessages.join('; ')
          : decoded['error']?.toString().trim();
      final isConflict = _isConflictError(onConflict, joined);
      final failureStatus = isConflict
          ? KikoeruWritebackStatus.conflict
          : KikoeruWritebackStatus.failed;
      _access.status = failureStatus;
      _access.lastErrorMessage = joined;
      return KikoeruWritebackUploadResult(
        success: false,
        status: failureStatus,
        errorMessage: joined,
      );
    }

    String? savedPath;
    String? savedName;
    final rawFiles = decoded['files'];
    if (rawFiles is List && rawFiles.isNotEmpty && rawFiles.first is Map) {
      final first = rawFiles.first as Map;
      savedPath = first['path']?.toString();
      savedName = first['name']?.toString();
    }
    final memo = decoded['memo'];
    final isContainLyric = memo is Map ? memo['isContainLyric'] as bool? : null;
    final workScanQueued = decoded['workScanQueued'] as bool?;
    _access.status = KikoeruWritebackStatus.allowed;
    _access.lastErrorMessage = null;
    return KikoeruWritebackUploadResult(
      success: true,
      status: KikoeruWritebackStatus.allowed,
      savedPath: savedPath,
      savedName: savedName,
      isContainLyric: isContainLyric,
      workScanQueued: workScanQueued,
    );
  }

  bool _isConflictError(
    KikoeruWritebackConflictStrategy onConflict,
    String? message,
  ) {
    if (onConflict == KikoeruWritebackConflictStrategy.error) return true;
    final lower = message?.toLowerCase() ?? '';
    return lower.contains('exist') ||
        lower.contains('conflict') ||
        lower.contains('directory') ||
        lower.contains('symlink') ||
        lower.contains('同名') ||
        lower.contains('已存在') ||
        lower.contains('目录') ||
        lower.contains('符号链接');
  }

  void close() => _access.close();
}
