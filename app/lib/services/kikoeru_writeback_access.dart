import 'dart:convert';

import 'package:http/http.dart' as http;

enum KikoeruWritebackStatus {
  unknown,
  allowed,
  disabled,
  unsupported,
  loginRequired,
  roleForbidden,
  keyRequired,
  keyInvalid,
  unconfigured,
  sourceUnavailable,
  directoryUnwritable,
  conflict,
  networkError,
  failed,
}

class KikoeruWritebackCredentials {
  static final _keyPattern = RegExp(r'^[A-Za-z0-9]{16}$');
  final String? authorization;
  final String key;
  const KikoeruWritebackCredentials({this.authorization, this.key = ''});

  static bool isValidKey(String key) =>
      key.length == 16 && _keyPattern.hasMatch(key);

  Map<String, String> get headers => {
    if (authorization?.isNotEmpty == true) 'Authorization': authorization!,
    if (isValidKey(key)) 'X-Kikoeru-Writeback-Key': key,
  };
}

/// 回写能力探测与权限检查。
///
/// Kikoeru 服务端的回写复用现成的歌词保存接口：
/// - 能力：`GET /api/config/shared` 的 `sharedConfig.kikoetaWriteback`；
/// - 写入：`POST /api/media/save-lrc/:workId`，`writePath` 指向 `kikoeta.lrc/<源文件名>.kikoeta.lrc`。
class KikoeruWritebackAccess {
  final Uri base;
  final KikoeruWritebackCredentials Function() credentials;
  final http.Client _client = http.Client();
  String authentication = 'unknown';
  KikoeruWritebackStatus status = KikoeruWritebackStatus.unknown;

  KikoeruWritebackAccess._(this.base, this.credentials);

  /// 站点根地址（不含 `/api`），写回相关请求都挂在它下面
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
    KikoeruWritebackCredentials Function() credentials,
  ) {
    final normalized = normalizeBase(sourceBase);
    if (normalized == null) return null;
    return KikoeruWritebackAccess._(Uri.parse(normalized), credentials);
  }

  Uri _uri(String path) => base.replace(path: '${base.path}$path');

  bool get needsKey =>
      !const {
        KikoeruWritebackStatus.unknown,
        KikoeruWritebackStatus.disabled,
        KikoeruWritebackStatus.unsupported,
        KikoeruWritebackStatus.networkError,
      }.contains(status) &&
      (authentication == 'account_and_key' || authentication == 'key');

  /// 是否需要站点账号：未开启用户验证的站点只校验回写密钥
  bool get needsLogin =>
      authentication == 'account' || authentication == 'account_and_key';

  Future<KikoeruWritebackStatus> check() async {
    status = KikoeruWritebackStatus.unknown;
    try {
      final shared = await send(
        http.Request('GET', _uri('/api/config/shared')),
      );
      if (shared.statusCode == 401) {
        return status = KikoeruWritebackStatus.loginRequired;
      }
      if (shared.statusCode != 200) return status = failure(shared);
      final policy = _writebackPolicy(shared.body);
      if (policy == null) return status = KikoeruWritebackStatus.unsupported;
      final enabled = policy['enabled'];
      final auth = policy['authentication'];
      if (enabled is! bool || auth is! String) {
        return status = KikoeruWritebackStatus.unsupported;
      }
      if (!enabled) return status = KikoeruWritebackStatus.disabled;
      if (!const {
        'none',
        'account',
        'account_and_key',
        'key',
      }.contains(auth)) {
        return status = KikoeruWritebackStatus.unsupported;
      }
      authentication = auth;
      // 旧服务在未开启用户验证时会返回 none（不校验任何凭据）
      if (authentication == 'none') {
        return status = KikoeruWritebackStatus.allowed;
      }
      // key 模式只校验回写密钥，探测请求不携带账号也能通过
      return status = await _probe();
    } on Exception {
      return status = KikoeruWritebackStatus.networkError;
    }
  }

  Map? _writebackPolicy(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final shared = decoded['sharedConfig'];
        if (shared is Map && shared['kikoetaWriteback'] is Map) {
          return shared['kikoetaWriteback'] as Map;
        }
      }
    } on FormatException {
      /* 老服务端可能返回 HTML */
    }
    return null;
  }

  /// 用不存在的 workId=0 探测权限：服务端先鉴权再查作品，
  /// 因此 401/403 说明权限不足，其余响应说明鉴权已通过。
  Future<KikoeruWritebackStatus> _probe() async {
    final request = http.Request('POST', _uri('/api/media/save-lrc/0'))
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode({
        'writePath': 'kikoeta.lrc/probe.kikoeta.lrc',
        'content': 'probe',
      });
    final response = await send(request);
    if (response.statusCode == 401) {
      return KikoeruWritebackStatus.loginRequired;
    }
    if (response.statusCode == 403) return failure(response);
    final code = _code(response.body);
    switch (code) {
      case 'writeback_disabled':
        return KikoeruWritebackStatus.disabled;
      case 'writeback_unconfigured':
        return KikoeruWritebackStatus.unconfigured;
      case 'role_forbidden':
        return KikoeruWritebackStatus.roleForbidden;
      case 'key_invalid':
        return credentials().key.isEmpty
            ? KikoeruWritebackStatus.keyRequired
            : KikoeruWritebackStatus.keyInvalid;
      case 'source_unavailable':
      case 'lyrics_conflict':
      case 'directory_unwritable':
        return KikoeruWritebackStatus.allowed;
    }
    if (response.statusCode == 200 || response.statusCode == 404) {
      return KikoeruWritebackStatus.allowed;
    }
    if (response.statusCode >= 500) {
      // 探测请求本身缺少作品行，权限已经通过
      return KikoeruWritebackStatus.allowed;
    }
    return failure(response);
  }

  String? _code(String body) {
    try {
      final data = jsonDecode(body);
      if (data is Map && data['code'] is String) return data['code'] as String;
    } on FormatException {
      /* 老服务端返回纯文本 */
    }
    return null;
  }

  KikoeruWritebackStatus failure(http.Response response) {
    final code =
        _code(response.body) ?? response.headers['x-kikoeru-writeback-error'];
    if (response.statusCode == 401) return KikoeruWritebackStatus.loginRequired;
    return switch (code) {
      'writeback_disabled' => KikoeruWritebackStatus.disabled,
      'role_forbidden' => KikoeruWritebackStatus.roleForbidden,
      'key_invalid' =>
        credentials().key.isEmpty
            ? KikoeruWritebackStatus.keyRequired
            : KikoeruWritebackStatus.keyInvalid,
      'writeback_unconfigured' => KikoeruWritebackStatus.unconfigured,
      'source_unavailable' => KikoeruWritebackStatus.sourceUnavailable,
      'directory_unwritable' => KikoeruWritebackStatus.directoryUnwritable,
      'lyrics_conflict' => KikoeruWritebackStatus.conflict,
      _ => switch (response.statusCode) {
        403 => KikoeruWritebackStatus.failed,
        404 => KikoeruWritebackStatus.unsupported,
        409 => KikoeruWritebackStatus.conflict,
        _ => KikoeruWritebackStatus.failed,
      },
    };
  }

  Future<http.Response> send(
    http.Request request, {
    bool authenticated = true,
  }) async {
    request.followRedirects = false;
    if (authenticated) request.headers.addAll(credentials().headers);
    final streamed = await _client
        .send(request)
        .timeout(const Duration(seconds: 4));
    return http.Response.fromStream(
      streamed,
    ).timeout(const Duration(seconds: 4));
  }

  void close() => _client.close();
}
