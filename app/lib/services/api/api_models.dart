part of '../api_service.dart';

/// 一页作品 + 服务端分页信息（用于 hasMore 判断）
class WorksPage {
  final List<Work> works;
  final int page;
  final int pageSize;
  final int totalCount;
  final bool hasMore;
  const WorksPage({
    required this.works,
    required this.page,
    required this.pageSize,
    required this.totalCount,
    required this.hasMore,
  });
}

/// 高级筛选页中的一个参数项。
class AdvancedFilterEntry {
  final String id;
  final String name;
  final int count;
  final Map<String, String> tagNames;

  const AdvancedFilterEntry({
    required this.id,
    required this.name,
    required this.count,
    this.tagNames = const {},
  });

  String label(Locale locale) =>
      TagNames.display(name, locale, translations: tagNames);
}

final class WorkTagEmailRequired implements Exception {
  const WorkTagEmailRequired();
}

class _ParseMediaFrame {
  final List<dynamic> raw;
  final String parentPath;
  final MediaNode? parent;
  final List<MediaNode> nodes = [];
  int cursor = 0;
  _ParseMediaFrame(this.raw, this.parentPath, {this.parent});
}

class _SortMediaFrame {
  final List<MediaNode> original;
  final MediaNode? parent;
  final List<MediaNode> sorted = [];
  int cursor = 0;
  _SortMediaFrame(this.original, {this.parent});
}

class _LyricCandidate {
  final String title;
  final String path;
  final String? url;
  int score;
  _LyricCandidate({
    required this.title,
    required this.path,
    required this.url,
    required this.score,
  });
}

/// 在线歌词候选（公开给播放器选择）
class LyricCandidate {
  final String title;
  final String path;
  final String? url;
  final int score;
  const LyricCandidate({
    required this.title,
    required this.path,
    required this.url,
    required this.score,
  });
}
