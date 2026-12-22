import 'work_models.dart';

/// 歌单中的可播放音频文件快照。
///
/// URL 一并保存，避免歌单展示时再次请求整棵媒体树；若旧数据只有
/// 文件名，则 url/path 为空，仍可正常展示但无法从歌单直接播放。
class PlaylistTrack {
  final String title;
  final String path;
  final String? url;
  final int duration;

  const PlaylistTrack({
    required this.title,
    required this.path,
    this.url,
    this.duration = 0,
  });
}

/// 歌单条目（一个作品及其音频文件）
class PlaylistEntry {
  final String rj;
  final String title;
  final String circle;
  Age? age;
  final List<PlaylistTrack> tracks;
  PlaylistEntry({
    required this.rj,
    required this.title,
    required this.circle,
    this.age,
    this.tracks = const [],
  });
}

/// 服务器歌单（one 站）
class PlaylistInfo {
  final String id;
  final String name;
  final int worksCount;
  final String? coverUrl;
  final bool isSystemLiked;

  /// 歌单描述（导入/分享的歌单常带说明）。
  final String description;

  /// 创建者用户名；`isOwned` 为 false 表示别人分享、当前账号收藏的歌单。
  final String userName;

  /// 0=私有，1=链接共享，2=公开。
  final int privacy;

  final int playbackCount;
  final String locale;
  final String createdAt;
  final String updatedAt;

  /// one 站自带的系统歌单（喜欢/标记）。
  final bool isSystem;

  /// 自建或自带歌单：可以编辑；导入的歌单只能取消收藏。
  final bool isOwned;

  const PlaylistInfo({
    required this.id,
    required this.name,
    required this.worksCount,
    this.coverUrl,
    this.isSystemLiked = false,
    this.description = '',
    this.userName = '',
    this.privacy = 0,
    this.playbackCount = 0,
    this.locale = '',
    this.createdAt = '',
    this.updatedAt = '',
    this.isSystem = false,
    this.isOwned = false,
  });
}
