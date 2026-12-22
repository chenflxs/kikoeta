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

part 'api/api_models.dart';
part 'api/api_self_hosted.dart';
part 'api/api_media_parser.dart';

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

  // ---------------- 自建站能力探测 / 播放历史（见 api/api_self_hosted.dart） ----------------
  static const List<String> customCapabilityNames =
      _ApiSelfHosted.customCapabilityNames;
  static Future<void> refreshCustomCapabilities(AppState app) =>
      _ApiSelfHosted.refreshCustomCapabilities(app);
  static String? trackHashFromUrl(String? url, int? workId) =>
      _ApiSelfHosted.trackHashFromUrl(url, workId);
  static Future<void> syncPlayHistory(AppState app, {bool force = false}) =>
      _ApiSelfHosted.syncPlayHistory(app, force: force);
  static Future<void> deletePlayHistory(AppState app, int workId) =>
      _ApiSelfHosted.deletePlayHistory(app, workId);
  static void _rememberPlaybackState(
    AppState app,
    int workId,
    Map<String, dynamic> json,
  ) => _ApiSelfHosted._rememberPlaybackState(app, workId, json);
  static ({int index, int seconds, int count, List<String?> hashes})?
  workPlaybackState(AppState app, int workId) =>
      _ApiSelfHosted.workPlaybackState(app, workId);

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
    final candidates = _ApiMediaParser._findLyricCandidates(nodes);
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
        .where((candidate) => !_ApiMediaParser._isPlainTextLyric(candidate.title))
        .toList();
    final language = AppLanguage.systemTranslationTag;
    final matched = _ApiMediaParser._trackMatchedLyrics(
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
      if (canUseServerMatch && _ApiMediaParser._onlineLyricLanguagePriority(c, language) == 0) {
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
    final candidates = _ApiMediaParser._findLyricCandidates(nodes);
    _ApiMediaParser._sortLyricCandidates(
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
      return _ApiMediaParser._sortedLyrics(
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
    final candidates = _ApiMediaParser._findLyricCandidates(
      nodes,
    ).where((candidate) => !_ApiMediaParser._isPlainTextLyric(candidate.title)).toList();
    return {
      for (final track in tracks)
        if (_ApiMediaParser._trackMatchedLyrics(
          candidates,
          trackTitle: track.title,
          trackPath: track.path,
        ).isNotEmpty)
          track.path,
    };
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

  // ---------------- 媒体树解析 / 歌词匹配（见 api/api_media_parser.dart） ----------------
  static int lyricFormatPriority(String name) =>
      _ApiMediaParser.lyricFormatPriority(name);
  static String lyricMatchKey(String name) =>
      _ApiMediaParser.lyricMatchKey(name);
  static int lyricMatchScore(String trackName, String lyricName) =>
      _ApiMediaParser.lyricMatchScore(trackName, lyricName);
  static String? lyricTrackOrdinal(String name) =>
      _ApiMediaParser.lyricTrackOrdinal(name);
  static int lyricLanguagePriority(
    String name, {
    required String language,
    String? directoryLanguage,
  }) => _ApiMediaParser.lyricLanguagePriority(
    name,
    language: language,
    directoryLanguage: directoryLanguage,
  );
  static List<LyricLine> parseLyrics(String text) =>
      _ApiMediaParser.parseLyrics(text);
  static List<LyricLine> parseLrc(String text) =>
      _ApiMediaParser.parseLrc(text);
  static List<MediaNode> parseMediaNodes(dynamic list, {required String base}) =>
      _ApiMediaParser.parseMediaNodes(list, base: base);
  static List<MediaNode> sortedMediaNodes(List<MediaNode> nodes) =>
      _ApiMediaParser.sortedMediaNodes(nodes);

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

