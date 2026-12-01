import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'kikoeru_writeback_access.dart';

/// Writes a copy to the original self-hosted site after the local save.
///
/// 服务端把回写复用在现成的歌词保存接口上：`POST /api/media/save-lrc/:workId`，
/// `writePath` 形如 `kikoeta.lrc/<源文件名>.kikoeta.lrc` 时走回写规则
/// （写入作品根目录的 `kikoeta.lrc` 文件夹、独占创建、内容相同幂等）。
class KikoeruLyricsWriteback {
  KikoeruLyricsWriteback._(this._access);

  static final _mediaRoute = RegExp(r'/(?:stream|download)/([0-9]+)/[0-9]+$');
  final KikoeruWritebackAccess _access;
  Uri get _endpoint => _access.endpoint;
  KikoeruWritebackStatus get status => _access.status;
  Future<bool?>? _supported;
  Future<bool?> check() => _supported ??= _probe();

  static bool isValidKey(String key) =>
      KikoeruWritebackCredentials.isValidKey(key);

  static KikoeruLyricsWriteback? connect(
    String? sourceBase,
    Map<String, String> headers, {
    required String key,
    KikoeruWritebackCredentials Function()? credentials,
  }) {
    final access = KikoeruWritebackAccess.connect(
      sourceBase,
      credentials ??
          () => KikoeruWritebackCredentials(
            authorization: headers['Authorization'],
            key: key,
          ),
    );
    return access == null ? null : KikoeruLyricsWriteback._(access);
  }

  /// null means writeback was skipped for this track or account.
  Future<bool?> write({
    required int workId,
    required String? mediaUrl,
    required String trackPath,
    required String content,
  }) async {
    final media = mediaUrl == null ? null : Uri.tryParse(mediaUrl);
    if (media == null ||
        media.scheme != _endpoint.scheme ||
        media.host != _endpoint.host ||
        media.port != _endpoint.port ||
        media.userInfo.isNotEmpty ||
        trackPath.isEmpty) {
      return null;
    }
    final mediaPrefix = _endpoint.resolve('.').path;
    if (!media.path.startsWith(mediaPrefix)) return null;
    final route = _mediaRoute.firstMatch(media.path);
    if (route == null || int.tryParse(route[1]!) != workId) return null;
    final supported = await check();
    if (supported != true) return supported;
    final uri = _endpoint.replace(
      path: '${_endpoint.path}/api/media/save-lrc/$workId',
    );
    // 回写统一放在作品根目录的 kikoeta.lrc 文件夹里，文件名为源文件名（去掉扩展名）。
    final trackName = trackPath.replaceAll('\\', '/').split('/').last;
    final dot = trackName.lastIndexOf('.');
    final sourceName = dot > 0 ? trackName.substring(0, dot) : trackName;
    if (sourceName.isEmpty) return null;
    final writePath = 'kikoeta.lrc/$sourceName.kikoeta.lrc';
    final request = http.Request('POST', uri)
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode({'writePath': writePath, 'content': content});
    try {
      final response = await _access.send(request);
      if (response.statusCode == 200) {
        _access.status = KikoeruWritebackStatus.allowed;
        return true;
      }
      _access.status = _access.failure(response);
      return false;
    } on Exception {
      // A transport failure applies to the site. Keep saving later tracks locally.
      _supported = Future.value(null);
      _access.status = KikoeruWritebackStatus.networkError;
      return false;
    }
  }

  Future<bool?> _probe() async {
    final result = await _access.check();
    if (result == KikoeruWritebackStatus.allowed) return true;
    if (const {
      KikoeruWritebackStatus.disabled,
      KikoeruWritebackStatus.unsupported,
    }.contains(result)) {
      return null;
    }
    return false;
  }

  void close() => _access.close();
}
