import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' show Locale;

import 'package:flutter_rust_bridge/flutter_rust_bridge.dart' show Uint64List;

import '../data.dart';
import '../l10n/app_language.dart';
import '../src/rust/api/kikoeru_api.dart';
import '../src/rust/api/simple.dart';
import '../src/rust/api/textcodec.dart';
import '../l10n/strings.dart';
import '../l10n/tag_names.dart';
import 'dlsite_play_service.dart';
import 'media_title_order.dart';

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

/// asmr.one API 客户端（网络请求统一由 Rust 核心执行）。
class ApiService {
  static final _playbackAgeRequests =
      <(AppState, String, String), Future<void>>{};
  static String resolveBase(AppState app) {
    if (app.isDlsite) return DlsitePlaySession.origin;
    if (app.customServer && app.customSites.isNotEmpty) {
      return app.customSites[app.customServerIdx].url;
    }
    return 'https://api.asmr.one';
  }

  /// 读取高级筛选页的声音、社团或标签列表。
  ///
  /// 这三个列表接口是 kikoeru/one 站通用的元数据接口，返回形如
  /// [{"id": 1, "name": "...", "count": 12}] 的数组。
  static Future<List<AdvancedFilterEntry>> fetchAdvancedFilterEntries(
    AppState app,
    String kind,
  ) async {
    const allowed = {'vas', 'circles', 'tags'};
    if (!allowed.contains(kind)) {
      throw ArgumentError.value(
        kind,
        'kind',
        appL10n.apiServiceFetchAdvancedFilterEntriesValue,
      );
    }
    final base = resolveBase(app).replaceFirst(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/api/$kind/');
    // 与作品/封面请求一样走 Rust reqwest：它会复用应用代理配置，
    // 避免 Windows 上 Dart HttpClient 的 TLS 握手失败。
    final bytes = await apiGetBytes(url: uri.toString());
    final decoded = jsonDecode(utf8.decode(bytes));
    final raw = decoded is List
        ? decoded
        : decoded is Map
        ? (decoded['data'] ??
              decoded['items'] ??
              decoded['results'] ??
              const [])
        : const [];
    if (raw is! List) {
      throw FormatException(
        appL10n.apiServiceFetchAdvancedFilterEntriesFormatException,
      );
    }

    final entries = <AdvancedFilterEntry>[];
    for (final value in raw) {
      if (value is! Map) continue;
      final name = value['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      final count = _metadataCount(value);
      entries.add(
        AdvancedFilterEntry(
          id: value['id']?.toString() ?? name,
          name: name,
          count: count,
          tagNames: kind == 'tags' ? TagNames.fromApi(value) : const {},
        ),
      );
    }
    entries.sort((a, b) {
      final countOrder = b.count.compareTo(a.count);
      return countOrder != 0 ? countOrder : a.name.compareTo(b.name);
    });
    return entries;
  }

  static int _metadataCount(Map value) {
    for (final key in const [
      'count',
      'works_count',
      'work_count',
      'worksCount',
    ]) {
      final raw = value[key];
      if (raw is num) return raw.toInt();
      final parsed = int.tryParse(raw?.toString() ?? '');
      if (parsed != null) return parsed;
    }
    return 0;
  }

  static Future<WorksPage> fetchWorks(
    AppState app, {
    int page = 1,
    int perPage = 20,
  }) async {
    if (app.dlsiteSession case final session?) {
      return _dlsiteWorksPage(app, session, page: page, perPage: perPage);
    }
    final base = resolveBase(app);
    if (app.customServer) {
      // kikoeru-express：分页大小由服务器配置决定，年龄用 nsfw、字幕用 lyric
      final json = await apiGetCustomWorks(
        base: base,
        page: page,
        order: orderParam(app),
        sort: app.orderAsc ? 'asc' : 'desc',
        nsfw: customNsfw(app.ageFilters),
        lyric: customLyric(app.subtitleFilter),
        seed: app.sort == 'random' ? app.randomSeed?.toString() : null,
      );
      return parseWorks(json, base: base, perPage: perPage);
    }
    if (app.sort != 'random' &&
        (app.category == 'hot' || app.category == 'rec')) {
      final json = await _fetchOneCategoryWorks(
        app,
        page: page,
        perPage: perPage,
      );
      return parseWorks(json, base: base, perPage: perPage);
    }
    // asmr.one：年龄筛选改为搜索对应的年龄 tag，由服务端过滤，避免客户端逐页补拉
    final ageTag = oneAgeTag(app.ageFilters);
    if (ageTag != null) {
      final json = await apiSearch(
        base: base,
        query: ageTag,
        page: page,
        perPage: perPage,
        order: orderParam(app),
        sort: app.orderAsc ? 'asc' : 'desc',
        subtitle: app.subtitleFilter == SubtitleFilter.online ? true : null,
        seed: app.sort == 'random' ? app.randomSeed?.toString() : null,
      );
      return parseWorks(json, base: base, perPage: perPage);
    }
    final json = await apiGetWorks(
      base: base,
      page: page,
      perPage: perPage,
      order: orderParam(app),
      sort: app.orderAsc ? 'asc' : 'desc',
      subtitle: app.subtitleFilter == SubtitleFilter.online ? true : null,
      seed: app.sort == 'random' ? app.randomSeed?.toString() : null,
    );
    return parseWorks(json, base: base, perPage: perPage);
  }

  /// asmr.one 热门/推荐页面实际使用 recommender POST 接口，而不是
  /// GET /api/works/{popular,recommend}。后者不存在，会导致页面显示无网络连接。
  static Future<String> _fetchOneCategoryWorks(
    AppState app, {
    required int page,
    required int perPage,
  }) async {
    final base = resolveBase(app);
    final keyword = oneAgeTag(app.ageFilters) ?? '';
    if (app.category == 'hot') {
      return apiGetRecommenderPopular(
        base: base,
        keyword: keyword,
        page: page,
        subtitle: app.subtitleFilter == SubtitleFilter.online,
      );
    }
    return apiGetRecommenderRecommend(
      base: base,
      recommenderUuid: app.recommenderUuid,
      keyword: keyword,
      page: page,
      subtitle: app.subtitleFilter == SubtitleFilter.online,
    );
  }

  static Future<WorksPage> searchWorks(
    AppState app,
    String query, {
    int page = 1,
    int perPage = 20,
    // 搜索结果持有自己的 seed，避免刷新搜索打乱首页后续分页。
    int? randomSeed,
  }) async {
    if (app.dlsiteSession case final session?) {
      return _dlsiteWorksPage(
        app,
        session,
        page: page,
        perPage: perPage,
        query: query,
        randomSeed: randomSeed,
      );
    }
    final base = resolveBase(app);
    if (app.customServer) {
      final searchKeyword = customSearchKeyword(query);
      final json = await apiSearchCustom(
        base: base,
        keyword: searchKeyword,
        page: page,
        order: orderParam(app),
        sort: app.orderAsc ? 'asc' : 'desc',
        nsfw: customNsfw(app.ageFilters),
        lyric: customLyric(app.subtitleFilter),
        seed: app.sort == 'random'
            ? (randomSeed ?? app.randomSeed)?.toString()
            : null,
      );
      return parseWorks(json, base: base, perPage: perPage);
    }
    // asmr.one：把年龄 tag 拼进搜索关键词，由服务端一并 AND 过滤
    final ageTag = oneAgeTag(app.ageFilters);
    final q = ageTag == null ? query : '${query.trim()} $ageTag'.trim();
    final json = await apiSearch(
      base: base,
      query: q,
      page: page,
      perPage: perPage,
      order: orderParam(app),
      sort: app.orderAsc ? 'asc' : 'desc',
      subtitle: app.subtitleFilter == SubtitleFilter.online ? true : null,
      seed: app.sort == 'random'
          ? (randomSeed ?? app.randomSeed)?.toString()
          : null,
    );
    return parseWorks(json, base: base, perPage: perPage);
  }

  /// 随心听使用 asmr.one 的专用随机作品请求。
  ///
  /// 服务端会以 `betterRandom` 返回一个随机作品，客户端必须直接使用响应
  /// 的首项，不能将首页筛选、分页或本地历史逻辑混入这个请求。
  static Future<Work?> fetchRandomWork(AppState app) async {
    if (app.dlsiteSession case final session?) {
      final works = await session.works(
        ages: app.hasAgeFilter ? app.ageFilters : const {},
        sfw: app.sfwMode,
      );
      final visible = works
          .where((work) => !app.isBlacklistedWork(work))
          .toList();
      return visible.isEmpty ? null : visible[Random().nextInt(visible.length)];
    }
    final base = resolveBase(app);
    final json = await apiGetRandomWork(base: base);
    return parseWorks(json, base: base, perPage: 1).works.firstOrNull;
  }

  /// 读取单部作品详情（`?v=2`，含当前账号的评分/标记/评论），
  /// 以取得首页列表未携带的多语言版本与评价信息。
  static Future<Work> fetchWork(AppState app, int id) async {
    if (app.dlsiteSession case final session?) return session.work(id);
    final json = await apiGetWorkV2(base: resolveBase(app), rj: id.toString());
    final decoded = jsonDecode(json);
    if (decoded is! Map) {
      throw FormatException(appL10n.apiServiceFetchWorkFormatException);
    }
    final map = Map<String, dynamic>.from(decoded);
    _rememberPlaybackState(app, id, map);
    return _mapWork(map, 0, resolveBase(app));
  }

  static bool supportsWorkTagVoting(AppState app, Work work) =>
      !app.customServer && !app.isDlsite && work.apiId != null;

  static bool canEditWorkTags(AppState app, Work work) =>
      supportsWorkTagVoting(app, work) && app.hasOneCredentials;

  static Future<void> attachWorkTags(AppState app, Work work, List<int> ids) {
    if (!canEditWorkTags(app, work)) {
      throw StateError(appL10n.workTagSignIn);
    }
    return _runWorkTagEdit(
      () => apiAttachOneWorkTags(
        workId: BigInt.from(work.apiId!),
        tagIds: Uint64List.fromList(ids),
      ),
    );
  }

  static Future<void> voteWorkTag(
    AppState app,
    Work work,
    int tagId,
    int status,
  ) {
    if (!canEditWorkTags(app, work)) {
      throw StateError(appL10n.workTagSignIn);
    }
    return _runWorkTagEdit(
      () => apiVoteOneWorkTag(
        workId: BigInt.from(work.apiId!),
        tagId: BigInt.from(tagId),
        status: status,
      ),
    );
  }

  static Future<void> _runWorkTagEdit(Future<void> Function() request) async {
    try {
      await request();
    } on String catch (error, stack) {
      // The Rust bridge returns a failed HTTP response as "HTTP <code>: <body>".
      const prefix = 'HTTP 400: ';
      if (error.startsWith(prefix)) {
        try {
          final body = jsonDecode(error.substring(prefix.length));
          if (body is Map && body['error'] == 'vote.mustBindEmailFirst') {
            Error.throwWithStackTrace(const WorkTagEmailRequired(), stack);
          }
        } on FormatException {
          // Other response formats retain the original HTTP error.
        }
      }
      rethrow;
    }
  }

  /// Playback and automatic track changes share one metadata backfill request.
  static Future<void> ensurePlaybackAge(AppState app) {
    final work = app.currentWork;
    if (work == null || work.ageKnown) return Future.value();
    final id = work.apiId ?? apiIdFromRj(work.rj);
    if (id == null) return Future.value();
    final base = resolveBase(app);
    final key = (app, base, work.rj);
    Future<void> load() async {
      try {
        final details = await fetchWork(app, id);
        if (resolveBase(app) == base &&
            details.apiId == id &&
            details.ageKnown) {
          app.completePlaybackAge(work, details.age);
        }
      } catch (_) {
        // Metadata failure must not interrupt audio; the next playback can retry.
      }
    }

    return _playbackAgeRequests.putIfAbsent(
      key,
      () => load().whenComplete(() {
        _playbackAgeRequests.remove(key);
      }),
    );
  }

  /// 快速打分 / 保存评价与标记（PUT /api/review）。
  ///
  /// 只提交本次明确修改的字段，未传的字段保持服务端原值。
  static Future<void> submitReview(
    AppState app,
    Work work, {
    double? rating,
    String? reviewText,
    String? progress,
  }) async {
    if (app.dlsiteSession case final session?) {
      if (progress == null || rating != null || reviewText != null) {
        throw UnsupportedError('DLsite Play only supports viewing status.');
      }
      await session.setProgress(work.rj, progress);
      if (identical(app.dlsiteSession, session)) app.refreshDlsiteWorks();
      return;
    }
    final id = work.apiId;
    if (id == null) throw Exception(appL10n.workPageOpenReviewDialogToast);
    await apiSubmitReview(
      base: resolveBase(app),
      workId: BigInt.from(id),
      rating: rating,
      reviewText: reviewText,
      progress: progress,
    );
  }

  /// 取消打分：把当前账号的评分置空（PUT /api/review，rating=null）。
  static Future<void> clearReviewRating(AppState app, Work work) async {
    final id = work.apiId;
    if (id == null) {
      throw Exception(appL10n.apiServiceClearReviewRatingException);
    }
    await apiClearReviewRating(base: resolveBase(app), workId: BigInt.from(id));
  }

  /// 取消播放标记：把 progress 置空（PUT /api/review，progress=null），
  /// 评分和评论保持不变。
  static Future<void> clearReviewProgress(AppState app, Work work) async {
    final id = work.apiId;
    if (id == null) {
      throw Exception(appL10n.apiServiceClearReviewProgressException);
    }
    await apiClearReviewProgress(
      base: resolveBase(app),
      workId: BigInt.from(id),
    );
  }

  /// 删除该作品的评价与标记（DELETE /api/review）。
  static Future<void> deleteReview(AppState app, Work work) async {
    final id = work.apiId;
    if (id == null) throw Exception(appL10n.apiServiceDeleteReviewException);
    await apiDeleteFavoriteReview(
      base: resolveBase(app),
      workId: BigInt.from(id),
    );
  }

  /// asmr.one 相似作品（作品详情页文件列表下方）。
  ///
  /// 接口与站点一致：`itemId` 是作品数字 id，`keyword` 传空表示不做关键词
  /// 过滤；服务端默认每页 20 条，通过 `page` 继续加载剩余结果。
  /// 该接口仅 one 站提供，自建站直接返回空列表。
  static Future<WorksPage> fetchSimilarWorks(
    AppState app,
    Work work, {
    int page = 1,
  }) async {
    final id = work.apiId;
    if (id == null || app.customServer) {
      return const WorksPage(
        works: [],
        page: 1,
        pageSize: 20,
        totalCount: 0,
        hasMore: false,
      );
    }
    final base = resolveBase(app);
    final json = await apiGetRecommenderNeighbors(
      base: base,
      itemId: '$id',
      keyword: '',
      page: page,
    );
    return parseWorks(json, base: base);
  }

  /// 相似作品展示口径：去掉当前作品自身和黑名单作品；SFW 模式下只保留
  /// 全年龄作品，与首页列表保持一致。
  static List<Work> filterSimilarWorks(
    List<Work> works, {
    required Work current,
    required bool sfwMode,
    required bool Function(Work work) isBlacklisted,
  }) {
    return works
        .where(
          (w) =>
              w.rj != current.rj &&
              !isBlacklisted(w) &&
              !(sfwMode && w.age != Age.all),
        )
        .toList();
  }

  /// 从作品番号还原 kikoeru-express 的内部数字 id。
  ///
  /// 低 12 位是番号数字，更高位是番号类型（RJ=0、BJ=1、VJ=2、CC=3），
  /// 所以 `RJ01653004` → 1653004、`BJ012345` → 1000000012345。
  static int? apiIdFromRj(String rj) {
    final text = rj.trim().toUpperCase();
    if (text.isEmpty) return null;
    var type = 0;
    var digits = text;
    for (final entry in const {
      'RJ': 0,
      'BJ': 1,
      'VJ': 2,
      'CC': 3,
    }.entries) {
      if (text.startsWith(entry.key)) {
        type = entry.value;
        digits = text.substring(2);
        break;
      }
    }
    final number = int.tryParse(digits);
    if (number == null || number <= 0 || number >= 1000000000000) {
      return null;
    }
    return type * 1000000000000 + number;
  }

  /// 从 kikoeru-express 的内部数字 id 还原作品番号。
  ///
  /// 与 [apiIdFromRj] 互逆：RJ 补 6 位（≥7 位时补 8 位），
  /// BJ/VJ/CC 等类型按 `id ÷ 1e12` 取前缀。
  static String workCodeFromApiId(int id) {
    const splitter = 1000000000000;
    const prefixes = ['RJ', 'BJ', 'VJ', 'CC'];
    final type = id ~/ splitter;
    final prefix = type >= 0 && type < prefixes.length ? prefixes[type] : 'RJ';
    final digits = id % splitter;
    final text = digits.toString();
    final padded = digits >= 1000000
        ? text.padLeft(8, '0')
        : text.padLeft(6, '0');
    return '$prefix$padded';
  }

  static int? apiIdForWork(AppState app, String number) => app.isDlsite
      ? DlsitePlaySession.idForNumber(number.toUpperCase())
      : apiIdFromRj(number);

  /// 首页/搜索排序参数：所有分类均按用户选择传递给服务器。
  static String orderParam(AppState app) {
    if (app.customServer) {
      // kikoeru-express 的 /works 只认这些列（rating 在 t_work 上不存在，
      // 传了会 500）：release / rate_average_2dp / dl_count / price /
      // review_count / id / created_at / random / total_duration。
      return switch (app.sort) {
        'date' => 'release',
        'collect' => 'created_at',
        'myrating' || 'rating' => 'rate_average_2dp',
        'sales' => 'dl_count',
        'price' => 'price',
        'comments' => 'review_count',
        'rj' => 'id',
        'duration' => app.serverSupports('total_duration_order')
            ? 'total_duration'
            : 'release',
        'random' => 'random',
        _ => 'release',
      };
    }
    return switch (app.sort) {
      // 发布时间 = DLsite 发布日期；收录时间 = one 站收录日期（两个参数行为不同）
      'date' => 'release',
      'collect' => 'create_date',
      'myrating' => 'rating',
      'sales' => 'dl_count',
      'price' => 'price',
      'rating' => 'rate_average_2dp',
      'comments' => 'review_count',
      'rj' => 'id',
      'random' => 'random',
      _ => 'release',
    };
  }

  /// kikoeru-express 的 nsfw 参数：1=全年龄 2=仅R18（服务端无 R15 分级，按全年龄处理）。
  static int? customNsfw(Object? ageFilters) {
    final filters = _normalizeAgeFilters(ageFilters);
    if (filters.isEmpty || filters.length == 3) return null;
    if (filters.length == 1) {
      return filters.single == 2 ? 2 : 1;
    }
    // 自建站只支持“全年龄/非全年龄”两档；无法精确表达的组合不加限制。
    if (filters.contains(2) && !filters.contains(0)) return 2;
    if (!filters.contains(2)) return 1;
    return null;
  }

  /// kikoeru-express 的 lyric 参数：由 `local`、`ai`、`no` 组成的组合，
  /// 服务端按 OR 过滤（`ai_local` 表示有本地或 AI 歌词，`local_no` 表示有本地
  /// 歌词或没有歌词）。客户端三档字幕筛选对应如下，不筛选时不传：
  /// - 仅在线字幕 → `ai`
  /// - 所有字幕来源 → `ai_local`
  static String? customLyric(SubtitleFilter filter) {
    return switch (filter) {
      SubtitleFilter.none => null,
      SubtitleFilter.online => 'ai',
      SubtitleFilter.all => 'ai_local',
    };
  }

  /// 把 asmr.one 风格的高级搜索词转换成 kikoeru-express 的搜索参数。
  ///
  /// 服务端只支持 `{t,d}` 条件数组（t：1 模糊、2 声优、3 标签、4 社团、5 番号），
  /// 所以 `$tag:`/`$va:`/`$circle:` 转成模糊条件（服务端模糊匹配也覆盖这些名字），
  /// `$duration:`/`$rate:`/`$price:`/`$sell:`/`$age:`/`$lang:` 等 one 站专属条件
  /// 服务端没有对应实现，直接丢弃，避免整串当成关键词导致搜不到任何作品。
  /// 只有一个模糊条件时返回裸文本，保留服务端对纯番号的降级处理。
  static String customSearchKeyword(String raw) {
    final tokens = RegExp(
      r'\$(-?)(tagw|tag|va|circle|duration|rate|price|sell|age|lang):([^$]*)\$',
      caseSensitive: false,
    );
    final terms = <String>[];
    void add(String value) {
      final text = value.trim();
      if (text.isEmpty || terms.contains(text)) return;
      terms.add(text);
    }

    for (final match in tokens.allMatches(raw)) {
      final negated = match.group(1) == '-';
      final field = (match.group(2) ?? '').toLowerCase();
      final value = match.group(3) ?? '';
      if (negated) continue;
      if (field == 'tag' || field == 'tagw' || field == 'va' || field == 'circle') {
        add(value);
      }
    }
    final rest = raw.replaceAll(tokens, ' ').replaceAll('，', ' ');
    for (final term in rest.split(RegExp(r'[\s,]+'))) {
      add(term);
    }
    if (terms.isEmpty) return raw.trim();
    if (terms.length == 1) return terms.single;
    return jsonEncode([
      for (final term in terms) {'t': 1, 'd': term},
    ]);
  }

  /// asmr.one 的年龄标签（用作搜索关键词）。
  ///
  /// 单选仍使用一个正向标签；多选时使用排除标签，避免把多个年龄标签
  /// 拼成 AND 条件。空选和全选都表示不过滤年龄。
  static String? oneAgeTag(Object? ageFilters) {
    final filters = _normalizeAgeFilters(ageFilters);
    if (filters.isEmpty || filters.length == 3) return null;
    if (filters.length == 1) {
      return switch (filters.single) {
        0 => r'$age:general$',
        1 => r'$age:r15$',
        2 => r'$age:adult$',
        _ => null,
      };
    }
    if (filters.contains(1) && filters.contains(2)) {
      return r'$-age:adult$';
    }
    if (filters.contains(0) && filters.contains(1)) {
      return r'$-age:adult$';
    }
    if (filters.contains(0) && filters.contains(2)) {
      return r'$-age:r15$';
    }
    return null;
  }

  static Set<int> _normalizeAgeFilters(Object? value) {
    if (value is int) return {value};
    if (value is Iterable) return value.whereType<int>().toSet();
    return <int>{};
  }

  static Future<int> checkHealth(AppState app, String base) async {
    final timer = Stopwatch()..start();
    await apiHealth(base: base);
    return timer.elapsedMilliseconds;
  }

  // ---------------- 自建站能力探测 ----------------

  /// 客户端会用到的可选能力。能力名与 kikoeru-express 的
  /// `GET /api/caniuse?apiName=...` 完全一致，大小写不敏感。
  static const List<String> customCapabilityNames = [
    'waveform',
    'total_duration_order',
    'loudnorm_version_2',
    'transcode_version_2',
    'scan_log_delta',
    'playlists',
    'work_files',
  ];

  /// 拉取当前自建站支持的能力并写入 [AppState.serverCapabilities]。
  ///
  /// 旧服务器没有 `/api/caniuse`（404）时视为没有任何可选能力，界面保持
  /// 兼容路径；切换站点后 [AppState.serverEpoch] 变化，结果会被覆盖。
  static Future<void> refreshCustomCapabilities(AppState app) async {
    if (!app.customServer || app.isDlsite) {
      app.setServerCapabilities(const []);
      return;
    }
    final base = resolveBase(app).replaceFirst(RegExp(r'/+$'), '');
    final epoch = app.serverEpoch;
    final supported = <String>{};
    try {
      final json = await apiCustomCapabilities(
        base: base,
        names: customCapabilityNames,
      );
      final decoded = jsonDecode(json);
      final results = decoded is Map ? decoded['results'] : decoded;
      if (results is List) {
        for (final row in results) {
          if (row is Map && row['supported'] == true) {
            final name = row['apiName']?.toString().toLowerCase() ?? '';
            if (name.isNotEmpty) supported.add(name);
          }
        }
      }
    } catch (_) {
      // 探测失败不阻塞浏览；能力集合保持为空。
    }
    if (!app.customServer || app.serverEpoch != epoch) return;
    app.setServerCapabilities(supported);
  }

  // ---------------- 自建站播放历史 ----------------

  /// 上一次成功提交的播放状态与时间，用于限制写入频率和数据去重。
  static DateTime? _historySyncedAt;
  static String? _historySyncedPayload;
  static String? _historySyncedKey;
  static const Duration _historySyncInterval = Duration(seconds: 15);

  /// 从媒体流地址还原服务端曲目标识 `"{workId}/{seq}"`。
  ///
  /// kikoeru-express 的 `/api/media/stream/:id/:seq` 末段就是稳定的 seq，
  /// 与 `/api/tracks/:id` 节点上的 `hash` 同源。
  static String? trackHashFromUrl(String? url, int? workId) {
    final seq = _mediaStreamIndex(url);
    if (seq == null || workId == null) return null;
    return '$workId/$seq';
  }

  static Map<String, dynamic> _historyTrack(MediaNode node, int workId) {
    final slash = node.path.lastIndexOf('/');
    return {
      'hash': trackHashFromUrl(node.url, workId),
      'title': node.title,
      'subtitle': slash < 0 ? null : node.path.substring(0, slash),
      'mediaStreamUrl': node.url,
      if (node.duration > 0) 'duration': node.duration,
    };
  }

  /// 把当前播放队列与进度写回自建站（`PUT /api/histroy`）。
  ///
  /// 服务端原样保存 state，网页端据此显示「播放历史 / 继续播放」。默认最多
  /// 15 秒写一次，[force] 用于暂停、切页和生命周期结束时的最终落盘。
  static Future<void> syncPlayHistory(AppState app, {bool force = false}) async {
    if (!app.customServer || app.isDlsite) return;
    final work = app.currentWork;
    final queue = app.queue;
    if (work == null || queue.isEmpty) return;
    // 跨作品队列（服务端歌单连播）不属于任何单个作品的播放历史，跳过写入。
    for (final node in queue) {
      final owner = node.work;
      if (owner != null && owner.rj != work.rj) return;
    }
    final workId = work.apiId ?? apiIdFromRj(work.rj);
    if (workId == null) return;
    final base = resolveBase(app);
    final key = '${base.replaceFirst(RegExp(r'/+$'), '')}|$workId';
    final now = DateTime.now();
    if (!force &&
        _historySyncedKey == key &&
        _historySyncedAt != null &&
        now.difference(_historySyncedAt!) < _historySyncInterval) {
      return;
    }
    final index = app.trackIdx.clamp(0, queue.length - 1).toInt();
    final payload = jsonEncode({
      'queue': [for (final node in queue) _historyTrack(node, workId)],
      'index': index,
      'seconds': app.resumePosition,
    });
    if (_historySyncedKey == key && _historySyncedPayload == payload) return;
    final epoch = app.serverEpoch;
    final loginEpoch = app.loginEpoch;
    _historySyncedKey = key;
    _historySyncedAt = now;
    _historySyncedPayload = payload;
    try {
      await apiPutCustomHistory(
        base: base,
        workId: BigInt.from(workId),
        state: payload,
      );
    } catch (_) {
      // 服务器未启用认证以外的原因（离线、旧版本）都不影响本地播放。
      if (app.serverEpoch == epoch && app.loginEpoch == loginEpoch) {
        _historySyncedPayload = null;
        _historySyncedAt = null;
      }
    }
  }

  /// 删除该作品在自建站上的播放历史（`DELETE /api/histroy`）。
  static Future<void> deletePlayHistory(AppState app, int workId) async {
    if (!app.customServer || app.isDlsite) return;
    final base = resolveBase(app);
    if (_historySyncedKey?.endsWith('|$workId') ?? false) {
      _historySyncedKey = null;
      _historySyncedPayload = null;
      _historySyncedAt = null;
    }
    try {
      await apiDeleteCustomHistory(base: base, workId: BigInt.from(workId));
    } catch (_) {
      // 删除失败不影响本地历史。
    }
  }

  /// 作品详情里缓存的播放历史（来自 `GET /api/work/:id` 的 `state` 字段）。
  static final Map<String, Map<String, dynamic>?> _workPlaybackStates = {};

  static String _playbackStateKey(AppState app, int workId) =>
      '${resolveBase(app).replaceFirst(RegExp(r'/+$'), '')}|$workId';

  static void _rememberPlaybackState(
    AppState app,
    int workId,
    Map<String, dynamic> json,
  ) {
    if (!app.customServer || app.isDlsite) return;
    if (!json.containsKey('state')) return;
    final state = json['state'];
    final key = _playbackStateKey(app, workId);
    if (state is Map && state.isNotEmpty) {
      _workPlaybackStates.remove(key);
      _workPlaybackStates[key] = Map<String, dynamic>.from(state);
      if (_workPlaybackStates.length > 32) {
        _workPlaybackStates.remove(_workPlaybackStates.keys.first);
      }
    } else {
      _workPlaybackStates.remove(key);
    }
  }

  /// 读取缓存的播放进度；没有有效进度时返回 null。
  ///
  /// `index` 是当时队列中的曲目下标，`seconds` 是播放秒数，`hashes` 是
  /// 保存队列中每首曲目的 `{workId}/{seq}` 标识，用于在本地重新构建的
  /// 队列里按曲目标识定位，避免曲目顺序不同导致恢复到别的音轨。
  static ({int index, int seconds, int count, List<String?> hashes})?
  workPlaybackState(AppState app, int workId) {
    if (!app.customServer || app.isDlsite) return null;
    final state = _workPlaybackStates[_playbackStateKey(app, workId)];
    if (state == null) return null;
    final seconds = (state['seconds'] as num?)?.toDouble() ?? 0;
    final index = (state['index'] as num?)?.toInt() ?? 0;
    final queue = state['queue'];
    final count = queue is List ? queue.length : 0;
    if (count == 0 || seconds < 1) return null;
    final hashes = <String?>[
      for (final entry in queue is List ? queue : const [])
        entry is Map ? entry['hash']?.toString() : null,
    ];
    return (
      index: index,
      seconds: seconds.round(),
      count: count,
      hashes: hashes,
    );
  }

  /// one 站已弃用但仍保留的系统歌单：接口返回的内部名映射为中文显示名。
  static String? _systemPlaylistDisplayName(String value) {
    switch (value.trim().toUpperCase()) {
      case '__SYS_PLAYLIST_LIKED':
        return appL10n.liked;
      case '__SYS_PLAYLIST_MARKED':
        return appL10n.mark;
    }
    return null;
  }

  /// 歌单列表（需登录）
  static Future<List<PlaylistInfo>> fetchPlaylists(AppState app) async {
    if (app.dlsiteSession case final session?) {
      return session.playlists(_dlsiteHiddenLabel);
    }
    final base = resolveBase(app);
    // 自建站（kikoeru-express / Number178）：/api/playlists 是原生路由，
    // 直接请求可以省掉 one 站 RPC 路由的 404 探测。
    final json = app.customServer
        ? await apiGetCustomPlaylists(base: base)
        : await apiGetPlaylists(base: base);
    final data = jsonDecode(json) as Map<String, dynamic>;
    final list = (data['playlists'] as List?) ?? const [];
    return list
        .map((e) => _mapPlaylist(e as Map<String, dynamic>, app, base))
        .where((p) => p.id.isNotEmpty)
        .toList();
  }

  /// 歌单详情（GET /api/playlist/get-playlist-metadata）。
  static Future<PlaylistInfo> fetchPlaylistMetadata(
    AppState app,
    String id,
  ) async {
    if (app.dlsiteSession case final session?) {
      return (await session.playlists(
        _dlsiteHiddenLabel,
      )).firstWhere((list) => list.id == id);
    }
    final base = resolveBase(app);
    final json = app.customServer
        ? await apiGetCustomPlaylist(base: base, id: id)
        : await apiGetPlaylistMetadata(base: base, id: id);
    final decoded = jsonDecode(json);
    if (decoded is! Map) {
      throw FormatException(
        appL10n.apiServiceFetchPlaylistMetadataFormatException,
      );
    }
    final rawMap = decoded['playlist'] is Map
        ? Map<String, dynamic>.from(decoded['playlist'] as Map)
        : Map<String, dynamic>.from(decoded);
    return _mapPlaylist(rawMap, app, base);
  }

  static PlaylistInfo _mapPlaylist(
    Map<String, dynamic> m,
    AppState app,
    String base,
  ) {
    final id = m['id']?.toString() ?? '';
    final rawName = m['name'] as String? ?? '';
    final systemName =
        _systemPlaylistDisplayName(rawName) ?? _systemPlaylistDisplayName(id);
    final type = m['type']?.toString().toLowerCase() ?? '';
    final userName = (m['user_name'] ?? m['userName'] ?? '').toString();
    final isSystem = systemName != null;
    // 自建站没有“别人的歌单/收藏别人的歌单”概念：列表返回的都是当前账号的。
    final isOwned =
        isSystem ||
        app.customServer ||
        (userName.isNotEmpty && userName == _reviewUserName(app));
    final coverWorkId = m['coverWorkId'] ?? m['cover_work_id'];
    final coverUrl =
        _customPlaylistCoverUrl(m, base) ??
        _playlistCoverUrl(m['mainCoverUrl'] as String?, base) ??
        (coverWorkId != null
            ? '${base.replaceFirst(RegExp(r'/+$'), '')}/api/cover/$coverWorkId'
            : null);
    return PlaylistInfo(
      id: id,
      name:
          systemName ??
          (rawName.isEmpty ? appL10n.apiServiceMapPlaylistName : rawName),
      worksCount:
          (m['works_count'] as num?)?.toInt() ??
          (m['workCount'] as num?)?.toInt() ??
          (m['worksCount'] as num?)?.toInt() ??
          0,
      coverUrl: coverUrl,
      isSystemLiked:
          m['is_sys'] == true ||
          m['isSystem'] == true ||
          m['is_system'] == true ||
          type == 'liked' ||
          systemName == appL10n.liked,
      description: (m['description'] as String? ?? '').trim(),
      userName: userName,
      privacy: (m['privacy'] as num?)?.toInt() ?? 0,
      playbackCount: (m['playback_count'] as num?)?.toInt() ?? 0,
      locale: m['locale'] as String? ?? '',
      createdAt: (m['created_at'] ?? m['createdAt'])?.toString() ?? '',
      updatedAt: (m['updated_at'] ?? m['updatedAt'])?.toString() ?? '',
      isSystem: isSystem,
      isOwned: isOwned,
    );
  }

  /// 自建站歌单封面：`coverType == 'custom'` 时读取 /api/playlists/:id/cover，
  /// `coverVersion` 是服务端封面文件名，用作缓存区分。
  static String? _customPlaylistCoverUrl(Map<String, dynamic> m, String base) {
    if (m['coverType'] != 'custom') return null;
    final id = m['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final version = m['coverVersion']?.toString() ?? '';
    final root = base.replaceFirst(RegExp(r'/+$'), '');
    return version.isEmpty
        ? '$root/api/playlists/$id/cover'
        : '$root/api/playlists/$id/cover?v=${Uri.encodeComponent(version)}';
  }

  static String? _playlistCoverUrl(String? raw, String base) {
    if (raw == null || raw.isEmpty || raw.contains('no-image')) return null;
    final uri = Uri.tryParse(raw);
    if (uri != null && uri.hasScheme) return raw;
    return '${base.replaceFirst(RegExp(r'/+$'), '')}/'
        '${raw.replaceFirst(RegExp(r'^/+'), '')}';
  }

  /// 0=私有，1=链接共享，2=公开。
  static Map<int, String> get playlistPrivacyLabels => <int, String>{
    0: appL10n.privatePlaylist,
    1: appL10n.sharedByLink,
    2: appL10n.publicPlaylist,
  };

  static String playlistPrivacyLabel(int privacy) =>
      playlistPrivacyLabels[privacy] ?? appL10n.privatePlaylist;

  /// 歌单分享链接：自建站指向该站自己的 `/playlist/:id` 页面，one 站使用官方地址。
  static String playlistShareLink(AppState app, String id) {
    final root = resolveBase(app).replaceFirst(RegExp(r'/+$'), '');
    if (app.customServer && !app.isDlsite) {
      return '$root/playlist/${Uri.encodeComponent(id)}';
    }
    return 'https://www.asmr.one/playlist/$id';
  }

  /// 新建歌单（POST /api/playlist/create-playlist）。
  static Future<void> createPlaylist(
    AppState app, {
    required String name,
    String description = '',
    int privacy = 0,
  }) async {
    if (app.dlsiteSession case final session?) {
      await session.createList(name);
      return;
    }
    final base = resolveBase(app);
    if (app.customServer) {
      await apiCreateCustomPlaylist(
        base: base,
        name: name,
        description: description,
      );
      return;
    }
    await apiCreatePlaylist(
      base: base,
      name: name,
      description: description,
      privacy: privacy,
    );
  }

  /// 修改歌单信息（POST /api/playlist/edit-playlist-metadata）。
  static Future<void> editPlaylist(
    AppState app, {
    required String id,
    required String name,
    String description = '',
    int privacy = 0,
  }) async {
    if (app.dlsiteSession case final session?) {
      return session.renameList(id, name);
    }
    final base = resolveBase(app);
    if (app.customServer) {
      await apiEditCustomPlaylist(
        base: base,
        id: id,
        name: name,
        description: description,
      );
      return;
    }
    await apiEditPlaylistMetadata(
      base: base,
      id: id,
      name: name,
      privacy: privacy,
      description: description,
    );
  }

  /// 删除自己的歌单（POST /api/playlist/delete-playlist）。
  static Future<void> deletePlaylist(AppState app, String id) async {
    if (app.dlsiteSession case final session?) return session.deleteList(id);
    final base = resolveBase(app);
    if (app.customServer) {
      await apiDeleteCustomPlaylist(base: base, id: id);
      return;
    }
    await apiDeletePlaylist(base: base, id: id);
  }

  /// 取消收藏导入的歌单（POST /api/playlist/remove-like-playlist）。
  static Future<void> removeLikedPlaylist(AppState app, String id) async {
    await apiRemoveLikePlaylist(base: resolveBase(app), id: id);
  }

  /// 向歌单添加作品（传入 RJ 号）。
  static Future<void> addWorksToPlaylist(
    AppState app,
    String id,
    List<String> rjs,
  ) async {
    if (app.dlsiteSession case final session?) {
      return session.changeList(id, rjs, add: true);
    }
    final base = resolveBase(app);
    if (app.customServer) {
      await apiAddCustomPlaylistWorks(
        base: base,
        playlistId: id,
        workIds: rjs,
      );
      return;
    }
    await apiPlaylistAddWorks(base: base, playlistId: id, workIds: rjs);
  }

  /// 从歌单移除作品（one 站接口接收作品数字 id）。
  static Future<void> removeWorksFromPlaylist(
    AppState app,
    String id,
    List<String> workIds,
  ) async {
    if (app.dlsiteSession case final session?) {
      await session.changeList(id, workIds, add: false);
      if (id == DlsitePlaySession.hiddenList &&
          identical(app.dlsiteSession, session)) {
        app.refreshDlsiteWorks();
      }
      return;
    }
    final base = resolveBase(app);
    if (app.customServer) {
      await apiRemoveCustomPlaylistWorks(
        base: base,
        playlistId: id,
        workIds: workIds,
      );
      return;
    }
    await apiPlaylistRemoveWorks(base: base, playlistId: id, workIds: workIds);
  }

  /// 从分享链接或纯 ID 中解析歌单 ID。
  ///
  /// 支持 `https://www.asmr.one/playlist/{id}`、
  /// `https://www.asmr.one/playlist?id={id}` 以及直接粘贴 ID。
  static String? playlistIdFromLink(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
    if (uri != null) {
      final queryId = uri.queryParameters['id']?.trim();
      if (queryId != null && queryId.isNotEmpty) return queryId;
      final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      final index = segments.indexOf('playlist');
      if (index >= 0 && index + 1 < segments.length) {
        final id = Uri.decodeComponent(segments[index + 1]).trim();
        if (id.isNotEmpty) return id;
      }
    }
    // 不是链接时按原始 ID 处理（UUID 不含路径分隔符）。
    if (!text.contains('/') && !text.contains('?') && !text.contains(' ')) {
      return text;
    }
    return null;
  }

  /// 收藏/导入别人的歌单（POST /api/playlist/like-playlist）。
  static Future<void> importPlaylist(AppState app, String id) async {
    await apiLikePlaylist(base: resolveBase(app), id: id);
  }

  /// 歌单作品（需登录），结构与作品列表一致
  static Future<WorksPage> fetchPlaylistWorks(
    AppState app,
    String id, {
    int page = 1,
    int perPage = 20,
  }) async {
    if (app.dlsiteSession case final session?) {
      return _dlsiteWorksPage(
        app,
        session,
        page: page,
        perPage: perPage,
        listId: id,
      );
    }
    final base = resolveBase(app);
    if (app.customServer) {
      // 自建站 REST 一次返回歌单全部作品，分页信息由 Rust 侧补齐。
      final json = await apiGetCustomPlaylist(base: base, id: id);
      return parseWorks(json, base: base, perPage: perPage);
    }
    final json = await apiGetPlaylistWorks(
      base: base,
      id: id,
      page: page,
      perPage: perPage,
    );
    return parseWorks(json, base: base, perPage: perPage);
  }

  /// Read whether [work] belongs to each supplied owned server playlist.
  /// Missing result keys mean that lookup failed or the list was unavailable.
  static Future<Map<String, bool>> fetchWorkPlaylistMembership(
    AppState app,
    Work work,
    List<PlaylistInfo> playlists,
  ) async {
    // Capture the active source before any await. A later account/server switch
    // must not redirect requests that are already in flight.
    final session = app.dlsiteSession;
    if (session != null) {
      return session.workPlaylistMembership(work.rj, playlists);
    }
    if (app.isDlsite) return const {};
    final base = resolveBase(app);
    final serverEpoch = app.serverEpoch;
    final loginEpoch = app.loginEpoch;
    final candidates = playlists
        .where(
          (playlist) =>
              playlist.id.isNotEmpty &&
              playlist.isOwned &&
              !playlist.isSystem &&
              playlist.id != DlsitePlaySession.hiddenList &&
              playlist.id != DlsitePlaySession.favoritesList,
        )
        .toList();
    if (candidates.isEmpty) return const {};

    final targetId = work.apiId ?? apiIdFromRj(work.rj);
    // 自建站 /api/playlists?workId= 一次返回全部歌单的 containsWork，
    // 不必逐页拉取每个歌单的作品（作品多时是 N×页数 次请求）。
    if (app.customServer && targetId != null) {
      try {
        final json = await apiGetCustomPlaylistsForWork(
          base: base,
          workId: BigInt.from(targetId),
        );
        if (app.serverEpoch != serverEpoch || app.loginEpoch != loginEpoch) {
          return const {};
        }
        final data = jsonDecode(json) as Map<String, dynamic>;
        final list = (data['playlists'] as List?) ?? const [];
        final wanted = {for (final playlist in candidates) playlist.id};
        final result = <String, bool>{};
        var sawFlag = false;
        for (final raw in list.whereType<Map>()) {
          final id = raw['id']?.toString() ?? '';
          if (!wanted.contains(id)) continue;
          final flag = raw['containsWork'];
          if (flag is bool) {
            result[id] = flag;
            sawFlag = true;
          } else if (flag != null) {
            result[id] = flag != 0 && flag != '0';
            sawFlag = true;
          }
        }
        // 没有任何 containsWork 字段说明服务器忽略了 workId 查询，
        // 继续走逐页比对，避免把歌单成员状态误判成未知。
        if (sawFlag) return result;
      } catch (_) {
        // 旧版自建站没有 workId 查询：退回下面的逐页比对。
      }
    }
    final targetRj = work.rj.trim().toUpperCase();
    final result = <String, bool>{};
    var nextIndex = 0;
    Future<void> worker() async {
      while (nextIndex < candidates.length) {
        final playlist = candidates[nextIndex++];
        try {
          const perPage = 50;
          final seenWorks = <String>{};
          for (var page = 1; ; page++) {
            if (app.serverEpoch != serverEpoch ||
                app.loginEpoch != loginEpoch) {
              return;
            }
            final json = await apiGetPlaylistWorks(
              base: base,
              id: playlist.id,
              page: page,
              perPage: perPage,
            );
            final data = jsonDecode(json) as Map<String, dynamic>;
            final rawWorks = data['works'] as List;
            var newWorks = 0;
            var found = false;
            for (final raw in rawWorks.cast<Map>()) {
              final rj = (raw['source_id'] as String?)?.trim().toUpperCase();
              final id =
                  int.tryParse(raw['id']?.toString() ?? '') ??
                  (rj == null ? null : apiIdFromRj(rj));
              final identity = id?.toString() ?? rj;
              if (identity == null || identity.isEmpty) {
                throw const FormatException('Playlist work has no identity.');
              }
              if (seenWorks.add(identity)) newWorks++;
              if ((targetId != null && id == targetId) || rj == targetRj) {
                found = true;
                break;
              }
            }
            final pagination = _workPagination(data, rawWorks.length, perPage);
            if (pagination.page != page || pagination.pageSize <= 0) {
              throw const FormatException('Invalid playlist pagination.');
            }
            if (found || !pagination.hasMore) {
              result[playlist.id] = found;
              break;
            }
            if (newWorks == 0) {
              throw const FormatException(
                'Playlist pagination made no progress.',
              );
            }
          }
        } catch (_) {
          // Preserve unknown for this list; membership checks are best effort.
        }
      }
    }

    await Future.wait(
      List.generate(min(4, candidates.length), (_) => worker()),
    );
    return result;
  }

  /// 我的评价/收藏列表（GET /api/review，需登录）
  static Future<WorksPage> fetchMyReviews(
    AppState app, {
    int page = 1,
    int perPage = 20,
    String order = 'updated_at',
    String sort = 'desc',
    String? filter,
  }) async {
    if (app.dlsiteSession case final session?) {
      return _dlsiteWorksPage(
        app,
        session,
        page: page,
        perPage: perPage,
        listId: DlsitePlaySession.favoritesList,
      );
    }
    final json = await apiGetMyReviews(
      base: resolveBase(app),
      page: page,
      perPage: perPage,
      order: order,
      sort: sort,
      filter: filter,
    );
    return parseWorks(json, base: resolveBase(app), perPage: perPage);
  }

  static String _reviewUserName(AppState app) {
    if (app.customServer && app.customSites.isNotEmpty) {
      return app.customSites[app.customServerIdx].user;
    }
    return app.asmrUser;
  }

  /// 系统「收藏」实际是我的评价中的无评分 listening 评价。
  static Future<bool> toggleFavorite(AppState app, Work w) async {
    if (app.dlsiteSession case final session?) {
      final added = await session.toggleFavorite(w.rj);
      if (identical(app.dlsiteSession, session)) {
        if (added) {
          app.addFavorite(w);
        } else {
          app.removeFavorite(w);
        }
      }
      return added;
    }
    final id = w.apiId;
    if (id == null) {
      throw Exception(appL10n.apiServiceToggleFavoriteException);
    }
    final fav = app.isFavorited(w);
    if (fav) {
      if (app.customServer) {
        // 自建站的「收藏」就是无评分的 listening 进度；取消收藏只清进度，
        // 不能DELETE 整条评价，否则用户已写的评分和评论会一起丢失。
        await apiClearReviewProgress(
          base: resolveBase(app),
          workId: BigInt.from(id),
        );
      } else {
        await apiDeleteFavoriteReview(
          base: resolveBase(app),
          workId: BigInt.from(id),
        );
      }
      app.removeFavorite(w);
    } else {
      await apiCreateFavoriteReview(
        base: resolveBase(app),
        userName: _reviewUserName(app),
        workId: BigInt.from(id),
      );
      app.addFavorite(w);
    }
    return !fav;
  }

  static Future<String> login(
    AppState app,
    String base,
    String name,
    String password,
  ) async {
    final token = await apiLogin(
      base: base,
      name: name,
      password: password,
    );
    // 登录成功后 token 才可用；若登录的是当前启用中的自建站，补一次能力探测，
    // 避免首次无凭据探测失败后排序等功能要等重启才出现。
    if (app.customServer &&
        !app.isDlsite &&
        resolveBase(app).replaceFirst(RegExp(r'/+$'), '') ==
            base.replaceFirst(RegExp(r'/+$'), '')) {
      unawaited(refreshCustomCapabilities(app));
    }
    return token;
  }

  static String? tokenFor(AppState app, String base) => getToken(base: base);

  static String get _dlsiteHiddenLabel {
    final locale = AppLanguage.resolvedLocale;
    return switch (locale.languageCode) {
      'zh' => locale.scriptCode == 'Hant' ? '不顯示的作品列表' : '不显示的作品列表',
      'ja' => '非表示作品リスト',
      'ru' => 'Скрытые произведения',
      _ => 'Hidden works',
    };
  }

  static Future<WorksPage> _dlsiteWorksPage(
    AppState app,
    DlsitePlaySession session, {
    required int page,
    required int perPage,
    String? listId,
    String query = '',
    int? randomSeed,
  }) async {
    final works = await session.works(
      listId: listId,
      query: query,
      order: app.sort,
      ascending: app.orderAsc,
      seed: randomSeed ?? app.randomSeed ?? 0,
      ages: listId == null && app.hasAgeFilter ? app.ageFilters : const {},
      sfw: app.sfwMode,
    );
    final start = (page - 1) * perPage;
    final end = min(start + perPage, works.length);
    return WorksPage(
      works: start < end ? works.sublist(start, end) : const [],
      page: page,
      pageSize: perPage,
      totalCount: works.length,
      hasMore: end < works.length,
    );
  }

  static Future<String> resolveMediaUrl(AppState app, String url) =>
      _resolveDlsiteMedia(app.savedDlsiteSession, url);

  static Future<String> resolveActiveMediaUrl(String url) =>
      _resolveDlsiteMedia(DlsitePlaySession.active, url);

  static Future<String> _resolveDlsiteMedia(
    DlsitePlaySession? session,
    String url,
  ) async {
    if (!url.startsWith('${DlsitePlaySession.mediaScheme}:')) return url;
    if (session == null) {
      throw const DlsitePlayException(
        'Sign in to DLsite Play to play this audio.',
      );
    }
    return session.resolveMedia(url);
  }

  static Future<List<LyricLine>> fetchLrc(
    AppState app,
    Work w, {
    String? trackTitle,
    String? trackPath,
    String? trackUrl,
    LyricCandidate? pick,
  }) async {
    final apiId = w.apiId;
    if (apiId == null) return const [];
    final canUseServerMatch = app.customServer && pick == null;
    List<MediaNode> nodes;
    try {
      nodes = await fetchTracks(app, apiId);
    } catch (_) {
      if (!canUseServerMatch) rethrow;
      final fallback = await _fetchCustomServerLyrics(
        app,
        workId: apiId,
        trackUrl: trackUrl,
      );
      if (fallback != null) return fallback;
      rethrow;
    }
    final candidates = _findLyricCandidates(nodes);
    // 指定候选（在线歌词选择）
    if (pick != null) {
      _LyricCandidate? match;
      for (final c in candidates) {
        if (c.url != null && c.url == pick.url) {
          match = c;
          break;
        }
      }
      if (match != null) return _loadLyricCandidate(match);
      return const [];
    }
    // TXT 仅能由用户手动选择，避免将作品说明等普通文本误判为歌词。
    final automaticCandidates = candidates
        .where((candidate) => !_isPlainTextLyric(candidate.title))
        .toList();
    final language = AppLanguage.systemTranslationTag;
    final matched = _trackMatchedLyrics(
      automaticCandidates,
      trackTitle: trackTitle,
      trackPath: trackPath,
      language: language,
    );
    // 多个歌词文件时不回退到其它曲目歌词；唯一歌词仍可作为整部作品通用歌词。
    final selected = matched.isNotEmpty
        ? matched
        : (automaticCandidates.length == 1
              ? automaticCandidates
              : const <_LyricCandidate>[]);
    final otherLanguages = <_LyricCandidate>[];
    for (final c in selected) {
      if (canUseServerMatch && _onlineLyricLanguagePriority(c, language) == 0) {
        otherLanguages.add(c);
        continue;
      }
      final lrc = await _loadLyricCandidate(c);
      if (lrc.isNotEmpty) return lrc;
    }
    if (canUseServerMatch) {
      final fallback = await _fetchCustomServerLyrics(
        app,
        workId: apiId,
        trackUrl: trackUrl,
      );
      if (fallback != null && fallback.isNotEmpty) return fallback;
      for (final c in otherLanguages) {
        final lrc = await _loadLyricCandidate(c);
        if (lrc.isNotEmpty) return lrc;
      }
    }
    return const [];
  }

  /// 歌词候选列表（供「选择在线歌词」使用，已按分数排序）
  static Future<List<LyricCandidate>> lyricCandidates(
    AppState app,
    Work w, {
    String? trackTitle,
    String? trackPath,
  }) async {
    final apiId = w.apiId;
    if (apiId == null) return const [];
    final nodes = await fetchTracks(app, apiId);
    final candidates = _findLyricCandidates(nodes);
    _sortLyricCandidates(
      candidates,
      trackTitle: trackTitle,
      trackPath: trackPath,
      language: AppLanguage.systemTranslationTag,
    );
    return candidates
        .map(
          (c) => LyricCandidate(
            title: c.title,
            path: c.path,
            url: c.url,
            score: c.score,
          ),
        )
        .toList();
  }

  static Future<List<LyricLine>> _loadLyricCandidate(_LyricCandidate c) async {
    final url = c.url;
    if (url == null) return const [];
    try {
      final bytes = await apiGetBytes(url: url);
      final decoded = apiDecodeText(bytes: bytes, encoding: '');
      return parseLyrics(decoded.text);
    } catch (_) {
      return const [];
    }
  }

  /// 自建站可根据媒体流索引在服务端完成歌词匹配，能正确处理音频与歌词
  /// 位于不同目录、或文件名不完全相同的作品。null 表示接口不可用，交由旧规则兜底。
  static Future<List<LyricLine>?> _fetchCustomServerLyrics(
    AppState app, {
    required int workId,
    required String? trackUrl,
  }) async {
    final index = _mediaStreamIndex(trackUrl);
    if (index == null) return null;
    try {
      final base = resolveBase(app).replaceFirst(RegExp(r'/+$'), '');
      final bytes = await apiGetBytes(
        url: '$base/api/media/check-lrc/$workId/$index',
      );
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Map || json['result'] != true) return const [];
      final rows = json['lrc'];
      if (rows is! List) return const [];
      return _sortedLyrics(
        rows
            .whereType<Map>()
            .map((row) {
              final time = (row['time'] as num?)?.toInt() ?? 0;
              final text = row['text']?.toString().trim() ?? '';
              return LyricLine(time, text, text);
            })
            .where((line) => line.jp.isNotEmpty)
            .toList(),
      );
    } catch (_) {
      return null;
    }
  }

  static int? _mediaStreamIndex(String? url) {
    final uri = url == null ? null : Uri.tryParse(url);
    final segments = uri?.pathSegments;
    if (segments == null || segments.length < 2) return null;
    final mediaSegment = segments.indexOf('media');
    if (mediaSegment < 0 || mediaSegment + 3 >= segments.length) return null;
    if (segments[mediaSegment + 1] != 'stream') return null;
    return int.tryParse(segments.last);
  }

  /// Metadata-only check using the same track matching rules as playback.
  /// Build candidates once per work; never download audio or lyric contents.
  static Set<String> tracksWithLyrics(
    List<MediaNode> nodes,
    List<MediaNode> tracks,
  ) {
    final candidates = _findLyricCandidates(
      nodes,
    ).where((candidate) => !_isPlainTextLyric(candidate.title)).toList();
    return {
      for (final track in tracks)
        if (_trackMatchedLyrics(
          candidates,
          trackTitle: track.title,
          trackPath: track.path,
        ).isNotEmpty)
          track.path,
    };
  }

  /// 歌词候选：收集歌词/字幕文件并按中文优先打分
  static List<_LyricCandidate> _findLyricCandidates(
    List<MediaNode> nodes, [
    String folder = '',
  ]) {
    final out = <_LyricCandidate>[];
    for (final n in nodes) {
      final path = folder.isEmpty ? n.title : '$folder/${n.title}';
      if (n.isDir) {
        out.addAll(_findLyricCandidates(n.children, path));
        continue;
      }
      final lower = n.title.toLowerCase();
      if (!const {
        '.lrc',
        '.txt',
        '.vtt',
        '.srt',
        '.ass',
        '.ssa',
      }.any(lower.endsWith)) {
        continue;
      }
      final pathLower = path.toLowerCase();
      var score = 0;
      // 文件夹带歌词/字幕含义
      if (pathLower.contains('lyric') ||
          pathLower.contains('lrc') ||
          path.contains('歌词') ||
          path.contains('字幕') ||
          path.contains('台本') ||
          pathLower.contains('subtitle')) {
        score += 10;
      }
      // 中文优先：简/繁/zh/sc/tc 等字样（文件或文件夹名）
      for (final h in _zhLyricHints) {
        if (_pathHas(pathLower, h)) {
          score += 100;
          break;
        }
      }
      // 非中文（日/英/韩等）降权
      for (final h in _otherLangHints) {
        if (_pathHas(pathLower, h)) {
          score -= 60;
          break;
        }
      }
      out.add(
        _LyricCandidate(title: n.title, path: path, url: n.url, score: score),
      );
    }
    return out;
  }

  static const _zhLyricHints = [
    '简体',
    '繁体',
    '简中',
    '繁中',
    '中文',
    '中字',
    '汉化',
    '汉',
    '简',
    '繁',
    'zh',
    'sc',
    'tc',
  ];
  static const _otherLangHints = [
    '日本語',
    '日语',
    '日文',
    '日',
    'jp',
    'ja',
    '英语',
    '英文',
    'en',
    'eng',
    'english',
    '韓国',
    '韩语',
    '한국어',
    'ko',
    'kr',
  ];

  static const _lyricExtensions = {
    '.lrc',
    '.txt',
    '.vtt',
    '.srt',
    '.ass',
    '.ssa',
  };
  static const _audioExtensions = {
    '.mp3',
    '.flac',
    '.wav',
    '.ogg',
    '.opus',
    '.m4a',
    '.aac',
    '.wma',
    '.webm',
  };

  /// 歌词格式优先级：LRC > SRT > VTT > ASS/SSA > TXT。
  /// TXT 仅供用户手动选择歌词时使用。
  static int lyricFormatPriority(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.lrc')) return 5;
    if (lower.endsWith('.srt')) return 4;
    if (lower.endsWith('.vtt')) return 3;
    if (lower.endsWith('.ass') || lower.endsWith('.ssa')) return 2;
    if (lower.endsWith('.txt')) return 1;
    return 0;
  }

  static bool _isPlainTextLyric(String name) =>
      name.toLowerCase().endsWith('.txt');

  /// 拉丁语种码按整词匹配，避免误伤（如 en 不匹配 special/English 以外的单词）
  static bool _pathHas(String s, String hint) {
    if (RegExp(r'^[a-z][a-z0-9-]*$').hasMatch(hint)) {
      return RegExp(
        '(?<![a-z0-9])${RegExp.escape(hint)}(?![a-z0-9])',
      ).hasMatch(s);
    }
    return s.contains(hint);
  }

  /// 用于音轨和歌词文件名配对的标准化名称。
  ///
  /// 只移除末尾的语言标记，避免把 `track.zh.srt`、`track-zh.srt`
  /// 等中文字幕当成不同曲目，同时不影响文件名中间的普通文字。
  static String lyricMatchKey(String name) {
    var stem = name.trim().toLowerCase();
    for (var i = 0; i < 3; i++) {
      final before = stem;
      stem = _stripKnownExtension(stem, _lyricExtensions);
      stem = _stripLanguageSuffix(stem);
      // 某些字幕会以 `track.mp3.vtt` 或 `track.mp3.zh.vtt` 命名；
      // 去掉字幕扩展名和语言后，还要继续去掉嵌套的音频扩展名。
      stem = _stripKnownExtension(stem, _audioExtensions);
      stem = _stripLanguageSuffix(stem);
      if (stem == before) break;
    }
    return stem.trim();
  }

  /// 返回两个媒体/歌词文件名的标题匹配分数。
  ///
  /// 先保留完整标准化名称的精确匹配；不相等时，再从分隔符外的连续片段
  /// 中寻找双方共有的标题。这样 `01-标题-NOSE`、`标题-SE_HIGH` 和
  /// `标题(seなし)` 可以归到同一标题，而不会把某一侧各自最长的附加标记
  /// 当作曲名。纯数字片段仍由 [lyricTrackOrdinal] 单独兜底。
  static int lyricMatchScore(String trackName, String lyricName) {
    final trackKey = lyricMatchKey(trackName);
    final lyricKey = lyricMatchKey(lyricName);
    if (trackKey.isEmpty || lyricKey.isEmpty) return 0;
    // 足够大的固定值，保证完整名精确匹配永远优于片段匹配。
    if (trackKey == lyricKey) return 100000;

    final trackSpans = _lyricTitleSpans(trackKey);
    final lyricSpans = _lyricTitleSpans(lyricKey);
    var best = 0;
    for (final entry in trackSpans.entries) {
      final other = lyricSpans[entry.key];
      if (other == null) continue;
      // 相同片段的权重通常相等；取较小值使将来调整标准化规则时仍保守。
      final score = entry.value < other ? entry.value : other;
      if (score > best) best = score;
    }
    // 片段命中也要先于格式、语言等候选排序；权重仅用于同级标题比较。
    return best == 0 ? 0 : 1000 + best;
  }

  /// 文件名按常见分隔符拆开后生成所有连续标题片段。
  ///
  /// 括号内通常是 `seなし`、语言、版本等注释，因此不参与主标题匹配；只有
  /// 文件名没有任何括号外内容时才退回使用其中的文字，避免完全无法匹配。
  static Map<String, int> _lyricTitleSpans(String name) {
    final primary = _splitLyricTitleParts(name, includeAnnotations: false);
    final parts = primary.isNotEmpty
        ? primary
        : _splitLyricTitleParts(name, includeAnnotations: true);
    final spans = <String, int>{};
    for (var start = 0; start < parts.length; start++) {
      var joined = '';
      for (var end = start; end < parts.length; end++) {
        joined += parts[end];
        if (!_hasNonNumericTitleContent(joined)) continue;
        final weight = _lyricTitleWeight(joined);
        final previous = spans[joined];
        if (previous == null || weight > previous) spans[joined] = weight;
      }
    }
    return spans;
  }

  static List<String> _splitLyricTitleParts(
    String name, {
    required bool includeAnnotations,
  }) {
    const openBrackets = '([{（［【';
    const closeBrackets = ')]}）］】';
    const separators = '-_./\\·・,，、:：;；|｜~～—–−';
    final parts = <String>[];
    final current = StringBuffer();
    var bracketDepth = 0;

    void flush() {
      final part = current.toString().trim();
      current.clear();
      if (part.isNotEmpty) parts.add(part);
    }

    for (final rune in name.runes) {
      final char = String.fromCharCode(rune);
      if (openBrackets.contains(char)) {
        if (bracketDepth == 0) flush();
        bracketDepth++;
        continue;
      }
      if (closeBrackets.contains(char)) {
        if (bracketDepth > 0) bracketDepth--;
        if (bracketDepth == 0) flush();
        continue;
      }
      if (bracketDepth > 0 && !includeAnnotations) continue;
      if (char.trim().isEmpty || separators.contains(char)) {
        flush();
      } else {
        current.write(char);
      }
    }
    flush();
    return parts;
  }

  static bool _hasNonNumericTitleContent(String value) => value.runes.any(
    (rune) =>
        !(rune >= 0x30 && rune <= 0x39) && !(rune >= 0xff10 && rune <= 0xff19),
  );

  static int _lyricTitleWeight(String value) {
    var weight = 0;
    for (final rune in value.runes) {
      weight += _isHanOrKana(rune) ? 2 : 1;
    }
    return weight;
  }

  static bool _isHanOrKana(int rune) =>
      (rune >= 0x3400 && rune <= 0x4dbf) || // CJK Unified Ideographs Ext. A
      (rune >= 0x4e00 && rune <= 0x9fff) || // CJK Unified Ideographs
      (rune >= 0xf900 && rune <= 0xfaff) || // CJK Compatibility Ideographs
      (rune >= 0x20000 && rune <= 0x2fa1f) || // supplementary Han blocks
      (rune >= 0x3040 && rune <= 0x309f) || // Hiragana
      (rune >= 0x30a0 && rune <= 0x30ff) || // Katakana
      (rune >= 0x31f0 && rune <= 0x31ff) || // Katakana Phonetic Extensions
      (rune >= 0xff66 && rune <= 0xff9d); // Half-width Katakana

  static String _stripKnownExtension(String value, Set<String> extensions) {
    final dot = value.lastIndexOf('.');
    if (dot <= 0 || !extensions.contains(value.substring(dot))) return value;
    return value.substring(0, dot).trim();
  }

  static final _languageSuffix = RegExp(
    r'(?:[.\-_\s]+|[\[(（【])'
    r'(zh(?:[-_](?:hans(?:[-_]cn)?|hant(?:[-_](?:tw|hk|mo))?|cn|sg|tw|hk|mo))?'
    r'|zho|chi|chs|cht|sc|tc|简体|繁体|简中|繁中|中文|中字|汉化'
    r'|en(?:[-_](?:us|gb|au|ca|nz))?|eng|english|英文|英语'
    r'|ja(?:[-_]jp)?|jp|jpn|日本語|日语|日文'
    r'|ru(?:[-_]ru)?|ko(?:[-_]kr)?|kr|fr|de|es|it|pt|tl)'
    r'[\])）】]?$',
  );
  static final _workFolderPrefix = RegExp(r'^(?:rj|vj|bj)\d+[-_]');

  static String _stripLanguageSuffix(String value) =>
      value.replaceFirst(_languageSuffix, '').trim();

  static String? _lyricLanguage(String stem) {
    final tag = _languageSuffix
        .firstMatch(stem)
        ?.group(1)
        ?.replaceAll('_', '-');
    return switch (tag) {
      'zh' || 'zho' || 'chi' || '中文' || '中字' || '汉化' => 'zh',
      'zh-cn' ||
      'zh-sg' ||
      'zh-hans' ||
      'zh-hans-cn' ||
      'chs' ||
      'sc' ||
      '简体' ||
      '简中' => 'zh-cn',
      'zh-tw' ||
      'zh-hk' ||
      'zh-mo' ||
      'zh-hant' ||
      'zh-hant-tw' ||
      'zh-hant-hk' ||
      'zh-hant-mo' ||
      'cht' ||
      'tc' ||
      '繁体' ||
      '繁中' => 'zh-tw',
      'eng' || 'english' || '英文' || '英语' => 'en',
      'jp' || 'jpn' || '日本語' || '日语' || '日文' => 'ja',
      'kr' => 'ko',
      'tl' => 'und',
      _ => tag?.split('-').first,
    };
  }

  static int lyricLanguagePriority(
    String name, {
    required String language,
    String? directoryLanguage,
  }) {
    final target = language.toLowerCase();
    final stem = _stripKnownExtension(
      name.trim().toLowerCase(),
      _lyricExtensions,
    );
    final directoryTag = directoryLanguage?.toLowerCase();
    final tag =
        _lyricLanguage(stem) ??
        _lyricLanguage(_stripKnownExtension(stem, _audioExtensions)) ??
        (directoryTag != null && directoryTag.startsWith('zh-')
            ? _lyricLanguage('work-$directoryTag') ?? directoryTag
            : directoryTag);
    if (tag == target && tag != 'und') return 3;
    if (tag == 'zh' && target.startsWith('zh-')) return 2;
    if (!target.contains('-') && tag?.startsWith('$target-') == true) return 2;
    return tag == null ? 1 : 0;
  }

  static int _onlineLyricLanguagePriority(
    _LyricCandidate candidate,
    String language,
  ) {
    final folders = candidate.path.toLowerCase().split('/')..removeLast();
    String? directoryLanguage;
    for (final folder in folders.reversed) {
      if (!_workFolderPrefix.hasMatch(folder)) continue;
      directoryLanguage = _lyricLanguage(folder);
      if (directoryLanguage != null) break;
    }
    return lyricLanguagePriority(
      candidate.title,
      language: language,
      directoryLanguage: directoryLanguage,
    );
  }

  static List<_LyricCandidate> _trackMatchedLyrics(
    List<_LyricCandidate> candidates, {
    required String? trackTitle,
    required String? trackPath,
    String? language,
  }) {
    if (lyricMatchKey(trackTitle ?? '').isEmpty) return const [];
    final trackFolder = _parentPath(trackPath ?? '');
    final nameScores = <_LyricCandidate, int>{
      for (final candidate in candidates)
        candidate: lyricMatchScore(trackTitle ?? '', candidate.title),
    };
    var sameName = candidates
        .where((candidate) => (nameScores[candidate] ?? 0) > 0)
        .toList();
    // 部分作品的字幕仅保留曲目编号，或附加了额外标题/语言标签，无法与
    // 完整音频名相等。仅在没有完整匹配时，以同目录前置编号兜底。
    if (sameName.isEmpty) {
      final ordinal = lyricTrackOrdinal(trackTitle ?? '');
      if (ordinal != null) {
        sameName = candidates
            .where((candidate) => lyricTrackOrdinal(candidate.title) == ordinal)
            .toList();
      }
    }
    if (language == null) return sameName;
    final languageScores = {
      for (final candidate in sameName)
        candidate: _onlineLyricLanguagePriority(candidate, language),
    };
    sameName.sort((a, b) {
      final nameScore = (nameScores[b] ?? 0).compareTo(nameScores[a] ?? 0);
      if (nameScore != 0) return nameScore;
      final languageScore = languageScores[b]!.compareTo(languageScores[a]!);
      if (languageScore != 0) return languageScore;
      final aInTrackFolder = _parentPath(a.path) == trackFolder;
      final bInTrackFolder = _parentPath(b.path) == trackFolder;
      if (aInTrackFolder != bInTrackFolder) return aInTrackFolder ? -1 : 1;
      return _compareLyricCandidates(a, b);
    });
    return sameName;
  }

  static String? lyricTrackOrdinal(String name) {
    var stem = lyricMatchKey(name);
    // 删除开头的语言/字幕标签，例如 [CHS]、(字幕)。
    stem = stem.replaceFirst(RegExp(r'^\s*(?:\[[^\]]*\]|\([^)]*\))\s*'), '');
    final match = RegExp(
      r'^(?:track|tr|第)?\s*0*(\d{1,4})(?!\d)',
      caseSensitive: false,
    ).firstMatch(stem);
    final value = int.tryParse(match?.group(1) ?? '');
    return value?.toString();
  }

  static int _compareLyricCandidates(_LyricCandidate a, _LyricCandidate b) {
    final format = lyricFormatPriority(
      b.title,
    ).compareTo(lyricFormatPriority(a.title));
    if (format != 0) return format;
    final score = b.score.compareTo(a.score);
    if (score != 0) return score;
    return a.path.toLowerCase().compareTo(b.path.toLowerCase());
  }

  static String _parentPath(String path) {
    final i = path.lastIndexOf('/');
    return i < 0 ? '' : path.substring(0, i).toLowerCase();
  }

  /// 精确匹配当前媒体文件名及目录的歌词必须排在其它候选之前。
  static void _sortLyricCandidates(
    List<_LyricCandidate> candidates, {
    required String? trackTitle,
    required String? trackPath,
    required String language,
  }) {
    final matched = _trackMatchedLyrics(
      candidates,
      trackTitle: trackTitle,
      trackPath: trackPath,
      language: language,
    );
    final matchOrder = <_LyricCandidate, int>{
      for (var i = 0; i < matched.length; i++) matched[i]: i,
    };
    candidates.sort((a, b) {
      final aOrder = matchOrder[a] ?? candidates.length;
      final bOrder = matchOrder[b] ?? candidates.length;
      if (aOrder != bOrder) return aOrder.compareTo(bOrder);
      return _compareLyricCandidates(a, b);
    });
  }

  /// Parses LRC and common subtitle formats into timestamped lyric lines.
  static List<LyricLine> parseLyrics(String text) {
    final normalized = text.replaceFirst('\uFEFF', '').replaceAll('\r\n', '\n');
    final trimmed = normalized.trimLeft();
    if (trimmed.startsWith('WEBVTT')) return _parseTimedSubtitles(normalized);
    if (RegExp(r'^\s*\[Events\]', multiLine: true).hasMatch(normalized) ||
        RegExp(r'^\s*Dialogue\s*:', multiLine: true).hasMatch(normalized)) {
      return _parseAss(normalized);
    }
    if (RegExp(
      r'^\s*(?:\d+\s*\n)?\d{1,2}:\d{2}:\d{2}[,.]\d{1,3}\s*-->',
      multiLine: true,
    ).hasMatch(normalized)) {
      return _parseTimedSubtitles(normalized);
    }
    return parseLrc(normalized);
  }

  static List<LyricLine> parseLrc(String text) {
    final lines = <LyricLine>[];
    final re = RegExp(r'\[(\d+):(\d{1,2})(?:[.:](\d{1,3}))?\]');
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final matches = re.allMatches(line).toList();
      if (matches.isEmpty) continue;
      final content = line.substring(matches.last.end).trim();
      for (final m in matches) {
        final mm = int.parse(m.group(1)!);
        final ss = int.parse(m.group(2)!);
        final timeMs = (mm * 60 + ss) * 1000 + _fractionMs(m.group(3));
        lines.add(LyricLine(timeMs, content, content));
      }
    }
    return _sortedLyrics(lines);
  }

  static List<LyricLine> _parseTimedSubtitles(String text) {
    final lines = <LyricLine>[];
    final blocks = text.replaceAll('\r\n', '\n').split(RegExp(r'\n\s*\n'));
    final timing = RegExp(
      r'^\s*(\d{1,2}:\d{2}:\d{2}[,.]\d{1,3}|\d{1,2}:\d{2}[,.]\d{1,3})\s*-->.*$',
    );
    for (final block in blocks) {
      final blockLines = block.split('\n');
      var timingIndex = -1;
      RegExpMatch? match;
      for (var i = 0; i < blockLines.length; i++) {
        final candidate = timing.firstMatch(blockLines[i]);
        if (candidate != null) {
          timingIndex = i;
          match = candidate;
          break;
        }
      }
      if (match == null) continue;
      final content = _cleanSubtitleText(
        blockLines.skip(timingIndex + 1).join('\n'),
      );
      if (content.isEmpty) continue;
      final timeMs = _parseSubtitleTimeMs(match.group(1)!);
      if (timeMs != null) lines.add(LyricLine(timeMs, content, content));
    }
    return _sortedLyrics(lines);
  }

  static List<LyricLine> _parseAss(String text) {
    final lines = <LyricLine>[];
    for (final raw in text.replaceAll('\r\n', '\n').split('\n')) {
      final line = raw.trim();
      if (!line.toLowerCase().startsWith('dialogue:')) continue;
      final fields = line.substring(line.indexOf(':') + 1).split(',');
      if (fields.length < 10) continue;
      final timeMs = _parseSubtitleTimeMs(fields[1].trim());
      if (timeMs == null) continue;
      final content = _cleanSubtitleText(fields.sublist(9).join(','));
      if (content.isNotEmpty) lines.add(LyricLine(timeMs, content, content));
    }
    return _sortedLyrics(lines);
  }

  static List<LyricLine> _sortedLyrics(List<LyricLine> lines) {
    lines.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    return lines;
  }

  static final _subtitleTimestamp = RegExp(
    r'^(?:(\d+):)?(\d+):(\d+)(?:[,.](\d+))?$',
  );

  static int? _parseSubtitleTimeMs(String value) {
    final match = _subtitleTimestamp.firstMatch(value);
    if (match == null) return null;
    final hours = int.tryParse(match.group(1) ?? '0');
    final minutes = int.tryParse(match.group(2)!);
    final seconds = int.tryParse(match.group(3)!);
    if (hours == null || minutes == null || seconds == null) return null;
    return (hours * 3600 + minutes * 60 + seconds) * 1000 +
        _fractionMs(match.group(4));
  }

  static int _fractionMs(String? digits) =>
      int.parse((digits ?? '').padRight(3, '0').substring(0, 3));

  static String _cleanSubtitleText(String value) {
    return value
        .replaceAll(r'\N', '\n')
        .replaceAll(r'\n', '\n')
        .replaceAll(RegExp(r'\{[^}]*\}'), '')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .join('\n');
  }

  static Future<List<MediaNode>> fetchTracks(
    AppState app,
    int workApiId, {
    bool forceRefresh = false,
  }) async {
    if (app.dlsiteSession case final session?) {
      return sortedMediaNodes(
        await session.tracks(workApiId, forceRefresh: forceRefresh),
      );
    }
    return fetchTracksFromBase(
      resolveBase(app),
      workApiId,
      forceRefresh: forceRefresh,
    );
  }

  static Future<List<MediaNode>> fetchTracksFromBase(
    String base,
    int workApiId, {
    bool forceRefresh = false,
  }) async {
    final key = '$base|$workApiId';
    final cached = _tracksCache[key];
    if (!forceRefresh && cached != null) return cached;
    final json = await apiGetTracks(base: base, rj: '$workApiId');
    final nodes = parseMediaNodes(jsonDecode(json), base: base);
    if (_tracksCache.length >= 10) _tracksCache.remove(_tracksCache.keys.first);
    _tracksCache[key] = nodes;
    return nodes;
  }

  static final Map<String, List<MediaNode>> _tracksCache = {};
  static void invalidateTracks(String base, int id) =>
      _tracksCache.remove('$base|$id');

  /// 将 asmr.one 与 kikoeru-express 的曲目树统一为客户端模型。
  /// 自建站返回的 mediaStreamUrl 通常是相对地址，必须按该站点的 base
  /// 解析；否则播放器会把它当成本地路径，无法打开媒体或歌词文件。
  static List<MediaNode> parseMediaNodes(
    dynamic list, {
    required String base,
  }) => _parseNodes(list, '', base);

  static List<MediaNode> _parseNodes(
    dynamic list,
    String parentPath,
    String base,
  ) {
    if (list is! List) return const [];
    final stack = [_ParseMediaFrame(list, parentPath)];
    while (stack.isNotEmpty) {
      final frame = stack.last;
      if (frame.cursor == frame.raw.length) {
        _sortMediaLevel(frame.nodes);
        stack.removeLast();
        if (stack.isEmpty) return frame.nodes;
        final parent = frame.parent!;
        stack.last.nodes.add(
          MediaNode(
            title: parent.title,
            type: parent.type,
            path: parent.path,
            url: parent.url,
            downloadUrl: parent.downloadUrl,
            duration: parent.duration,
            children: frame.nodes,
          ),
        );
        continue;
      }
      final m = frame.raw[frame.cursor++] as Map<String, dynamic>;
      final title = m['title'] as String? ?? '';
      final type = m['type'] as String? ?? 'folder';
      final path = frame.parentPath.isEmpty
          ? title
          : '${frame.parentPath}/$title';
      final raw = m['children'];
      final hash = m['hash']?.toString();
      final rawDownloadUrl =
          m['mediaDownloadUrl'] as String? ??
          m['downloadUrl'] as String? ??
          m['mediaUrl'] as String? ??
          m['mediaStreamUrl'] as String? ??
          m['streamUrl'] as String? ??
          m['url'] as String? ??
          (hash != null ? '/api/media/stream/$hash' : null);
      final rawStreamUrl =
          m['mediaStreamUrl'] as String? ??
          m['streamUrl'] as String? ??
          m['mediaUrl'] as String? ??
          m['url'] as String? ??
          rawDownloadUrl;
      final url = rawStreamUrl == null
          ? null
          : _resolveMediaUrl(base, rawStreamUrl);
      final downloadUrl = rawDownloadUrl == null
          ? null
          : _resolveMediaUrl(base, rawDownloadUrl);
      final node = MediaNode(
        title: title,
        type: type,
        path: path,
        url: url,
        downloadUrl: downloadUrl,
        duration: (m['duration'] as num?)?.toInt() ?? 0,
      );
      if (raw is List) {
        stack.add(_ParseMediaFrame(raw, path, parent: node));
      } else {
        frame.nodes.add(node);
      }
    }
    return const [];
  }

  /// 为已保存的媒体树补上与在线曲目相同的同级排序，不修改下载记录。
  static List<MediaNode> sortedMediaNodes(List<MediaNode> nodes) {
    final stack = [_SortMediaFrame(nodes)];
    while (stack.isNotEmpty) {
      final frame = stack.last;
      if (frame.cursor == frame.original.length) {
        _sortMediaLevel(frame.sorted);
        stack.removeLast();
        if (stack.isEmpty) return frame.sorted;
        final parent = frame.parent!;
        stack.last.sorted.add(
          MediaNode(
            title: parent.title,
            type: parent.type,
            path: parent.path,
            url: parent.url,
            downloadUrl: parent.downloadUrl,
            duration: parent.duration,
            children: frame.sorted,
          ),
        );
        continue;
      }
      final node = frame.original[frame.cursor++];
      stack.add(_SortMediaFrame(node.children, parent: node));
    }
    return const [];
  }

  static void _sortMediaLevel(List<MediaNode> nodes) {
    if (nodes.length < 2) return;
    final keys = {
      for (final (index, node) in nodes.indexed)
        node: (index: index, parts: MediaTitleOrder.parts(node.title)),
    };
    nodes.sort((a, b) {
      final aKey = keys[a]!;
      final bKey = keys[b]!;
      final byTitle = MediaTitleOrder.compare(aKey.parts, bKey.parts);
      if (byTitle != 0) return byTitle;
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      return aKey.index.compareTo(bKey.index);
    });
  }

  static String _resolveMediaUrl(String base, String value) {
    final parsed = Uri.tryParse(value);
    if (parsed != null && parsed.hasScheme) return parsed.toString();
    return Uri.parse(
      '${base.replaceFirst(RegExp(r'/+$'), '')}/',
    ).resolve(value).toString();
  }

  static WorksPage parseWorks(String json, {String? base, int perPage = 20}) {
    final data = jsonDecode(json) as Map<String, dynamic>;
    final list = (data['works'] as List?) ?? const [];
    final works = list
        .asMap()
        .entries
        .map((e) => _mapWork(e.value as Map<String, dynamic>, e.key, base))
        .toList();
    final pagination = _workPagination(data, works.length, perPage);
    return WorksPage(
      works: works,
      page: pagination.page,
      pageSize: pagination.pageSize,
      totalCount: pagination.totalCount,
      hasMore: pagination.hasMore,
    );
  }

  static ({int page, int pageSize, int totalCount, bool hasMore})
  _workPagination(Map<String, dynamic> data, int length, int perPage) {
    // one 站与 kikoeru-express 均返回 {works, pagination:{currentPage,pageSize,totalCount}}
    var page = 1;
    var pageSize = perPage;
    var total = (data['totalCount'] as num?)?.toInt() ?? -1;
    final pag = data['pagination'];
    if (pag is Map<String, dynamic>) {
      page = (pag['currentPage'] as num?)?.toInt() ?? page;
      pageSize = (pag['pageSize'] as num?)?.toInt() ?? pageSize;
      total = (pag['totalCount'] as num?)?.toInt() ?? total;
    }
    final hasMore = total >= 0 ? page * pageSize < total : length == perPage;
    return (
      page: page,
      pageSize: pageSize,
      totalCount: total,
      hasMore: hasMore,
    );
  }

  static Work _mapWork(Map<String, dynamic> m, int i, [String? base]) {
    final rawId = m['id'];
    final apiId = rawId is num
        ? rawId.toInt()
        : rawId is String
        ? int.tryParse(rawId)
        : null;
    final ageStr = m['age_category_string'] as String?;
    final Age age;
    if (ageStr == 'adult') {
      age = Age.r18;
    } else if (ageStr == 'r15') {
      age = Age.r15;
    } else {
      // kikoeru-express 无 age_category_string，用 nsfw 布尔区分 R18
      age = (m['nsfw'] == true) ? Age.r18 : Age.all;
    }
    final vas = ((m['vas'] as List?) ?? const [])
        .map((v) => (v as Map)['name'] as String? ?? '')
        .where((s) => s.isNotEmpty)
        .join(' / ');
    final tags = <String>[];
    final grayTags = <String>[];
    final tagNames = <String, Map<String, String>>{};
    final tagVotes = <String, WorkTagVote>{};
    for (final t in ((m['tags'] as List?) ?? const [])) {
      final name = (t as Map)['name'] as String? ?? '';
      if (name.isEmpty) continue;
      final id = int.tryParse(t['id']?.toString() ?? '');
      if (id != null && id > 0) {
        tagVotes[name] = (
          id: id,
          myVote: int.tryParse(t['myVote']?.toString() ?? '') ?? 0,
          upvotes: int.tryParse(t['upvote']?.toString() ?? ''),
          downvotes: int.tryParse(t['downvote']?.toString() ?? ''),
        );
      }
      // 反编译原版 + 实测：Tag 模型 voteStatus 为每作品维度状态：
      // 0=低愿力（需投票，显示灰色，默认不在列表展示）
      // 1=普通（作品自带或已获认同，实心；字段缺失时默认 1）
      // >=2=否决（完全不展示，服务端通常已过滤）
      final status =
          (t['voteStatus'] as num?)?.toInt() ??
          (t['vote_status'] as num?)?.toInt() ??
          1;
      if (status >= 2) continue;
      tags.add(name);
      final names = TagNames.fromApi(t);
      if (names.isNotEmpty) tagNames[name] = names;
      if (status == 0) grayTags.add(name);
    }
    final circle =
        (m['circle'] as Map?)?['name'] as String? ??
        (m['name'] as String? ?? '');
    final lyricStatus = m['lyric_status'];
    final hasReview = m.containsKey('user_name')
        ? m['user_name'] != null
        : null;
    final languageEditions = _mapLanguageEditions(m, apiId);
    return Work(
      rj:
          m['source_id'] as String? ??
          (apiId != null ? workCodeFromApiId(apiId) : 'RJ00000000'),
      title: m['title'] as String? ?? appL10n.historyPageEntryWorkTitle,
      circle: circle,
      va: vas.isEmpty ? appL10n.apiServiceMapWorkVa : 'CV. $vas',
      age: age,
      ageKnown:
          ageStr == 'adult' ||
          ageStr == 'r15' ||
          ageStr == 'general' ||
          m['nsfw'] is bool,
      dur: _fmtDuration(
        (m['duration'] as num?)?.toInt() ??
            // kikoeru-express 用 memo.totalDuration 暴露 t_track 时长之和
            ((m['memo'] as Map?)?['totalDuration'] as num?)?.toInt() ??
            0,
      ),
      releaseDate: _formatReleaseDate(
        m['release'] ?? m['release_date'] ?? m['releaseDate'],
      ),
      tags: tags,
      grayTags: grayTags,
      tagNames: tagNames,
      tagVotes: tagVotes,
      grad: i % 8,
      coverUrl:
          m['mainCoverUrl'] as String? ??
          m['thumbnailCoverUrl'] as String? ??
          // kikoeru-express 不返回封面 URL，按 {base}/api/cover/{id} 构造
          (base != null && apiId != null
              ? '${base.replaceAll(RegExp(r'/+$'), '')}/api/cover/$apiId'
              : null),
      hasSubtitle:
          m['has_subtitle'] as bool? ??
          (lyricStatus is String && lyricStatus.isNotEmpty),
      apiId: apiId,
      hasReview: hasReview,
      languageEditions: languageEditions,
      rating: (m['rate_average_2dp'] as num?)?.toDouble() ?? 0,
      userRating: (m['userRating'] as num?)?.toDouble(),
      progress: (m['progress'] as String?)?.trim().isEmpty == true
          ? null
          : m['progress'] as String?,
      reviewText: m['review_text'] as String?,
    );
  }

  static String _formatReleaseDate(Object? raw) {
    if (raw == null) return '';
    if (raw is num) {
      final value = raw.toInt();
      final millis = value.abs() < 100000000000 ? value * 1000 : value;
      final date = DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
      return '${date.year.toString().padLeft(4, '0')}-'
          '${date.month.toString().padLeft(2, '0')}-'
          '${date.day.toString().padLeft(2, '0')}';
    }
    final text = raw.toString().trim();
    if (text.isEmpty) return '';
    final date = DateTime.tryParse(text);
    if (date != null) {
      return '${date.year.toString().padLeft(4, '0')}-'
          '${date.month.toString().padLeft(2, '0')}-'
          '${date.day.toString().padLeft(2, '0')}';
    }
    return text.length >= 10 ? text.substring(0, 10) : text;
  }

  static List<LanguageEdition> _mapLanguageEditions(
    Map<String, dynamic> work,
    int? currentId,
  ) {
    final editions = <LanguageEdition>[];
    final seen = <int>{};

    void addAll(Object? rawEditions) {
      if (rawEditions is! List) return;
      for (final raw in rawEditions) {
        if (raw is! Map) continue;
        final idValue = raw['id'];
        final id = idValue is num
            ? idValue.toInt()
            : idValue is String
            ? int.tryParse(idValue)
            : null;
        if (id == null || id == currentId || !seen.add(id)) continue;
        final title = (raw['title'] ?? raw['name'] ?? '').toString().trim();
        if (title.isEmpty) continue;
        final language = (raw['lang'] ?? raw['language'])?.toString().trim();
        editions.add(
          LanguageEdition(
            id: id,
            title: title,
            language: language == null || language.isEmpty ? null : language,
            isOriginal: raw['is_original'] == true || raw['isOriginal'] == true,
          ),
        );
      }
    }

    // asmr.one 使用前者；自建 Kikoeru 使用后者，后者没有语言代码。
    addAll(work['other_language_editions_in_db']);
    addAll(work['relatedWorks']);
    return editions;
  }

  static String _fmtDuration(int seconds) {
    if (seconds <= 0) return '--:--';
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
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
