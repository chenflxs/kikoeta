import 'dart:ui' show Locale;

import '../l10n/tag_names.dart';

enum Age { all, r15, r18 }

/// 首页字幕筛选状态：不筛选、仅在线字幕、所有字幕来源。
enum SubtitleFilter { none, online, all }

/// 同一作品的其它语言版本（由作品详情接口提供）。
class LanguageEdition {
  final int id;
  final String title;
  final String? language;
  final bool isOriginal;

  const LanguageEdition({
    required this.id,
    required this.title,
    this.language,
    this.isOriginal = false,
  });
}

typedef WorkTagVote = ({int id, int myVote, int? upvotes, int? downvotes});

class Work {
  final String rj;
  final String title;
  final String circle;
  final String va;
  final Age age;
  final bool ageKnown;
  final String dur;
  final String releaseDate;
  final List<String> tags;
  final List<String> grayTags; // 低愿力标签（需投票，显示为灰色）
  final Map<String, Map<String, String>> tagNames;
  final Map<String, WorkTagVote> tagVotes;
  final int grad; // 封面渐变索引
  final String? coverUrl;
  final bool hasSubtitle;
  final int? apiId;
  // 评价接口是否返回了当前用户的评价关联；null 表示接口未提供该字段。
  final bool? hasReview;
  final List<LanguageEdition> languageEditions;

  /// 平均评分（0~5，来自作品详情/列表的 rate_average_2dp）。
  final double rating;

  /// 当前账号的评分（0~5）；null 表示未评分。
  final double? userRating;

  /// 当前账号的播放标记：marked/listening/listened/replay/postponed。
  final String? progress;

  /// 当前账号的评论正文。
  final String? reviewText;

  const Work({
    required this.rj,
    required this.title,
    required this.circle,
    required this.va,
    required this.age,
    this.ageKnown = true,
    required this.dur,
    this.releaseDate = '',
    required this.tags,
    this.grayTags = const [],
    this.tagNames = const {},
    this.tagVotes = const {},
    required this.grad,
    this.coverUrl,
    this.hasSubtitle = false,
    this.apiId,
    this.hasReview,
    this.languageEditions = const [],
    this.rating = 0,
    this.userRating,
    this.progress,
    this.reviewText,
  });

  String tagLabel(String name, Locale locale) =>
      TagNames.display(name, locale, translations: tagNames[name]);

  Work withAge(Age value) => Work(
    rj: rj,
    title: title,
    circle: circle,
    va: va,
    age: value,
    dur: dur,
    releaseDate: releaseDate,
    tags: tags,
    grayTags: grayTags,
    tagNames: tagNames,
    tagVotes: tagVotes,
    grad: grad,
    coverUrl: coverUrl,
    hasSubtitle: hasSubtitle,
    apiId: apiId,
    hasReview: hasReview,
    languageEditions: languageEditions,
    rating: rating,
    userRating: userRating,
    progress: progress,
    reviewText: reviewText,
  );
}

/// 作品媒体树节点（文件夹 / 文件）
class MediaNode {
  final String title;
  final String type; // folder / file
  final String path;
  final List<MediaNode> children;
  final String? url;
  final String? downloadUrl;
  final int duration; // 音频时长（秒），文件夹为 0
  // Only cross-work playlist queues need an explicit owner.
  final Work? work;
  const MediaNode({
    required this.title,
    required this.type,
    required this.path,
    this.children = const [],
    this.url,
    this.downloadUrl,
    this.duration = 0,
    this.work,
  });

  bool get isDir => type == 'folder';
}

class LyricLine {
  final int timeMs;
  final String jp;
  final String zh;
  const LyricLine(this.timeMs, this.jp, this.zh);
}

class CustomSite {
  String alias;
  String url;
  String user;
  String pass;
  CustomSite({
    required this.alias,
    required this.url,
    this.user = '',
    this.pass = '',
  });
}
