import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'services/android_audio.dart';
import 'services/android_download_storage.dart';
import 'services/app_log.dart';
import 'services/audio_effects.dart';
import 'services/desktop_lyrics_shortcut.dart';
import 'services/dlsite_play_service.dart';
import 'services/dictation_queue.dart';
import 'l10n/app_language.dart';
import 'l10n/translation_language.dart';
import 'l10n/tag_names.dart';
import 'services/lyrics_library_client_id.dart';
import 'services/media_title_order.dart';
import 'services/player_service.dart';
import 'services/settings_store.dart';
import 'services/text_viewer_cache.dart';
import 'services/uuid.dart';
import 'models/playlist_models.dart';
import 'models/work_models.dart';

export 'models/playlist_models.dart';
export 'models/work_models.dart';

part 'state/app_state_persistence.dart';
part 'state/app_state_playback.dart';

class AppState extends ChangeNotifier {
  AppState({
    void Function(String, String)? playbackSettingsWriter,
    void Function(String, String)? languageSettingsWriter,
    void Function(String, String)? lyricsSettingsWriter,
  }) : _writePlaybackSetting = playbackSettingsWriter ?? SettingsStore.set,
       _writeLanguageSetting = languageSettingsWriter ?? SettingsStore.set,
       _writeLyricsSetting = lyricsSettingsWriter ?? SettingsStore.set;

  final void Function(String, String) _writePlaybackSetting;
  final void Function(String, String) _writeLanguageSetting;
  final void Function(String, String) _writeLyricsSetting;
  Work? _savedPlaybackWork;
  List<MediaNode>? _savedPlaybackQueue;
  int _savedPlaybackQueueLength = -1;
  String? _savedPlaybackStateId;
  int _playbackStateSequence = 0;
  int _savedPlaybackTrackIndex = -1;
  int _savedPlaybackPosition = -1;
  int _lastPlaybackPositionTick = 0;

  // Opening a restored track emits position 0 before its saved seek completes.
  bool restoringPlaybackPosition = false;

  ThemeMode themeMode = ThemeMode.system; // 跟随系统 / 浅色 / 深色
  int uiScalePercent = 100; // 应用 UI 缩放：25% - 200%，每档 25%
  int tab = 0; // 0 首页 / 1 收藏 / 2 更多

  // 服务器
  bool customServer = false;
  int customServerIdx = 0;
  final List<CustomSite> customSites = [];
  String asmrUser = '';
  String asmrPass = '';
  DlsitePlaySession? _dlsiteSession;
  DlsitePlaySession? get dlsiteSession => isDlsite ? _dlsiteSession : null;
  DlsitePlaySession? get savedDlsiteSession => _dlsiteSession;
  bool get hasDlsiteSession => _dlsiteSession != null;
  bool get hasOneCredentials => asmrUser.isNotEmpty && asmrPass.isNotEmpty;
  bool _useDlsite = false;
  bool get isDlsite => _useDlsite && hasDlsiteSession;
  int dlsiteSessionEpoch = 0;

  // 首页
  String category = 'all'; // all / hot / rec
  String sort = 'collect'; // 默认按收录时间
  bool orderAsc = false;
  int? randomSeed;
  String recommenderUuid = '';
  int serverEpoch = 0;
  int loginEpoch = 0;

  /// 已勾选的年龄分级：0=全年龄、1=R15、2=R18。
  /// 空集合和三项全选都表示不过滤年龄。
  final Set<int> ageFilters = <int>{};
  SubtitleFilter subtitleFilter = SubtitleFilter.none;
  // 兼容现有调用点：true 表示当前处于任意字幕筛选状态。
  bool get subOnly => subtitleFilter != SubtitleFilter.none;
  bool sfwMode = false; // SFW 模式：启动后只显示全年龄（非 R18）内容
  String? _pendingSearch;
  bool pendingClear = false;
  // 当前首页搜索词；搜索栏因切换底部页面而重建时仍能恢复显示。
  String searchQuery = '';
  bool searchExpanded = false; // 搜索栏展开（Shell 层全屏遮罩用）

  // 远程数据（asmr.one）
  List<Work> remoteWorks = [];
  String? remoteError;
  bool loadingRemote = false;
  int worksPage = 1;
  bool worksLoadingMore = false;
  bool worksHasMore = true;
  Work? _currentWork;
  Work? get currentWork {
    if (_currentWork == null) return null;
    if (trackIdx >= 0 && trackIdx < queue.length) {
      return queue[trackIdx].work ?? _currentWork;
    }
    return _currentWork;
  }

  set currentWork(Work? value) => _currentWork = value;
  List<MediaNode> queue = [];
  int trackIdx = 0;
  bool playing = false;
  int resumePosition = 0; // 上次播放位置（秒），重启恢复用（默认暂停）
  /// 由 startPlayback(..., resumeSeconds: >0) 显式请求的一次性续播起点（秒）。
  /// 与周期性落盘的 [resumePosition] 分开，避免从迷你播放器重进播放器页时
  /// 把落后的检查点误判为续播目标而回跳。
  int? _pendingResumeSeconds;

  int? consumePendingResumeSeconds() {
    final value = _pendingResumeSeconds;
    _pendingResumeSeconds = null;
    return value;
  }

  void clearPendingResumeSeconds() {
    _pendingResumeSeconds = null;
  }

  /// 本机按作品记录的续播位置：`rj -> {track, index, seconds, at}`。
  ///
  /// one 站与 DLsite 没有服务端播放进度接口，用它给作品页提供「继续播放」
  /// 入口；自建站仍以服务端 state 为准。最多保留 [localResumeLimit] 部作品。
  final Map<String, Map<String, dynamic>> localResume = {};
  static const int localResumeLimit = 60;

  bool get hasNextTrack => trackIdx >= 0 && trackIdx + 1 < queue.length;
  bool get hasPreviousTrack => trackIdx > 0 && trackIdx < queue.length;

  // 收藏 / 历史 / 歌单 / 黑名单 / 标签
  final List<String> favoriteRjs = [];
  final Set<int> favIds = {}; // 服务器收藏的作品 API id
  int favVersion = 0; // 收藏变更版本（供收藏页刷新）
  int playlistContentsVersion = 0;
  int favoritesEntryVersion = 0; // 进入收藏页版本（每次切入时刷新）
  int homeRefreshVersion = 0; // 再次点击首页时刷新首页数据

  /// 自建站能力探测结果（`GET /api/caniuse`）。只保存服务端明确支持的能力名，
  /// 进程内有效；切换站点或重置后由 [setServerCapabilities] 覆盖。
  final Set<String> serverCapabilities = <String>{};

  /// 自建站是否支持某个可选能力（one 站或 DLsite 恒为 false）。
  bool serverSupports(String capability) =>
      customServer && serverCapabilities.contains(capability);

  void setServerCapabilities(Iterable<String> capabilities) {
    final next = capabilities.toSet();
    if (next.length == serverCapabilities.length &&
        next.every(serverCapabilities.contains)) {
      return;
    }
    serverCapabilities
      ..clear()
      ..addAll(next);
    notifyListeners();
  }

  final List<String> history = [];
  final Map<String, List<PlaylistEntry>> playlists = {};
  final List<Map<String, dynamic>> playHistory = []; // {rj,title,circle,at}
  final List<Map<String, dynamic>> blacklist = []; // {type,value}
  final Map<String, Map<String, dynamic>> translated =
      {}; // rj -> {title, tracks}
  final TextViewerTranslationCache textViewerCache =
      TextViewerTranslationCache();

  bool eqOn = true;
  final List<double> eqGains = List.filled(10, 0);
  final List<CustomEqPreset> eqCustomPresets = [];
  bool limiterOn = false;
  bool keepScreenOn = false;
  bool playbackSpeedEnabled = false;
  double playbackRate = 1.0;
  AudioChannelMode audioChannelMode = AudioChannelMode.stereo;
  String conv = 'orig'; // orig / zh / tw
  int playMode = 0; // 0 列表播放 / 1 循环播放 / 2 单曲循环

  // 播放器音量（0-200；响度提升依次解锁至 120、200）
  double volume = 100;
  int volumeBoostLevel = 0;
  bool get volumeBoost => volumeBoostLevel > 0;
  int get volumeMax => limiterOn
      ? 100
      : switch (volumeBoostLevel) {
          1 => 120,
          2 => 200,
          _ => 100,
        };

  // 设置开关
  bool clipboardDetect = true;
  bool lsCover = false; // 不显示通知栏媒体卡片（隐私）
  bool notifCover = false; // 通知栏封面显示项目 logo（隐私）
  bool androidLyricsHideWhenPaused = false;
  bool androidExternalDownloads = false;
  bool releaseInterface = true;
  bool doNotRememberPlaybackProgress = false;
  // 安卓音频（默认关闭）
  bool earPause = false; // 拔出耳机自动暂停
  bool ignoreAudioFocus = false; // 忽略音频焦点
  static const playbackSeekMinSeconds = 5;
  static const playbackSeekMaxSeconds = 60;
  static const playbackSeekStepSeconds = 5;
  static const playbackSeekDefaultSeconds = 10;
  int playbackSeekBackwardSeconds = playbackSeekDefaultSeconds;
  int playbackSeekForwardSeconds = playbackSeekDefaultSeconds;
  int playbackToggleShortcutKey = LogicalKeyboardKey.space.keyId;
  int playbackPreviousShortcutKey = LogicalKeyboardKey.pageUp.keyId;
  int playbackNextShortcutKey = LogicalKeyboardKey.pageDown.keyId;
  int playbackSeekBackwardShortcutKey = LogicalKeyboardKey.arrowLeft.keyId;
  int playbackSeekForwardShortcutKey = LogicalKeyboardKey.arrowRight.keyId;
  DesktopLyricsShortcut desktopLyricsShortcut =
      DesktopLyricsShortcut.defaultValue;

  // 智能路径（对齐 asmr.one：打开作品自动进入最佳目录）
  String initialPathBehavior = 'auto'; // auto / root
  bool mediaFilesOnly = false; // 作品详情只显示音频/视频文件
  bool sePreference = true; // 效果音偏好
  final List<String> audioTypePreference = [
    'mp3',
    'flac',
    'wav',
    'opus',
    'm4a',
    'aac',
  ];

  // 网络代理（仅 HTTP）
  bool httpProxyEnabled = false;
  String httpProxyUrl = '';

  // 更新服务检测
  bool updateCheckEnabled = true;
  String updateIgnoredVersion = '';

  // 在线播放缓冲上限（MB）；仅作用于 mpv 的媒体缓存，不影响未来下载。
  int mediaCacheLimitMb = 1024;

  // 桌面歌词
  bool desktopLyricsOn = false;
  bool lyricsLibraryBroadcastOn = false;
  // 播放器宽屏时的临时抑制状态，不写入设置，离开宽屏后自动恢复。
  bool desktopLyricsTemporarilyHidden = false;
  bool lyricsLibraryAuto = false;
  bool lyricsSkipEmpty = false;
  bool get androidDesktopLyricsVisible =>
      desktopLyricsOn &&
      !desktopLyricsTemporarilyHidden &&
      (!androidLyricsHideWhenPaused || playing);

  double lyricsFontSize = 20;
  int lyricsColor = 0xFFFFFFFF;
  int lyricsOutlineColor = 0xFF000000;
  double lyricsOutlineWidth = 1;
  int lyricsOpacityPercent = 100;
  bool lyricsFollowSystemFont = false;
  bool lyricsFontBold = false;
  bool lyricsLockedDesktop = false; // 桌面端
  bool lyricsLockedAndroid = false;

  // 翻译引擎
  String engine = 'google'; // google / microsoft / deepl / index / openai
  String translationTarget = 'zh-CN'; // ui or a language tag
  String translationSource = 'auto'; // auto / ja / zh / en
  String get uiLanguage => AppLanguage.preference;
  String get resolvedTranslationTarget => translationTarget == 'ui'
      ? AppLanguage.translationTarget
      : translationTarget;
  final List<String> openAiModels = [];
  final List<String> indexModels = [];
  final Map<String, String> aiConfig = {'base': '', 'model': '', 'key': ''};
  static const defaultIndexModel = 'Index-Translate-35B-A3B';
  String _indexModel = defaultIndexModel;
  String deeplKey = '';

  // Windows 关闭窗口后的行为
  bool keepTrayOnClose = true;

  // 定时关闭
  String sleepMode = 'after'; // after / at
  bool sleepPlayEndArmed = false; // 「播放完毕」模式已开启
  int sleepMin = 10;
  TimeOfDay? sleepTime;
  DateTime? sleepEndAt;
  int sleepFadeSeconds = 0;

  void notify() => notifyListeners();

  /// 请求首页执行一次搜索（供作品详情点击社团/CV/标签跳转）
  void requestSearch(String q) {
    final t = q.trim();
    if (t.isEmpty) {
      requestSearchClear();
      return;
    }
    addHistory(t); // 所有入口（回车/历史/标签点击）都计入搜索历史
    searchQuery = t;
    _pendingSearch = t;
    pendingClear = false;
    tab = 0;
    notifyListeners();
  }

  /// 首页消费待执行搜索，返回后清空
  String? takePendingSearch() {
    final q = _pendingSearch;
    _pendingSearch = null;
    return q;
  }

  /// 非消费式读取待执行搜索（供搜索栏组件同步输入框文本）
  String? peekPendingSearch() => _pendingSearch;

  void setSearchExpanded(bool v) {
    if (searchExpanded == v) return;
    searchExpanded = v;
    notifyListeners();
  }

  /// 请求清空搜索（输入与结果）
  void requestSearchClear() {
    searchQuery = '';
    _pendingSearch = null;
    pendingClear = true;
    notifyListeners();
  }

  bool takePendingClear() {
    final v = pendingClear;
    pendingClear = false;
    return v;
  }

  List<Work> get homeList => remoteWorks;
  bool get hasQueue => queue.isNotEmpty;
  Work? get playWork => currentWork;

  /// 只有当前来源没有可用登录状态时才显示登录页。
  bool get loginRequired =>
      !isDlsite &&
      !(customServer && customSites.isNotEmpty) &&
      !hasOneCredentials;

  List<int> get homeOrder {
    final n = homeList.length;
    var order = List.generate(n, (i) => i);
    if (hasAgeFilter) {
      order = order
          .where((i) => ageFilters.contains(homeList[i].age.index))
          .toList();
    }
    order = order.where((i) => !isBlacklistedWork(homeList[i])).toList();
    return order;
  }

  List<Work> get favoriteWorks =>
      remoteWorks.where((w) => favoriteRjs.contains(w.rj)).toList();

  void selectTab(int value) {
    final reselected = tab == value;
    tab = value;
    // 仅再次点击当前首页时退出搜索；从其他页返回时保留搜索与列表位置。
    if (reselected && value == 0 && searchQuery.isNotEmpty) {
      searchQuery = '';
      _pendingSearch = null;
      pendingClear = true;
    }
    if (value == 1) favoritesEntryVersion++;
    if (reselected && value == 0) homeRefreshVersion++;
    notifyListeners();
  }

  void toggleFav(Work w) {
    if (favoriteRjs.contains(w.rj)) {
      favoriteRjs.remove(w.rj);
    } else {
      favoriteRjs.add(w.rj);
    }
    _persistFavs();
    notifyListeners();
  }

  /// 是否已收藏（服务器收藏 + 历史本地收藏兜底）
  bool isFavorited(Work w) =>
      favoriteRjs.contains(w.rj) ||
      (w.apiId != null && favIds.contains(w.apiId));

  /// 用作品详情中的评价关联刷新本地收藏镜像。
  void syncFavoriteFromServer(Work w, bool value) {
    var changed = false;
    if (value) {
      if (w.apiId != null) changed = favIds.add(w.apiId!) || changed;
      if (!favoriteRjs.contains(w.rj)) {
        favoriteRjs.add(w.rj);
        changed = true;
      }
    } else {
      if (w.apiId != null) changed = favIds.remove(w.apiId!) || changed;
      changed = favoriteRjs.remove(w.rj) || changed;
    }
    if (changed) {
      _persistFavs();
      notifyListeners();
    }
  }

  /// 收藏成功后记录（本地镜像，保持界面即时一致）
  void addFavorite(Work w) {
    if (w.apiId != null) favIds.add(w.apiId!);
    if (!favoriteRjs.contains(w.rj)) favoriteRjs.add(w.rj);
    favVersion++;
    _persistFavs();
    notifyListeners();
  }

  /// 取消收藏后移除本地镜像
  void removeFavorite(Work w) {
    if (w.apiId != null) favIds.remove(w.apiId!);
    favoriteRjs.remove(w.rj);
    favVersion++;
    _persistFavs();
    notifyListeners();
  }

  /// 用服务器收藏歌单的作品同步收藏状态
  void syncFavorites(List<Work> works) {
    favIds
      ..clear()
      ..addAll(works.where((w) => w.apiId != null).map((w) => w.apiId!));
    favoriteRjs
      ..clear()
      ..addAll(works.map((w) => w.rj));
    _persistFavs();
    notifyListeners();
  }

  void startPlayback(
    Work w,
    List<MediaNode> files, {
    int initialTrackIndex = 0,
    int resumeSeconds = 0,
  }) {
    currentWork = w;
    queue = List.of(files);
    trackIdx = initialTrackIndex.clamp(0, queue.length - 1);
    playing = true;
    resumePosition = 0;
    _pendingResumeSeconds = null;
    recordPlayHistory(w);
    // 播放器页面可能尚未建立，立即保存队列以覆盖异常退出窗口。
    savePlayState();
    notifyListeners();
    // 继续播放：通知监听方（进度落盘）之后再把起点写回，避免切歌逻辑清零。
    if (resumeSeconds > 0) {
      final target = max(0, resumeSeconds);
      resumePosition = target;
      _pendingResumeSeconds = target;
      savePlayPosition();
    }
  }

  /// [newIndex] is the destination after removal, as in `onReorderItem`.
  void reorderPlaybackTrack(int oldIndex, int newIndex) {
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        oldIndex >= queue.length ||
        newIndex < 0 ||
        newIndex >= queue.length) {
      return;
    }
    // Keep the queue instance so an in-flight open or restore stays valid.
    queue.insert(newIndex, queue.removeAt(oldIndex));
    if (trackIdx == oldIndex) {
      trackIdx = newIndex;
    } else if (oldIndex < trackIdx && trackIdx <= newIndex) {
      trackIdx--;
    } else if (newIndex <= trackIdx && trackIdx < oldIndex) {
      trackIdx++;
    }
    savePlayState(forceStructure: true);
    notifyListeners();
  }

  void addToPlaylist(String name, List<String> titles) {
    // 兼容旧调用：无作品上下文时仅存标题
    addWorkToPlaylist(
      name,
      null,
      titles.map((title) => PlaylistTrack(title: title, path: title)).toList(),
    );
  }

  void addWorkToPlaylist(String name, Work? w, List<PlaylistTrack> tracks) {
    final list = playlists.putIfAbsent(name, () => []);
    final rj = w?.rj ?? '';
    PlaylistEntry? existing;
    if (rj.isNotEmpty) {
      for (final entry in list) {
        if (entry.rj == rj) {
          existing = entry;
          break;
        }
      }
    }
    if (existing != null) {
      existing.age = w?.ageKnown == true ? w!.age : existing.age;
      final known = existing.tracks.map((track) => track.path).toSet();
      existing.tracks.addAll(tracks.where((track) => known.add(track.path)));
    } else {
      list.add(
        PlaylistEntry(
          rj: rj,
          title: w?.title ?? (tracks.isNotEmpty ? tracks.first.title : name),
          circle: w?.circle ?? '',
          age: w?.ageKnown == true ? w!.age : null,
          tracks: List.of(tracks),
        ),
      );
    }
    _persistPlaylists();
    notifyListeners();
  }

  void createPlaylist(String name) {
    final n = name.trim();
    if (n.isEmpty || playlists.containsKey(n)) return;
    playlists[n] = [];
    _persistPlaylists();
    notifyListeners();
  }

  void rememberPlaylistAge(Work work) {
    if (!work.ageKnown) return;
    var changed = false;
    for (final entries in playlists.values) {
      for (final entry in entries) {
        if (entry.rj == work.rj && entry.age != work.age) {
          entry.age = work.age;
          changed = true;
        }
      }
    }
    if (!changed) return;
    _persistPlaylists();
    notifyListeners();
  }

  void completePlaybackAge(Work original, Age age) {
    var changed = false;
    Work? complete(Work? work) {
      if (work == null || work.rj != original.rj || work.ageKnown) return work;
      changed = true;
      return work.withAge(age);
    }

    _currentWork = complete(_currentWork);
    final updatedQueue = queue.map((node) {
      final owner = complete(node.work);
      if (identical(owner, node.work)) return node;
      return MediaNode(
        title: node.title,
        type: node.type,
        path: node.path,
        children: node.children,
        url: node.url,
        downloadUrl: node.downloadUrl,
        duration: node.duration,
        work: owner,
      );
    }).toList();
    if (changed) {
      queue = updatedQueue;
      savePlayState(forceStructure: true);
    }
    rememberPlaylistAge(original.withAge(age));
    if (changed) notifyListeners();
  }

  void removeFromPlaylist(String name, int index) {
    final list = playlists[name];
    if (list == null || index < 0 || index >= list.length) return;
    list.removeAt(index);
    if (list.isEmpty) playlists.remove(name);
    _persistPlaylists();
    notifyListeners();
  }

  /// 调整歌单内条目的播放顺序（拖动作品标题后调用）。
  ///
  /// [newIndex] 使用 ReorderableListView 的 `onReorderItem` 语义，已经
  /// 按“移除原条目后”的坐标调整过，这里只做范围校验。
  void reorderPlaylist(String name, int oldIndex, int newIndex) {
    final list = playlists[name];
    if (list == null) return;
    if (oldIndex < 0 || oldIndex >= list.length) return;
    if (newIndex < 0 || newIndex >= list.length) return;
    if (oldIndex == newIndex) return;
    final entry = list.removeAt(oldIndex);
    list.insert(newIndex, entry);
    _persistPlaylists();
    notifyListeners();
  }

  /// 调整某个作品内音频的播放顺序（拖动媒体行后调用）。
  void reorderPlaylistTrack(
    String name,
    int entryIndex,
    int oldIndex,
    int newIndex,
  ) {
    final list = playlists[name];
    if (list == null || entryIndex < 0 || entryIndex >= list.length) return;
    final tracks = list[entryIndex].tracks;
    if (oldIndex < 0 || oldIndex >= tracks.length) return;
    if (newIndex < 0 || newIndex >= tracks.length) return;
    if (oldIndex == newIndex) return;
    final track = tracks.removeAt(oldIndex);
    tracks.insert(newIndex, track);
    _persistPlaylists();
    notifyListeners();
  }

  void renamePlaylist(String oldName, String newName) {
    if (oldName == newName || newName.trim().isEmpty) return;
    final list = playlists.remove(oldName);
    if (list != null) playlists[newName.trim()] = list;
    _persistPlaylists();
    notifyListeners();
  }

  void deletePlaylist(String name) {
    playlists.remove(name);
    _persistPlaylists();
    notifyListeners();
  }

  void addHistory(String q) {
    history.remove(q);
    history.insert(0, q);
    if (history.length > 10) history.removeRange(10, history.length);
    _persistSearchHistory();
    notifyListeners();
  }

  void clearHistory() {
    history.clear();
    _persistSearchHistory();
    notifyListeners();
  }

  void removeHistory(String query) {
    if (!history.remove(query)) return;
    _persistSearchHistory();
    notifyListeners();
  }

  /// 记录播放历史（去重、上限 50）
  void recordPlayHistory(Work w) {
    playHistory.removeWhere((e) => e['rj'] == w.rj);
    playHistory.insert(0, {
      'rj': w.rj,
      'title': w.title,
      'circle': w.circle,
      'coverUrl': w.coverUrl,
      'tags': w.tags,
      'grayTags': w.grayTags,
      'tagNames': w.tagNames,
      'at': DateTime.now().millisecondsSinceEpoch,
    });
    if (playHistory.length > 50) {
      playHistory.removeRange(50, playHistory.length);
    }
    _persistPlayHistory();
    notifyListeners();
  }

  void clearPlayHistory() {
    playHistory.clear();
    _persistPlayHistory();
    notifyListeners();
  }

  bool isBlacklistedWork(Work w) {
    for (final b in blacklist) {
      final type = b['type'];
      final value = b['value'] ?? '';
      if (value.isEmpty) continue;
      if (type == 'rj' && w.rj == value) return true;
      if (type == 'circle' && w.circle == value) return true;
      if (type == 'va' && w.va.contains(value)) return true;
      if (type == 'tag' && w.tags.contains(value)) return true;
    }
    return false;
  }

  void toggleBlacklist(String type, String value) {
    final idx = blacklist.indexWhere(
      (e) => e['type'] == type && e['value'] == value,
    );
    if (idx >= 0) {
      blacklist.removeAt(idx);
    } else {
      blacklist.add({'type': type, 'value': value});
    }
    _persistBlacklist();
    notifyListeners();
  }

  void saveTranslated(String rj, String title, Map<String, String> tracks) {
    translated[rj] = {
      'title': title,
      'tracks': tracks,
      'at': DateTime.now().millisecondsSinceEpoch,
    };
    notifyListeners();
  }

  /// 取消翻译（恢复原文），仅清除内存，不记忆
  void removeTranslated(String rj) {
    translated.remove(rj);
    notifyListeners();
  }

  String? translatedTitle(String rj) =>
      (translated[rj]?['title'] as String?)?.isNotEmpty == true
      ? translated[rj]!['title'] as String
      : null;

  String? translatedTrack(String rj, String path) =>
      (translated[rj]?['tracks'] as Map<String, dynamic>?)?[path] as String?;

  void setThemeMode(ThemeMode m) {
    themeMode = m;
    SettingsStore.set(
      'theme',
      m == ThemeMode.dark
          ? 'dark'
          : m == ThemeMode.light
          ? 'light'
          : 'system',
    );
    notifyListeners();
  }

  void setUiScalePercent(int value) {
    final normalized = _normalizeUiScalePercent(value);
    if (uiScalePercent == normalized) return;
    uiScalePercent = normalized;
    SettingsStore.set('ui_scale_percent', '$uiScalePercent');
    notifyListeners();
  }

  static int _normalizeUiScalePercent(int value) {
    final clamped = value.clamp(25, 200).toInt();
    return (clamped / 25).round() * 25;
  }

  void setVolume(double v) {
    volume = v.clamp(0, volumeMax).toDouble();
    SettingsStore.set('volume', volume.clamp(0, 100).toStringAsFixed(0));
    notifyListeners();
  }

  void setLimiterOn(bool value) {
    if (limiterOn == value) return;
    limiterOn = value;
    if (value) {
      volumeBoostLevel = 0;
      if (volume > 100) volume = 100;
    }
    SettingsStore.set('limiter_on', value ? '1' : '0');
    notify();
  }

  void setKeepScreenOn(bool value) {
    if (keepScreenOn == value) return;
    keepScreenOn = value;
    SettingsStore.set('keep_screen_on', value ? '1' : '0');
    notify();
  }

  void cycleVolumeBoost() {
    if (limiterOn) return;
    volumeBoostLevel = (volumeBoostLevel + 1) % 3;
    if (volumeBoostLevel == 0 && volume > 100) volume = 100;
    notifyListeners();
  }

  void setTranslationTarget(String value) {
    final target = TranslationLanguage.normalizeSetting(value);
    if (target == null || target == translationTarget) return;
    translationTarget = target;
    _writeLanguageSetting('translation_target', target);
    notifyListeners();
  }

  void setTranslationSource(String value) {
    if (!const ['auto', 'ja', 'zh', 'en'].contains(value)) return;
    if (translationSource == value) return;
    translationSource = value;
    _writeLanguageSetting('translation_source', value);
    notifyListeners();
  }

  void setUiLanguage(String value) {
    if (!AppLanguage.selectablePreferences.contains(value)) return;
    if (uiLanguage == value) return;
    AppLanguage.setPreference(value);
    _writeLanguageSetting('ui_language', value);
    notifyListeners();
  }

  void setKeepTrayOnClose(bool value) {
    keepTrayOnClose = value;
    SettingsStore.set('keep_tray_on_close', value ? '1' : '0');
    notifyListeners();
  }

  void setConv(String c) {
    conv = c;
    SettingsStore.set('conv', c);
    notifyListeners();
  }

  void setEqOn(bool on) {
    eqOn = on;
    SettingsStore.set('eq_on', on ? '1' : '0');
    notifyListeners();
  }

  void setEqGains(List<double> gains) {
    for (var i = 0; i < 10; i++) {
      eqGains[i] = gains[i].clamp(-12, 12);
    }
    SettingsStore.set('eq_gains', jsonEncode(eqGains));
    notifyListeners();
  }

  void saveCustomEqPreset(String name, List<double> gains) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final preset = CustomEqPreset(name: trimmed, gains: gains);
    final idx = eqCustomPresets.indexWhere((e) => e.name == trimmed);
    if (idx >= 0) {
      eqCustomPresets[idx] = preset;
    } else {
      eqCustomPresets.add(preset);
    }
    SettingsStore.set(
      'eq_custom_presets',
      jsonEncode(eqCustomPresets.map((e) => e.toJson()).toList()),
    );
    notifyListeners();
  }

  void deleteCustomEqPreset(String name) {
    final before = eqCustomPresets.length;
    eqCustomPresets.removeWhere((e) => e.name == name);
    if (eqCustomPresets.length == before) return;
    SettingsStore.set(
      'eq_custom_presets',
      jsonEncode(eqCustomPresets.map((e) => e.toJson()).toList()),
    );
    notifyListeners();
  }

  void setPlaybackSpeedEnabled(bool enabled) {
    if (playbackSpeedEnabled == enabled) return;
    playbackSpeedEnabled = enabled;
    _writePlaybackSetting('playback_speed_enabled', enabled ? '1' : '0');
    if (!enabled) {
      playbackRate = 1.0;
      _writePlaybackSetting('playback_rate', '$playbackRate');
    }
    notifyListeners();
  }

  void setPlaybackRate(double rate) {
    if (!playbackSpeedEnabled ||
        !playbackRatePresets.contains(rate) ||
        playbackRate == rate) {
      return;
    }
    playbackRate = rate;
    _writePlaybackSetting('playback_rate', '$rate');
    notifyListeners();
  }

  void setAudioChannelMode(AudioChannelMode mode) {
    if (audioChannelMode == mode) return;
    audioChannelMode = mode;
    _writePlaybackSetting('audio_channel_mode', mode.name);
    notifyListeners();
  }

  Map<String, String> get indexAiConfig => {
    'base': 'https://index-translate.bilibili.com/v1',
    'model': _indexModel,
    'key': '',
  };

  Map<String, String> get activeAiConfig =>
      engine == 'index' ? indexAiConfig : aiConfig;

  void setIndexModel(String model) {
    final trimmed = model.trim();
    final normalized = trimmed.isEmpty ? defaultIndexModel : trimmed;
    if (_indexModel == normalized) return;
    _indexModel = normalized;
    _persistIndexModel();
    notifyListeners();
  }

  void setAiConfig(String base, String model, String key) {
    aiConfig['base'] = base;
    aiConfig['model'] = model;
    aiConfig['key'] = key;
    SettingsStore.set(
      'ai_config',
      jsonEncode({'base': base, 'model': model, 'key': key}),
    );
    notifyListeners();
  }

  void setDeeplKey(String key) {
    deeplKey = key;
    SettingsStore.set('deepl_key', key);
    notifyListeners();
  }

  void setClipboardDetect(bool v) {
    clipboardDetect = v;
    SettingsStore.set('clipboard_detect', v ? '1' : '0');
    notifyListeners();
  }

  void setDoNotRememberPlaybackProgress(bool value) {
    if (doNotRememberPlaybackProgress == value) return;
    if (!value && AppPlayer.instance.opened && queue.isNotEmpty) {
      final current = queue[trackIdx.clamp(0, queue.length - 1)];
      if (AppPlayer.instance.openedUrl == current.url) {
        resumePosition = AppPlayer.instance.currentPosition;
      }
    }
    doNotRememberPlaybackProgress = value;
    SettingsStore.set('do_not_remember_playback_progress', value ? '1' : '0');
    // 不记进度开启时一并清除本机续播记录，避免旧位置继续出现在作品页。
    if (value && localResume.isNotEmpty) {
      localResume.clear();
      _saveLocalResume();
    }
    // 不记进度开启时也清除结构快照的回退位置，避免旧记录残留进度。
    savePlayState(forceStructure: value);
    notifyListeners();
  }

  static int normalizePlaybackSeekSeconds(int value) {
    final clamped = value.clamp(playbackSeekMinSeconds, playbackSeekMaxSeconds);
    return (clamped / playbackSeekStepSeconds).round() *
        playbackSeekStepSeconds;
  }

  void setPlaybackSeekBackwardSeconds(int value) {
    final normalized = normalizePlaybackSeekSeconds(value);
    if (playbackSeekBackwardSeconds == normalized) return;
    playbackSeekBackwardSeconds = normalized;
    SettingsStore.set('playback_seek_backward_seconds', '$normalized');
    notifyListeners();
  }

  void setPlaybackSeekForwardSeconds(int value) {
    final normalized = normalizePlaybackSeekSeconds(value);
    if (playbackSeekForwardSeconds == normalized) return;
    playbackSeekForwardSeconds = normalized;
    SettingsStore.set('playback_seek_forward_seconds', '$normalized');
    notifyListeners();
  }

  void setPlaybackToggleShortcutKey(int keyId) {
    playbackToggleShortcutKey = keyId;
    SettingsStore.set('playback_shortcut_toggle', '$keyId');
    notifyListeners();
  }

  void setPlaybackPreviousShortcutKey(int keyId) {
    playbackPreviousShortcutKey = keyId;
    SettingsStore.set('playback_shortcut_previous', '$keyId');
    notifyListeners();
  }

  void setPlaybackNextShortcutKey(int keyId) {
    playbackNextShortcutKey = keyId;
    SettingsStore.set('playback_shortcut_next', '$keyId');
    notifyListeners();
  }

  void setPlaybackSeekBackwardShortcutKey(int keyId) {
    playbackSeekBackwardShortcutKey = keyId;
    SettingsStore.set('playback_shortcut_seek_backward', '$keyId');
    notifyListeners();
  }

  void setPlaybackSeekForwardShortcutKey(int keyId) {
    playbackSeekForwardShortcutKey = keyId;
    SettingsStore.set('playback_shortcut_seek_forward', '$keyId');
    notifyListeners();
  }

  void resetPlaybackShortcutKeys() {
    playbackToggleShortcutKey = LogicalKeyboardKey.space.keyId;
    playbackPreviousShortcutKey = LogicalKeyboardKey.pageUp.keyId;
    playbackNextShortcutKey = LogicalKeyboardKey.pageDown.keyId;
    playbackSeekBackwardShortcutKey = LogicalKeyboardKey.arrowLeft.keyId;
    playbackSeekForwardShortcutKey = LogicalKeyboardKey.arrowRight.keyId;
    SettingsStore.set('playback_shortcut_toggle', '$playbackToggleShortcutKey');
    SettingsStore.set(
      'playback_shortcut_previous',
      '$playbackPreviousShortcutKey',
    );
    SettingsStore.set('playback_shortcut_next', '$playbackNextShortcutKey');
    SettingsStore.set(
      'playback_shortcut_seek_backward',
      '$playbackSeekBackwardShortcutKey',
    );
    SettingsStore.set(
      'playback_shortcut_seek_forward',
      '$playbackSeekForwardShortcutKey',
    );
    notifyListeners();
  }

  void setDesktopLyricsShortcut(DesktopLyricsShortcut shortcut) {
    if (shortcut == desktopLyricsShortcut) return;
    SettingsStore.set(DesktopLyricsShortcut.settingKey, shortcut.encode());
    desktopLyricsShortcut = shortcut;
    notifyListeners();
  }

  void setLsCover(bool v) {
    lsCover = v;
    SettingsStore.set('ls_cover', v ? '1' : '0');
    notifyListeners();
  }

  void setNotifCover(bool v) {
    notifCover = v;
    SettingsStore.set('notif_cover', v ? '1' : '0');
    notifyListeners();
  }

  void setAndroidLyricsHideWhenPaused(bool value) {
    if (androidLyricsHideWhenPaused == value) return;
    androidLyricsHideWhenPaused = value;
    SettingsStore.set('android_lyrics_hide_when_paused', value ? '1' : '0');
    notifyListeners();
  }

  void setAndroidExternalDownloads(bool value) {
    if (androidExternalDownloads == value) return;
    androidExternalDownloads = value;
    SettingsStore.set(AndroidDownloadStorage.settingKey, value ? '1' : '0');
    notifyListeners();
  }

  void setReleaseInterface(bool v) {
    releaseInterface = v;
    SettingsStore.set('release_interface', v ? '1' : '0');
    notifyListeners();
  }

  void setDesktopLyricsOn(bool v) {
    desktopLyricsOn = v;
    SettingsStore.set('desktop_lyrics', v ? '1' : '0');
    notifyListeners();
  }

  void setLyricsLibraryBroadcastOn(bool v) {
    lyricsLibraryBroadcastOn = v;
    SettingsStore.set('lyrics_library_broadcast', v ? '1' : '0');
    notifyListeners();
  }

  void setDesktopLyricsTemporarilyHidden(bool v) {
    if (desktopLyricsTemporarilyHidden == v) return;
    desktopLyricsTemporarilyHidden = v;
    notifyListeners();
  }

  void setLyricsLibraryAuto(bool v) {
    lyricsLibraryAuto = v;
    SettingsStore.set('lyrics_library_auto', v ? '1' : '0');
    notifyListeners();
  }

  void setLyricsSkipEmpty(bool v) {
    if (lyricsSkipEmpty == v) return;
    lyricsSkipEmpty = v;
    SettingsStore.set('lyrics_skip_empty', v ? '1' : '0');
    notifyListeners();
  }

  void setLyricsFontSize(double v) {
    lyricsFontSize = v.clamp(12, 64);
    _writeLyricsSetting('lyrics_font_size', lyricsFontSize.toStringAsFixed(1));
    notifyListeners();
  }

  void setLyricsColor(int v) {
    lyricsColor = v;
    _writeLyricsSetting('lyrics_color', '$v');
    notifyListeners();
  }

  void setLyricsOutlineColor(int v) {
    lyricsOutlineColor = v;
    _writeLyricsSetting('lyrics_outline_color', '$v');
    notifyListeners();
  }

  void setLyricsOutlineWidth(double v) {
    lyricsOutlineWidth = v.clamp(0, 4);
    _writeLyricsSetting(
      'lyrics_outline_width',
      lyricsOutlineWidth.toStringAsFixed(1),
    );
    notifyListeners();
  }

  void setLyricsLockedDesktop(bool v) {
    lyricsLockedDesktop = v;
    _writeLyricsSetting('lyrics_locked_desktop', v ? '1' : '0');
    notifyListeners();
  }

  void setLyricsOpacityPercent(int value) {
    final percent = value.clamp(10, 100);
    if (lyricsOpacityPercent == percent) return;
    lyricsOpacityPercent = percent;
    _writeLyricsSetting('lyrics_opacity_percent', '$percent');
    notifyListeners();
  }

  void setLyricsFollowSystemFont(bool value) {
    final nextBold = value ? false : lyricsFontBold;
    if (lyricsFollowSystemFont == value && lyricsFontBold == nextBold) return;
    lyricsFollowSystemFont = value;
    _writeLyricsSetting('lyrics_follow_system_font', value ? '1' : '0');
    if (lyricsFontBold != nextBold) {
      lyricsFontBold = nextBold;
      _writeLyricsSetting('lyrics_font_bold', '0');
    }
    notifyListeners();
  }

  void setLyricsFontBold(bool value) {
    final nextFollowSystem = value ? false : lyricsFollowSystemFont;
    if (lyricsFontBold == value &&
        lyricsFollowSystemFont == nextFollowSystem) {
      return;
    }
    lyricsFontBold = value;
    _writeLyricsSetting('lyrics_font_bold', value ? '1' : '0');
    if (lyricsFollowSystemFont != nextFollowSystem) {
      lyricsFollowSystemFont = nextFollowSystem;
      _writeLyricsSetting('lyrics_follow_system_font', '0');
    }
    notifyListeners();
  }

  void setLyricsLockedAndroid(bool v) {
    if (lyricsLockedAndroid == v) return;
    lyricsLockedAndroid = v;
    SettingsStore.set('lyrics_locked_android', v ? '1' : '0');
    notifyListeners();
  }

  void setHttpProxyEnabled(bool v) {
    httpProxyEnabled = v;
    SettingsStore.set('http_proxy_enabled', v ? '1' : '0');
    _updateDlsiteProxy();
    notifyListeners();
  }

  void setHttpProxyUrl(String v) {
    httpProxyUrl = v.trim();
    SettingsStore.set('http_proxy', httpProxyUrl);
    _updateDlsiteProxy();
    notifyListeners();
  }

  void setAppLoggingEnabled(bool enabled) {
    SettingsStore.set(AppLog.settingKey, enabled ? '1' : '0');
    AppLog.setEnabled(enabled);
    notifyListeners();
  }

  void setUpdateCheckEnabled(bool value) {
    updateCheckEnabled = value;
    SettingsStore.set('update_check_enabled', value ? '1' : '0');
    notifyListeners();
  }

  void setUpdateIgnoredVersion(String value) {
    updateIgnoredVersion = value;
    SettingsStore.set('update_ignored_version', value);
    notifyListeners();
  }

  void setMediaCacheLimitMb(int v) {
    mediaCacheLimitMb = v.clamp(512, 10240).toInt();
    SettingsStore.set('media_cache_limit_mb', mediaCacheLimitMb.toString());
    notifyListeners();
  }

  void setSort(String v) {
    // 随机排序属于全部作品；one 的热门/推荐是独立的推荐接口。
    if (v == 'random' && category != 'all') {
      category = 'all';
      SettingsStore.set('home_category', category);
    }
    sort = v;
    SettingsStore.set(isDlsite ? 'dlsite_home_sort' : 'home_sort', v);
    notifyListeners();
  }

  void setCategory(String v) {
    if (!const ['all', 'hot', 'rec'].contains(v)) return;
    if (v != 'all' && sort == 'random') {
      sort = 'collect';
      SettingsStore.set('home_sort', sort);
    }
    category = v;
    SettingsStore.set('home_category', v);
    notifyListeners();
  }

  int nextRandomSeed(int? previous) {
    // Express 按 id % seed 排序，沿用 Quasar 的小整数范围；排除 0/1。
    final limit = customServer ? 100 : 1000000;
    var next = Random().nextInt(limit - 2) + 2;
    if (next == previous) next = next == limit - 1 ? 2 : next + 1;
    return next;
  }

  bool get hasAgeFilter => ageFilters.isNotEmpty && ageFilters.length < 3;

  void toggleAgeFilter(int v) {
    if (v < 0 || v > 2) return;
    // SFW 模式下不允许切到 R15/R18。
    if (sfwMode && v != 0) return;
    if (ageFilters.contains(v)) {
      ageFilters.remove(v);
    } else {
      ageFilters.add(v);
    }
    final value = (ageFilters.toList()..sort()).join(',');
    SettingsStore.set('home_age_filter', value);
    notifyListeners();
  }

  void setSubtitleFilter(SubtitleFilter value) {
    if (subtitleFilter == value) return;
    subtitleFilter = value;
    SettingsStore.set('home_sub_only', value.index.toString());
    notifyListeners();
  }

  /// 依次切换：未选中 → 仅在线字幕（部分选中）→ 所有字幕（完全选中）。
  void cycleSubtitleFilter() {
    final next = switch (subtitleFilter) {
      SubtitleFilter.none => SubtitleFilter.online,
      SubtitleFilter.online => SubtitleFilter.all,
      SubtitleFilter.all => SubtitleFilter.none,
    };
    setSubtitleFilter(next);
  }

  /// 兼容旧的二态调用：开启时进入“仅在线字幕”。
  void setSubOnly(bool value) {
    setSubtitleFilter(value ? SubtitleFilter.online : SubtitleFilter.none);
  }

  void setOrderAsc(bool v) {
    orderAsc = v;
    SettingsStore.set(
      isDlsite ? 'dlsite_home_order_asc' : 'home_order_asc',
      v ? '1' : '0',
    );
    notifyListeners();
  }

  /// 切换 SFW 模式：开启后只显示全年龄内容，并释放当前播放媒体。
  Future<void> toggleSfw() async {
    sfwMode = !sfwMode;
    ageFilters
      ..clear()
      ..addAll(sfwMode ? const [0] : const []);
    SettingsStore.set('sfw', sfwMode ? '1' : '0');
    SettingsStore.set('home_age_filter', sfwMode ? '0' : '');
    if (sfwMode) {
      currentWork = null;
      queue.clear();
      trackIdx = 0;
      playing = false;
      clearPlayState();
    }
    notifyListeners();
    if (sfwMode) await AppPlayer.instance.releaseMedia();
  }

  /// 拔出耳机自动暂停（安卓）
  void setEarPause(bool v) {
    earPause = v;
    SettingsStore.set('ear_pause', v ? '1' : '0');
    AndroidAudio.setEarPause(v);
    notifyListeners();
  }

  /// 忽略音频焦点（安卓；其他应用抢占焦点时不暂停）
  void setIgnoreAudioFocus(bool v) {
    ignoreAudioFocus = v;
    SettingsStore.set('ignore_audio_focus', v ? '1' : '0');
    AndroidAudio.setIgnoreAudioFocus(v);
    notifyListeners();
  }

  /// 智能路径：auto=打开作品自动进入最佳目录 / root=停在根目录
  void setInitialPathBehavior(String v) {
    initialPathBehavior = v;
    SettingsStore.set('initial_path_behavior', v);
    notifyListeners();
  }

  void setMediaFilesOnly(bool value) {
    mediaFilesOnly = value;
    SettingsStore.set('media_files_only', value ? '1' : '0');
    notifyListeners();
  }

  /// 效果音偏好
  void setSePreference(bool v) {
    sePreference = v;
    SettingsStore.set('se_preference', v ? '1' : '0');
    notifyListeners();
  }

  /// 音频类型偏好顺序（可拖拽排序）
  void setAudioTypePreference(List<String> v) {
    audioTypePreference
      ..clear()
      ..addAll(v);
    SettingsStore.set('audio_type_preference', jsonEncode(v));
    notifyListeners();
  }

  void armSleep(DateTime end) {
    sleepEndAt = end;
    SettingsStore.set('sleep_end_at', end.toIso8601String());
    notifyListeners();
  }

  void setSleepFadeSeconds(int value) {
    sleepFadeSeconds = value.clamp(0, 60);
    SettingsStore.set('sleep_fade_seconds', '$sleepFadeSeconds');
    notify();
  }

  void clearSleep() {
    sleepEndAt = null;
    sleepFadeSeconds = 0;
    SettingsStore.set('sleep_end_at', '');
    notifyListeners();
  }

  void setSleepMode(String m) {
    sleepMode = m;
    SettingsStore.set('sleep_mode', m);
    notifyListeners();
  }

  void armPlayEnd() {
    sleepPlayEndArmed = true;
    notifyListeners();
  }

  void disarmPlayEnd() {
    sleepPlayEndArmed = false;
    notifyListeners();
  }

  void saveSite(CustomSite site, {int? index}) {
    if (index == null) {
      customSites.add(site);
    } else {
      customSites[index] = site;
    }
    _persistSites();
    notifyListeners();
  }

  void removeSite(int i) {
    final removingActive = customServer && i == customServerIdx;
    customSites.removeAt(i);
    if (i < customServerIdx) customServerIdx--;
    if (customServerIdx >= customSites.length) customServerIdx = 0;
    if (customSites.isEmpty) {
      customServer = false;
      if (removingActive && !hasOneCredentials && applyDlsiteServer()) {
        _persistSites();
        _persistServer();
        return;
      }
    }
    _persistSites();
    _persistServer();
    if (removingActive) {
      _refreshSourceView();
    } else {
      notifyListeners();
    }
  }

  void saveAsmr(String user, String pass) {
    asmrUser = user;
    asmrPass = pass;
    SettingsStore.set('asmr_user', user);
    SettingsStore.set('asmr_pass', pass);
    notifyListeners();
  }

  Future<void> signInDlsite(
    DlsitePlaySession session, {
    bool activate = true,
  }) async {
    try {
      await session.save();
    } catch (_) {
      session.close();
      rethrow;
    }
    final wasSelected = isDlsite;
    _closeDlsiteSession();
    _dlsiteSession = DlsitePlaySession.active = session;
    _updateDlsiteProxy();
    if (activate || wasSelected) {
      _selectDlsite();
    } else {
      notifyListeners();
    }
  }

  bool applyDlsiteServer() {
    if (!hasDlsiteSession) return false;
    if (!isDlsite) _selectDlsite();
    return true;
  }

  void _selectDlsite() {
    _useDlsite = true;
    customServer = false;
    SettingsStore.set('login_source', 'dlsite');
    _refreshSourceView();
  }

  Future<void> signOutDlsite() async {
    if (!hasDlsiteSession) return;
    await DlsitePlaySession.forget();
    final wasSelected = isDlsite;
    _closeDlsiteSession();
    if (wasSelected) {
      final useCustom =
          customSites.isNotEmpty &&
          (SettingsStore.get('server_custom') == '1' || !hasOneCredentials);
      applyServer(useCustom, customServerIdx);
    } else {
      notifyListeners();
    }
  }

  void _closeDlsiteSession() {
    final session = _dlsiteSession;
    _dlsiteSession = null;
    if (session != null) {
      if (identical(DlsitePlaySession.active, session)) {
        DlsitePlaySession.active = null;
      }
      session.close();
      DictationQueue.forApp(this).expireDlsiteEntries(dlsiteSessionEpoch);
      dlsiteSessionEpoch++;
    }
  }

  void _updateDlsiteProxy() =>
      _dlsiteSession?.setProxy(httpProxyEnabled ? httpProxyUrl : null);

  void refreshDlsiteWorks() {
    homeRefreshVersion++;
    favVersion++;
    notifyListeners();
  }

  void notifyPlaylistContentsChanged() {
    playlistContentsVersion++;
    notifyListeners();
  }

  void _refreshSourceView() {
    tab = 0;
    serverEpoch++;
    loginEpoch++;
    serverCapabilities.clear();
    remoteWorks.clear();
    remoteError = null;
    worksPage = 1;
    loadingRemote = false;
    worksLoadingMore = false;
    worksHasMore = true;
    _restoreSourceHomePreferences();
    _restoreSourceFavorites();
    favVersion++;
    _pendingSearch = null;
    pendingClear = false;
    searchQuery = '';
    searchExpanded = false;
    if (currentWork != null || queue.isNotEmpty) {
      currentWork = null;
      queue = [];
      trackIdx = 0;
      playing = false;
      clearPlayState();
      unawaited(AppPlayer.instance.stop());
    }
    notifyListeners();
  }

  /// 完全重置：清空本地存储并恢复全部内存状态为初始值。
  /// 调用方应同时停止播放器、隐藏桌面歌词，重置后 loginRequired 会回到 true。
  void resetAll() {
    if (hasDlsiteSession) {
      _closeDlsiteSession();
      unawaited(DlsitePlaySession.forget().catchError((Object _) {}));
    }
    _useDlsite = false;
    SettingsStore.clearAll();
    AppLog.setEnabled(false);
    AppLog.clear();
    themeMode = ThemeMode.system;
    uiScalePercent = 100;
    tab = 0;
    customServer = false;
    customServerIdx = 0;
    customSites.clear();
    asmrUser = '';
    asmrPass = '';
    category = 'all';
    sort = 'collect';
    orderAsc = false;
    randomSeed = null;
    serverEpoch = 0;
    loginEpoch = 0;
    serverCapabilities.clear();
    ageFilters.clear();
    subtitleFilter = SubtitleFilter.none;
    sfwMode = false;
    _pendingSearch = null;
    pendingClear = false;
    searchQuery = '';
    searchExpanded = false;
    remoteWorks.clear();
    remoteError = null;
    loadingRemote = false;
    worksPage = 1;
    worksLoadingMore = false;
    worksHasMore = true;
    currentWork = null;
    queue.clear();
    trackIdx = 0;
    playing = false;
    resumePosition = 0;
    _pendingResumeSeconds = null;
    favoriteRjs.clear();
    favIds.clear();
    favVersion++;
    history.clear();
    playlists.clear();
    playHistory.clear();
    localResume.clear();
    blacklist.clear();
    translated.clear();
    textViewerCache.clear();
    eqOn = true;
    eqGains.fillRange(0, eqGains.length, 0);
    eqCustomPresets.clear();
    playbackSpeedEnabled = false;
    playbackRate = 1.0;
    audioChannelMode = AudioChannelMode.stereo;
    conv = 'orig';
    playMode = 0;
    volume = 100;
    volumeBoostLevel = 0;
    limiterOn = false;
    keepScreenOn = false;
    clipboardDetect = true;
    lsCover = false;
    notifCover = false;
    androidLyricsHideWhenPaused = false;
    androidExternalDownloads = false;
    releaseInterface = true;
    doNotRememberPlaybackProgress = false;
    earPause = false;
    ignoreAudioFocus = false;
    playbackSeekBackwardSeconds = playbackSeekDefaultSeconds;
    playbackSeekForwardSeconds = playbackSeekDefaultSeconds;
    playbackToggleShortcutKey = LogicalKeyboardKey.space.keyId;
    playbackPreviousShortcutKey = LogicalKeyboardKey.pageUp.keyId;
    playbackNextShortcutKey = LogicalKeyboardKey.pageDown.keyId;
    playbackSeekBackwardShortcutKey = LogicalKeyboardKey.arrowLeft.keyId;
    playbackSeekForwardShortcutKey = LogicalKeyboardKey.arrowRight.keyId;
    desktopLyricsShortcut = DesktopLyricsShortcut.defaultValue;
    initialPathBehavior = 'auto';
    mediaFilesOnly = false;
    sePreference = true;
    audioTypePreference
      ..clear()
      ..addAll(['mp3', 'flac', 'wav', 'opus', 'm4a', 'aac']);
    httpProxyEnabled = false;
    httpProxyUrl = '';
    updateCheckEnabled = true;
    updateIgnoredVersion = '';
    mediaCacheLimitMb = 1024;
    desktopLyricsOn = false;
    lyricsLibraryBroadcastOn = false;
    lyricsFontSize = 20;
    lyricsSkipEmpty = false;
    lyricsColor = 0xFFFFFFFF;
    lyricsOutlineColor = 0xFF000000;
    lyricsOutlineWidth = 1;
    lyricsOpacityPercent = 100;
    lyricsFollowSystemFont = false;
    lyricsFontBold = false;
    lyricsLockedDesktop = false;
    lyricsLockedAndroid = false;
    engine = 'google';
    AppLanguage.setPreference(AppLanguage.system);
    translationTarget = 'zh-CN';
    translationSource = 'auto';
    aiConfig
      ..clear()
      ..addAll({'base': '', 'model': '', 'key': ''});
    _indexModel = defaultIndexModel;
    indexModels.clear();
    deeplKey = '';
    sleepMode = 'after';
    sleepPlayEndArmed = false;
    sleepMin = 10;
    sleepTime = null;
    sleepEndAt = null;
    notifyListeners();
  }

  /// 应用服务器选择并持久化（登录页/服务器弹层共用）
  void applyServer(bool custom, int idx) {
    final nextCustom = custom && customSites.isNotEmpty;
    final nextIndex = customSites.isEmpty
        ? 0
        : idx.clamp(0, customSites.length - 1).toInt();
    final changed =
        _useDlsite ||
        customServer != nextCustom ||
        (nextCustom && nextIndex != customServerIdx);
    _useDlsite = false;
    SettingsStore.set('login_source', '');
    customServer = nextCustom;
    customServerIdx = nextIndex;
    _persistServer();
    if (changed) {
      _refreshSourceView();
    } else {
      notifyListeners();
    }
  }

  void setEngine(String e) {
    engine = e;
    SettingsStore.set('engine', e);
    notifyListeners();
  }

}
