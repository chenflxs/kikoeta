part of '../api_service.dart';

/// 自建站能力探测与播放历史（由 [ApiService] 转发）。
abstract final class _ApiSelfHosted {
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
    final base = ApiService.resolveBase(app).replaceFirst(RegExp(r'/+$'), '');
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
    final seq = ApiService._mediaStreamIndex(url);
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
    final workId = work.apiId ?? ApiService.apiIdFromRj(work.rj);
    if (workId == null) return;
    final base = ApiService.resolveBase(app);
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
    final base = ApiService.resolveBase(app);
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
      '${ApiService.resolveBase(app).replaceFirst(RegExp(r'/+$'), '')}|$workId';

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
}
