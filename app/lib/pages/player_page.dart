import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' hide Track;

import '../data.dart';
import '../routes.dart';
import '../services/api_service.dart';
import '../services/download_service.dart';
import '../services/android_lyrics_overlay.dart';
import '../services/lyrics_hub.dart';
import '../services/lyrics_library_service.dart';
import '../services/player_service.dart';
import '../services/sleep_timer.dart';
import '../src/rust/api/textcodec.dart';
import '../src/rust/api/textconv.dart';
import '../sheets.dart';
import '../smooth_scroll.dart';
import '../theme.dart';
import '../widgets.dart';
import '../widgets/lyrics_translation_dialog.dart';
import '../widgets/playback_queue_sheet.dart';
import '../l10n/strings.dart';

class PlayerPage extends StatefulWidget {
  final AppState app;
  const PlayerPage({super.key, required this.app});

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> with WidgetsBindingObserver {
  static const _screenOnChannel = MethodChannel('kikoeta/screen_on');
  final PageController _pageCtrl = PageController();
  List<LyricLine> get _lyrics => LyricsHub.instance.lyrics;
  final List<StreamSubscription> _subs = [];
  Timer? _sleepTimer;
  Timer? _wideChromeTimer;
  Timer? _wideCoverMenuTimer;
  int _positionMs = 0;
  int get _pos => _positionMs ~/ 1000;
  int _dur = 0;
  int _bufferedPos = 0;
  final ScrollController _lyricScroll = ScrollController();
  final Map<int, GlobalKey> _lyricKeys = {};
  final TextEditingController _lyricSearchCtrl = TextEditingController();
  bool _lyricSearchOpen = false;
  int _lyricSearchIndex = 0;
  Timer? _lyricFollowTimer;
  bool _lyricAutoFollow = true;
  int _lyricScrollToken = 0;
  int _lastAutoIdx = -1;
  int _lrcOffsetMs = 0; // 字幕偏移（毫秒，正数延后显示）
  int? _loopStartMs;
  int? _loopEndMs;
  String? get _lyricSourceName => LyricsHub.instance.sourceName;
  Size _lyricViewportSize = Size.zero;
  bool? _lyricViewportIsWide;
  bool _switching = false; // 切歌防抖：避免 completed 与手动点击重复触发
  DateTime? _lastAutoNext; // completed 自动跳转去重
  final Map<String, String> _convCache = {};
  late String _lastConv;
  late bool _lastAppPlaying;
  MediaNode? _lastTrack;
  late String _lastUiStateSig;
  int _openRequest = 0;
  bool _opening = false; // 正在打开媒体
  bool _buffering = false; // 缓冲中
  bool _reconnecting = false; // 网络流自动重连中
  Future<void>? _restoreFuture;

  /// 首次进入播放器时需要恢复的秒数；只消费一次，避免后续切歌串到别的音轨。
  int _pendingResumeSeconds = 0;
  bool _wideLayoutActive = false;
  bool _wideChromeVisible = true;
  bool _wideCoverMenuVisible = false;
  bool _androidLandscapeStatusBarHidden = false;
  bool _appInForeground = true;

  Player get _player => AppPlayer.instance.player;
  bool get _opened => AppPlayer.instance.opened;

  AppState get app => widget.app;
  Palette get p => Theme.of(context).brightness == Brightness.dark
      ? AppColors.dark
      : AppColors.light;
  Work get work => app.playWork!;
  MediaNode get track => app.queue[app.trackIdx];
  MediaNode? get _selectedTrack =>
      app.trackIdx >= 0 && app.trackIdx < app.queue.length ? track : null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appInForeground =
        lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _lastConv = app.conv;
    _lastAppPlaying = app.playing;
    _lastTrack = _selectedTrack;
    _lastUiStateSig = _uiStateSig;
    _setKeepScreenOn();
    _syncPlayerSnapshot();
    _buffering = AppPlayer.instance.player.state.buffering;
    _reconnecting = AppPlayer.instance.isReconnecting;
    app.addListener(_onAppStateChanged);
    _subs.add(
      AppPlayer.instance.position.listen((_) {
        if (!mounted) return;
        final positionMs =
            AppPlayer.instance.currentPositionPrecise.inMilliseconds;
        final nextLyricIdx = _lyricIdxAt(positionMs);
        final lyricChanged = nextLyricIdx != _currentLyricIdx();
        final secondChanged = positionMs ~/ 1000 != _pos;
        if (lyricChanged && _lyricAutoFollow) {
          // 滚动与高亮渐变同时开始，避免先切换样式再等待帧后定位。
          _transitionToRenderedLyric(nextLyricIdx);
        }
        _positionMs = positionMs;
        // 同一秒且高亮未变化时，不因毫秒级 tick 重建整页。
        if (secondChanged || lyricChanged) setState(() {});
        _maybeAutoScrollLyric();
      }),
    );
    _subs.add(
      AppPlayer.instance.duration.listen((d) {
        if (mounted) setState(() => _dur = d);
      }),
    );
    _subs.add(
      AppPlayer.instance.error.listen((e) {
        if (!mounted) return;
        app.playing = false;
        app.notify();
        setState(() {});
        _toast(
          appL10n.playerPageInitStateToast2((_friendlyPlayError(e)).toString()),
        );
      }),
    );
    _subs.add(
      AppPlayer.instance.reconnecting.listen((reconnecting) {
        if (!mounted || reconnecting == _reconnecting) return;
        setState(() => _reconnecting = reconnecting);
        if (reconnecting) _toast(appL10n.playerPageInitStateToast);
      }),
    );
    _subs.add(
      AppPlayer.instance.playing.listen((p) {
        if (p != app.playing) {
          app.playing = p;
          app.notify();
          if (mounted) setState(() {});
        }
      }),
    );
    _subs.add(
      AppPlayer.instance.buffering.listen((b) {
        if (mounted && b != _buffering) setState(() => _buffering = b);
      }),
    );
    _subs.add(
      AppPlayer.instance.buffer.listen((b) {
        if (mounted && b != _bufferedPos) setState(() => _bufferedPos = b);
      }),
    );
    _sleepTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _checkSleep(),
    );
    _applyVolume();
    // 重启恢复：有上次播放记录时打开并停在保存位置（默认暂停，不自动播放）
    final player = AppPlayer.instance;
    final explicitResume = app.consumePendingResumeSeconds();
    final needsOpen =
        app.queue.isNotEmpty &&
        (!player.opened ||
            player.openedUrl != (_localTrackPath(track) ?? track.url));
    if (!app.playing && needsOpen) {
      final resume = explicitResume ?? app.resumePosition;
      _restoreFuture = _restorePlayback(resume);
    } else if (needsOpen) {
      // 全局播放器可能仍打开着上一部作品；目标媒体不同也必须重新打开。
      _pendingResumeSeconds =
          explicitResume ?? (app.resumePosition > 0 ? app.resumePosition : 0);
      _openCurrent();
    } else if (explicitResume != null && explicitResume > 0) {
      // 同一首已打开且由续播入口显式指定了起点：仅此时跳到目标进度并继续播放。
      _restoreFuture = _resumeOpenedMedia(explicitResume);
    } else if (app.playing && !player.isNowPlaying) {
      // 同一首已打开但底层处于暂停状态（例如从作品页重新点开当前曲目）：直接恢复播放，不回跳进度。
      _restoreFuture = AppPlayer.instance.play();
    }
    LyricsHub.instance.addListener(_onLyricsChanged);
    LyricsHub.instance.bind(app);
    _onLyricsChanged();
  }

  Future<void> _restorePlayback(int resume) async {
    app.restoringPlaybackPosition = true;
    final queue = app.queue;
    final selectedTrack = track;
    final request = _openRequest + 1;
    bool isCurrent() =>
        mounted &&
        request == _openRequest &&
        identical(app.queue, queue) &&
        app.queue.isNotEmpty &&
        identical(track, selectedTrack);
    try {
      await _openCurrent(autoplay: false);
      if (!isCurrent() || !AppPlayer.instance.opened || resume <= 0) {
        return;
      }
      final target = Duration(seconds: resume);
      for (var attempt = 0; attempt < 2; attempt++) {
        if (!isCurrent()) return;
        try {
          await _player.seek(target);
        } catch (_) {}
        if ((AppPlayer.instance.currentPosition - resume).abs() <= 1) break;
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
      if (!isCurrent()) return;
      app.resumePosition = resume;
      app.savePlayPosition();
      if (mounted) setState(() => _positionMs = target.inMilliseconds);
    } finally {
      app.restoringPlaybackPosition = false;
    }
  }

  void _onLyricsChanged() {
    if (!mounted) return;
    setState(() {
      _lyricKeys.clear();
      _convCache.clear();
      _lastAutoIdx = -1;
      _lyricSearchIndex = 0;
      ++_lyricScrollToken;
    });
    _requestLyricAlignment();
  }

  @override
  void dispose() {
    _openRequest++;
    _restoreAndroidStatusBar();
    WidgetsBinding.instance.removeObserver(this);
    app.removeListener(_onAppStateChanged);
    LyricsHub.instance.removeListener(_onLyricsChanged);
    app.setDesktopLyricsTemporarilyHidden(false);
    unawaited(_screenOnChannel.invokeMethod<void>('setEnabled', false));
    for (final s in _subs) {
      s.cancel();
    }
    _sleepTimer?.cancel();
    _wideChromeTimer?.cancel();
    _wideCoverMenuTimer?.cancel();
    _lyricFollowTimer?.cancel();
    _lyricSearchCtrl.dispose();
    _lyricScroll.dispose();
    _pageCtrl.dispose();
    // 离开播放器页时保存播放位置（重启可恢复）
    app.persistPlaybackPosition(
      AppPlayer.instance.currentPosition,
      mediaOpened: AppPlayer.instance.opened,
      force: true,
    );
    super.dispose();
  }

  void _onAppStateChanged() {
    _setKeepScreenOn();
    final playingChanged = app.playing != _lastAppPlaying;
    _lastAppPlaying = app.playing;
    var needsRebuild = playingChanged;
    final selectedTrack = _selectedTrack;
    if (!identical(selectedTrack, _lastTrack)) {
      unawaited(AppPlayer.instance.clearLoop());
      _loopStartMs = null;
      _loopEndMs = null;
      _openRequest++;
      _lastTrack = selectedTrack;
      // 歌词由全局中枢随曲目变化更新。
      needsRebuild = true;
    }
    if (app.conv != _lastConv) {
      _lastConv = app.conv;
      _convCache.clear();
      _lastAutoIdx = -1;
      needsRebuild = true;
    }
    final uiStateSig = _uiStateSig;
    if (uiStateSig != _lastUiStateSig) {
      _lastUiStateSig = uiStateSig;
      needsRebuild = true;
    }
    if (needsRebuild && mounted) setState(() {});
  }

  /// 仅订阅播放器实际绘制的全局状态，避免无关的首页请求重绘播放器。
  String get _uiStateSig =>
      '${app.desktopLyricsOn}|${app.playMode}|${app.volume}|'
      '${app.volumeBoostLevel}|${app.sleepEndAt?.millisecondsSinceEpoch}|'
      '${app.playbackSeekBackwardSeconds}|${app.playbackSeekForwardSeconds}|'
      '${app.playbackSpeedEnabled}|${app.playbackRate}|'
      '${app.trackIdx}|${app.queue.length}|${app.playWork?.rj ?? ''}|'
      '${app.lyricsLibraryAuto}|${app.limiterOn}|${app.keepScreenOn}|'
      '${app.playWork?.ageKnown}|${app.playWork?.age}';

  void _syncPlayerSnapshot({bool rebuild = false}) {
    final positionMs = AppPlayer.instance.currentPositionPrecise.inMilliseconds;
    final duration = AppPlayer.instance.currentDuration;
    final buffered = AppPlayer.instance.currentBuffer;
    if (_positionMs == positionMs &&
        _dur == duration &&
        _bufferedPos == buffered) {
      return;
    }
    if (rebuild && mounted) {
      setState(() {
        _positionMs = positionMs;
        _dur = duration;
        _bufferedPos = buffered;
      });
      return;
    }
    _positionMs = positionMs;
    _dur = duration;
    _bufferedPos = buffered;
  }

  String? _localTrackPath(MediaNode node) {
    final work = app.currentWork;
    return work == null
        ? null
        : DownloadManager.instance.localPathFor(
            server: ApiService.resolveBase(app),
            work: work,
            node: node,
          );
  }

  Future<void> _openCurrent({bool autoplay = true}) async {
    final l10n = context.l10n;
    final request = ++_openRequest;
    final queue = app.queue;
    final selectedTrack = track;
    bool isCurrent() =>
        mounted &&
        request == _openRequest &&
        identical(app.queue, queue) &&
        app.queue.isNotEmpty &&
        identical(track, selectedTrack);
    final localPath = _localTrackPath(selectedTrack);
    final url = selectedTrack.url;
    if (localPath == null && (url == null || url.isEmpty)) {
      app.playing = false;
      app.notify();
      _toast(l10n.playerPageOpenCurrentToast);
      await AppPlayer.instance.stop();
      return;
    }
    if (mounted) setState(() => _opening = true);
    try {
      if (localPath != null) {
        await AppPlayer.instance.openLocalPath(localPath, autoplay: autoplay);
        if (!isCurrent()) return;
        _syncPlayerSnapshot(rebuild: true);
        _applyVolume();
        AppPlayer.instance.applyEqualizer(
          enabled: app.eqOn,
          gains: app.eqGains,
        );
      } else {
        await _openMedia(url!, autoplay: autoplay, isCurrent: isCurrent);
      }
      // 从历史/站点进度继续播放：只在本次进入播放器时应用，切歌不受影响。
      final resume = _pendingResumeSeconds;
      _pendingResumeSeconds = 0;
      if (autoplay && resume > 0 && isCurrent()) {
        await _applyPendingResume(resume, isCurrent: isCurrent);
      }
    } finally {
      if (isCurrent()) setState(() => _opening = false);
    }
  }

  /// 同一首媒体已打开时恢复进度并继续播放。
  Future<void> _resumeOpenedMedia(int resume) async {
    try {
      if ((AppPlayer.instance.currentPosition - resume).abs() > 1) {
        await _player.seek(Duration(seconds: resume));
      }
      await AppPlayer.instance.play();
    } catch (_) {
      // 打开失败交由播放器的常规重连处理。
    }
  }

  /// 打开媒体后跳到待恢复的位置；少数播放器首帧不稳定，重试一次。
  Future<void> _applyPendingResume(
    int resume, {
    required bool Function() isCurrent,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      if (!isCurrent()) return;
      try {
        await _player.seek(Duration(seconds: resume));
      } catch (_) {}
      if ((AppPlayer.instance.currentPosition - resume).abs() <= 1) break;
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    if (!isCurrent()) return;
    app.resumePosition = resume;
  }

  /// 打开媒体（失败自动重试一次）
  Future<void> _openMedia(
    String url, {
    required bool autoplay,
    required bool Function() isCurrent,
    int attempt = 1,
  }) async {
    if (!isCurrent()) return;
    final l10n = context.l10n;
    try {
      await AppPlayer.instance.openMediaUrl(url, autoplay: autoplay);
      if (!isCurrent()) return;
      _syncPlayerSnapshot(rebuild: true);
      _applyVolume();
      AppPlayer.instance.applyEqualizer(enabled: app.eqOn, gains: app.eqGains);
    } on TimeoutException {
      if (!isCurrent()) return;
      if (attempt < 2) {
        if (mounted) _toast(l10n.playerPageOpenMediaToast3);
        await Future.delayed(const Duration(seconds: 1));
        await _openMedia(
          url,
          autoplay: autoplay,
          isCurrent: isCurrent,
          attempt: attempt + 1,
        );
      } else {
        app.playing = false;
        app.notify();
        _toast(l10n.playerPageOpenMediaToast);
      }
    } catch (e) {
      if (!isCurrent()) return;
      if (attempt < 2) {
        if (mounted) _toast(l10n.playerPageOpenMediaToast2);
        await Future.delayed(const Duration(seconds: 1));
        await _openMedia(
          url,
          autoplay: autoplay,
          isCurrent: isCurrent,
          attempt: attempt + 1,
        );
      } else {
        app.playing = false;
        app.notify();
        _toast(
          l10n.playerPageOpenMediaToast4(
            (_friendlyPlayError(e.toString())).toString(),
          ),
        );
      }
    }
  }

  /// 把底层播放错误映射为可读提示（本地代理 401/403、网络不通等）
  String _friendlyPlayError(String e) {
    final s = e.toLowerCase();
    if (s.contains('upstream error 401') || s.contains('upstream error 403')) {
      return context.l10n.playerPageFriendlyPlayErrorText3;
    }
    if (s.contains('upstream error')) {
      return context.l10n.playerPageFriendlyPlayErrorText2;
    }
    if (s.contains('failed to open') || s.contains('connection refused')) {
      return context.l10n.playerPageFriendlyPlayErrorText4;
    }
    if (s.contains('127.0.0.1')) {
      return context.l10n.playerPageFriendlyPlayErrorText;
    }
    return e;
  }

  void _next({bool auto = false}) {
    if (app.queue.isEmpty || _switching) return;
    if (!auto && !app.hasNextTrack) {
      _toast(context.l10n.playerAlreadyLastTrack);
      return;
    }
    if (auto) {
      final now = DateTime.now();
      // mpv 加载新文件时可能残留触发一次 completed，2 秒内忽略
      if (_lastAutoNext != null &&
          now.difference(_lastAutoNext!) < const Duration(seconds: 2)) {
        return;
      }
      _lastAutoNext = now;
    }
    // 单曲循环：播完重播当前曲目
    if (auto && app.playMode == 2) {
      _restartCurrent();
      return;
    }
    // 列表播放：最后一首播完停止
    if (auto && app.playMode == 0 && app.trackIdx == app.queue.length - 1) {
      // 定时关闭「播放完毕」模式：列表播完自动停止并关闭
      if (app.sleepMode == 'end' && app.sleepPlayEndArmed) {
        SleepTimer.triggerNow(app);
        return;
      }
      app.playing = false;
      app.notify();
      setState(() {});
      _toast(context.l10n.playerPageNextToast);
      return;
    }
    _switching = true;
    app.trackIdx = (app.trackIdx + 1) % app.queue.length;
    _positionMs = 0;
    _dur = 0;
    _bufferedPos = 0;
    AppPlayer.instance.opened = false;
    app.notify();
    setState(() {});
    // 自动跳转（播放结束）不依赖 playing 状态，强制打开下一首；
    // 手动切歌时若处于暂停则只换曲目，不自动播放
    if (auto || app.playing) {
      _openCurrent().whenComplete(() => _switching = false);
    } else {
      _switching = false;
    }
  }

  Future<void> _restartCurrent() async {
    _positionMs = 0;
    _dur = 0;
    setState(() {});
    try {
      await _player.seek(Duration.zero);
      await _player.play();
    } catch (_) {
      // seek 失败则重新打开当前曲目
      AppPlayer.instance.opened = false;
      _openCurrent();
    }
  }

  void _jumpTo(int idx) {
    if (idx == app.trackIdx) return;
    if (app.queue.isEmpty || _switching) return;
    _switching = true;
    app.trackIdx = idx;
    _positionMs = 0;
    _dur = 0;
    _bufferedPos = 0;
    AppPlayer.instance.opened = false;
    app.notify();
    setState(() {});
    if (app.playing) {
      _openCurrent().whenComplete(() => _switching = false);
    } else {
      _switching = false;
    }
  }

  void _prev() {
    if (app.queue.isEmpty || _switching) return;
    if (!app.hasPreviousTrack) {
      _toast(context.l10n.playerAlreadyFirstTrack);
      return;
    }
    _switching = true;
    app.trackIdx--;
    _positionMs = 0;
    _dur = 0;
    _bufferedPos = 0;
    AppPlayer.instance.opened = false;
    app.notify();
    setState(() {});
    if (app.playing) {
      _openCurrent().whenComplete(() => _switching = false);
    } else {
      _switching = false;
    }
  }

  void _checkSleep() {
    final end = app.sleepEndAt;
    if (end == null) return;
    if (DateTime.now().isAfter(end)) {
      SleepTimer.check(app);
      if (mounted) {
        setState(() {});
        _toast(context.l10n.playerPageCheckSleepToast);
      }
      return;
    }
    SleepTimer.check(app);
    if (mounted) setState(() {});
  }

  int? _setLoopPoint(String point) {
    if (!_opened) return null;
    final ms = _positionMs;
    if (point == 'a') {
      _loopStartMs = ms;
    } else {
      _loopEndMs = ms;
    }
    setState(() {});
    return ms;
  }

  void _clearLoop() {
    _loopStartMs = null;
    _loopEndMs = null;
    unawaited(AppPlayer.instance.clearLoop());
    setState(() {});
  }

  void _startLoop() {
    final start = _loopStartMs;
    final end = _loopEndMs;
    if (start == null || end == null || end <= start) return;
    unawaited(
      AppPlayer.instance.startLoop(
        start: Duration(milliseconds: start),
        end: Duration(milliseconds: end),
      ),
    );
  }

  String _fmt(int s) =>
      '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';

  void _seekTo(Duration target) {
    _player.seek(target);
    setState(() => _positionMs = target.inMilliseconds);
    // 手动跳转（进度条/点歌词）后歌词立即跟随，不再等 3 秒
    _lyricAutoFollow = true;
    _lyricFollowTimer?.cancel();
    _lastAutoIdx = -1;
    _maybeAutoScrollLyric();
  }

  void _seekRelative(int delta) {
    final target = (_pos + delta).clamp(0, math.max(_dur, 1)).toInt();
    _player.seek(Duration(seconds: target));
    setState(() => _positionMs = target * 1000);
  }

  void _setVolumeMax(int max) {
    final p = _player.platform;
    if (p is NativePlayer) {
      unawaited(p.setProperty('volume-max', '$max'));
    }
  }

  void _applyVolume() {
    _setVolumeMax(app.volumeMax);
    unawaited(_player.setVolume(app.volume));
  }

  void _toggleBoost() {
    app.cycleVolumeBoost();
    _applyVolume();
    setState(() {});
  }

  Future<void> _togglePlayback() async {
    await _restoreFuture;
    if (!mounted) return;
    // 先切换界面状态再下发命令：底层正在重连或命令排队时，按钮也要立即响应。
    final wasPlaying = app.playing;
    app.playing = !wasPlaying;
    app.notify();
    if (mounted) setState(() {});
    try {
      if (wasPlaying) {
        await AppPlayer.instance.pause();
      } else if (_opened) {
        final resume = app.resumePosition;
        final current = AppPlayer.instance.currentPosition;
        if (resume > current + 1) {
          try {
            await _player.seek(Duration(seconds: resume));
          } catch (_) {}
        }
        await AppPlayer.instance.play();
      } else {
        await _openCurrent();
      }
    } catch (_) {
      app.playing = wasPlaying;
      app.notify();
      if (mounted) setState(() {});
    }
  }

  LogicalKeyboardKey _shortcutKey(int keyId, LogicalKeyboardKey fallback) =>
      LogicalKeyboardKey.findKeyByKeyId(keyId) ?? fallback;

  void _setWideLayoutActive(bool active) {
    if (_wideLayoutActive == active) {
      _syncWideAndroidDesktopLyrics();
      return;
    }
    _wideLayoutActive = active;
    _syncWideAndroidDesktopLyrics();
    if (active) {
      _showWideChrome();
      return;
    }
    _wideChromeTimer?.cancel();
    _wideCoverMenuTimer?.cancel();
    if (_wideChromeVisible && !_wideCoverMenuVisible) return;
    setState(() {
      _wideChromeVisible = true;
      _wideCoverMenuVisible = false;
    });
  }

  void _showWideChrome() {
    _wideChromeTimer?.cancel();
    if (!_wideChromeVisible && mounted) {
      setState(() => _wideChromeVisible = true);
    }
    _wideChromeTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _wideLayoutActive) {
        setState(() => _wideChromeVisible = false);
      }
    });
  }

  void _showWideCoverMenu() {
    _wideCoverMenuTimer?.cancel();
    setState(() => _wideCoverMenuVisible = true);
    _wideCoverMenuTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _wideLayoutActive) {
        setState(() => _wideCoverMenuVisible = false);
      }
    });
  }

  void _hideWideCoverMenu() {
    _wideCoverMenuTimer?.cancel();
    if (_wideCoverMenuVisible) {
      setState(() => _wideCoverMenuVisible = false);
    }
  }

  void _runWideCoverAction(VoidCallback action) {
    _hideWideCoverMenu();
    action();
  }

  void _syncWideAndroidDesktopLyrics() {
    app.setDesktopLyricsTemporarilyHidden(
      Platform.isAndroid && _wideLayoutActive && _appInForeground,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appInForeground = state == AppLifecycleState.resumed;
    _setKeepScreenOn();
    _syncWideAndroidDesktopLyrics();
  }

  void _syncAndroidLandscapeStatusBar(Size size) {
    final hide = Platform.isAndroid && size.width > size.height;
    if (_androidLandscapeStatusBarHidden == hide) return;
    _androidLandscapeStatusBarHidden = hide;
    unawaited(
      hide
          ? SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky)
          : SystemChrome.setEnabledSystemUIMode(
              SystemUiMode.manual,
              overlays: SystemUiOverlay.values,
            ),
    );
  }

  void _restoreAndroidStatusBar() {
    if (!_androidLandscapeStatusBarHidden) return;
    _androidLandscapeStatusBarHidden = false;
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: SystemUiOverlay.values,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncAndroidLandscapeStatusBar(media.size);
    });
    final wideMobile =
        (Platform.isAndroid || Platform.isIOS) &&
        media.size.height > 0 &&
        media.size.width / media.size.height >= 2;
    // 系统安全区未必包含屏幕圆角。长屏手机额外保留圆角余量，
    // 两侧使用相同边距，让刘海位于任意一侧时内容仍保持居中。
    final cornerInset = (media.size.shortestSide * .09).clamp(28.0, 44.0);
    final wideSideInset = math.max(
      cornerInset,
      math.max(media.viewPadding.left, media.viewPadding.right),
    );
    final w = app.playWork;
    if (w == null || app.queue.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _setWideLayoutActive(false);
      });
      return Scaffold(
        backgroundColor: p.bg,
        body: Center(
          child: Text(
            context.l10n.playerPageBuildText,
            style: TextStyle(fontSize: 14, color: p.dim),
          ),
        ),
      );
    }
    return CallbackShortcuts(
      bindings: {
        SingleActivator(
          _shortcutKey(app.playbackToggleShortcutKey, LogicalKeyboardKey.space),
        ): () {
          unawaited(_togglePlayback());
        },
        SingleActivator(
          _shortcutKey(
            app.playbackPreviousShortcutKey,
            LogicalKeyboardKey.pageUp,
          ),
        ): _prev,
        SingleActivator(
          _shortcutKey(
            app.playbackNextShortcutKey,
            LogicalKeyboardKey.pageDown,
          ),
        ): _next,
        SingleActivator(
          _shortcutKey(
            app.playbackSeekBackwardShortcutKey,
            LogicalKeyboardKey.arrowLeft,
          ),
        ): () =>
            _seekRelative(-app.playbackSeekBackwardSeconds),
        SingleActivator(
          _shortcutKey(
            app.playbackSeekForwardShortcutKey,
            LogicalKeyboardKey.arrowRight,
          ),
        ): () =>
            _seekRelative(app.playbackSeekForwardSeconds),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: p.bg,
          body: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        radius: 1.3,
                        colors: [
                          p.accent.withValues(alpha: .16),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                minimum: wideMobile
                    ? EdgeInsets.fromLTRB(wideSideInset, 12, wideSideInset, 12)
                    : EdgeInsets.zero,
                child: LayoutBuilder(
                  builder: (context, c) {
                    final screenSize = MediaQuery.sizeOf(context);
                    final useWideLayout =
                        screenSize.height > 0 &&
                        screenSize.width / screenSize.height >= 2;
                    final routeIsCurrent =
                        ModalRoute.of(context)?.isCurrent ?? true;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) {
                        _setWideLayoutActive(useWideLayout && routeIsCurrent);
                      }
                    });
                    if (useWideLayout) return _wideLandscape();
                    if (c.maxWidth >= 700) return _landscape();
                    return _portrait();
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------- 竖屏：左滑进歌词页，右滑回封面页 ----------
  Widget _portrait() {
    return ScrollConfiguration(
      behavior: const _PlayerPageScrollBehavior(),
      child: PageView(
        controller: _pageCtrl,
        onPageChanged: _onPlayerPageChanged,
        children: [
          Column(
            children: [
              _topBar(showControls: false),
              Expanded(child: _coverBody(alignLeft: false)),
            ],
          ),
          _lyricsPanel(showTopBar: true),
        ],
      ),
    );
  }

  void _onPlayerPageChanged(int page) {
    if (page != 1) return;
    // PageView 保留歌词页的 ScrollPosition。重新进入时必须以当前播放行
    // 为准，不能把上次离开时的 offset 当成已经完成的自动定位。
    _lyricAutoFollow = true;
    _lyricFollowTimer?.cancel();
    _lastAutoIdx = -1;
    _requestLyricAlignment(animated: false, force: true);
  }

  // ---------- 横屏：左封面上 + 下控件，右歌词 ----------
  Widget _landscape() {
    return Column(
      children: [
        _topBar(showControls: true),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 5, child: _coverBody(alignLeft: true)),
              VerticalDivider(width: 1, thickness: 1, color: p.line),
              Expanded(flex: 6, child: _lyricsPanel(showTopBar: false)),
            ],
          ),
        ),
      ],
    );
  }

  // ---------- 超宽横屏（宽高比 >= 2:1）：左封面，右信息与歌词 ----------
  Widget _wideLandscape() {
    final size = MediaQuery.sizeOf(context);
    final horizontalInset = (size.width * .045).clamp(24.0, 80.0);
    final columnGap = (size.width * .035).clamp(24.0, 64.0);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _showWideChrome(),
      onPointerHover: (_) => _showWideChrome(),
      child: Stack(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalInset,
              24,
              horizontalInset,
              20,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 9, child: _wideCoverColumn()),
                SizedBox(width: columnGap),
                Expanded(flex: 11, child: _wideInfoColumn()),
              ],
            ),
          ),
          Positioned(
            left: 8,
            top: 4,
            child: _wideChromeButton(
              visible: _wideChromeVisible,
              tooltip: context.l10n.back,
              icon: Icons.arrow_back,
              onPressed: () => Navigator.pop(context),
            ),
          ),
          Positioned(
            right: 8,
            top: 4,
            child: _wideChromeButton(
              visible: _wideChromeVisible,
              tooltip: context.l10n.more,
              icon: Icons.more_horiz,
              onPressed: _showLyricSettings,
            ),
          ),
        ],
      ),
    );
  }

  Widget _wideChromeButton({
    required bool visible,
    required String tooltip,
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: Material(
          color: p.surface.withValues(alpha: .72),
          shape: const CircleBorder(),
          child: IconButton(
            tooltip: tooltip,
            onPressed: onPressed,
            icon: Icon(icon, size: 24, color: p.text),
          ),
        ),
      ),
    );
  }

  Widget _wideCoverColumn() {
    return LayoutBuilder(
      builder: (context, c) {
        final coverSize = math.min(
          c.maxWidth * .86,
          math.max(0.0, c.maxHeight - 74),
        );
        return Column(
          children: [
            Expanded(
              child: Center(
                child: SizedBox.square(
                  dimension: coverSize,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: _wideCoverMenuVisible
                        ? _wideCoverMenu(coverSize)
                        : GestureDetector(
                            key: const ValueKey('wide-cover'),
                            onTap: _showWideCoverMenu,
                            child: CoverArt(work: work, radius: 18),
                          ),
                  ),
                ),
              ),
            ),
            _buildProgressBar(
              activeColor: p.text,
              height: 58,
              showThumb: false,
            ),
          ],
        );
      },
    );
  }

  Widget _wideCoverMenu(double size) {
    final actions = <(IconData, String, VoidCallback)>[
      (
        Icons.article_outlined,
        context.l10n.workDetails,
        () => Navigator.of(context).push(buildWorkRoute(app, work)),
      ),
      (Icons.queue_music, context.l10n.playlist, _showQueue),
      (
        Icons.equalizer_outlined,
        context.l10n.equalizer,
        () => showEqSheet(context, app),
      ),
      (
        Icons.timer_outlined,
        context.l10n.sleepTimer,
        () => showSleepSheet(context, app),
      ),
      (
        Icons.graphic_eq,
        context.l10n.audioTools,
        () => showAudioToolsSheet(
          context,
          app,
          loopStartMs: _loopStartMs,
          loopEndMs: _loopEndMs,
          onSetLoop: _setLoopPoint,
          onStartLoop: _startLoop,
          onClearLoop: _clearLoop,
        ),
      ),
      if (app.playbackSpeedEnabled)
        (
          Icons.speed,
          context.l10n.playbackSpeed,
          () => showPlaybackSpeedSheet(context, app),
        ),
    ];
    return Material(
      key: const ValueKey('wide-cover-menu'),
      color: p.surface.withValues(alpha: .9),
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < actions.length; i++) ...[
            Expanded(
              child: InkWell(
                onTap: () => _runWideCoverAction(actions[i].$3),
                child: Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        actions[i].$1,
                        size: size < 230 ? 18 : 21,
                        color: p.text,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        actions[i].$2,
                        style: TextStyle(
                          color: p.text,
                          fontSize: size < 230 ? 12.5 : 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (i != actions.length - 1)
              Divider(height: 1, indent: 24, endIndent: 24, color: p.line),
          ],
        ],
      ),
    );
  }

  Widget _wideInfoColumn() {
    final title = track.title.replaceAll(
      RegExp(r'\.(mp3|wav|flac|m4a|aac|ogg|opus)$'),
      '',
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 22),
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: p.text,
            fontSize: 24,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          '${work.title} · ${work.circle}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: p.muted, fontSize: 13),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: _wideLyricsPanel(),
          ),
        ),
        SizedBox(
          height: 58,
          child: LayoutBuilder(
            builder: (context, c) {
              final compact = c.maxWidth < 360;
              final sideButtonSize = compact ? 40.0 : 48.0;
              return Row(
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '${_fmt(_pos)}/${_dur > 0 ? _fmt(_dur) : '--:--'}',
                        style: TextStyle(color: p.muted, fontSize: 16),
                      ),
                    ),
                  ),
                  if (!compact)
                    IconButton(
                      onPressed: _cyclePlayMode,
                      tooltip: _playModeLabel,
                      icon: Icon(
                        app.playMode == 1
                            ? Icons.repeat
                            : app.playMode == 2
                            ? Icons.repeat_one
                            : Icons.playlist_play,
                        size: 21,
                        color: app.playMode == 0 ? p.dim : p.accent,
                      ),
                    ),
                  SizedBox.square(
                    dimension: sideButtonSize,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      onPressed: _prev,
                      icon: Icon(Icons.skip_previous, size: 30, color: p.text),
                    ),
                  ),
                  const SizedBox(width: 5),
                  SizedBox.square(
                    dimension: compact ? 52 : 58,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: p.text,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: p.text.withValues(alpha: .14),
                            blurRadius: 24,
                          ),
                        ],
                      ),
                      child: IconButton(
                        onPressed: _togglePlayback,
                        icon: Icon(
                          app.playing ? Icons.pause : Icons.play_arrow,
                          size: 34,
                          color: p.bg,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  SizedBox.square(
                    dimension: sideButtonSize,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      onPressed: _next,
                      icon: Icon(Icons.skip_next, size: 30, color: p.text),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _wideLyricsPanel() {
    if (_lyrics.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Text(
          LyricsHub.instance.loading
              ? context.l10n.playerPageLyricsPanelText
              : context.l10n.playerPageWideLyricsPanelText,
          style: TextStyle(fontSize: 14, color: p.dim),
        ),
      );
    }
    return Stack(
      children: [
        LayoutBuilder(
          builder: (context, c) {
            _trackLyricViewport(
              Size(c.maxWidth, c.maxHeight),
              isWide: true,
            );
            return ScrollConfiguration(
              behavior: ScrollConfiguration.of(
                context,
              ).copyWith(scrollbars: false),
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.transparent,
                    Color(0x40FFFFFF),
                    Colors.white,
                    Colors.white,
                    Color(0x40FFFFFF),
                    Colors.transparent,
                    Colors.transparent,
                  ],
                  stops: [0, .06, .18, .34, .66, .82, .94, 1],
                ).createShader(bounds),
                child: _buildLyricScrollView(
                  viewportHeight: c.maxHeight,
                  isWide: true,
                ),
              ),
            );
          },
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: _buildLyricSearchOverlay(),
        ),
      ],
    );
  }

  Widget _buildLyricScrollView({
    required double viewportHeight,
    required bool isWide,
  }) {
    final currentIdx = _currentLyricIdx();
    final query = _lyricSearchCtrl.text.trim().toLowerCase();
    final matches = _lyricSearchMatches;
    final activeIdx = matches.isEmpty
        ? -1
        : matches[_lyricSearchIndex.clamp(0, matches.length - 1)];
    final edgeSpace = math.max(viewportHeight * .5, 40.0);
    return NotificationListener<ScrollNotification>(
      onNotification: _handleLyricScrollNotification,
      child: SmoothSingleChildScrollView(
        controller: _lyricScroll,
        child: Column(
          children: [
            SizedBox(height: edgeSpace),
            for (var i = 0; i < _lyrics.length; i++)
              SizedBox(
                width: double.infinity,
                child: InkWell(
                  key: _lyricKeys.putIfAbsent(i, GlobalKey.new),
                  onTap: () => _seekTo(
                    Duration(
                      milliseconds: math.max(
                        0,
                        _lyrics[i].timeMs + _lrcOffsetMs,
                      ),
                    ),
                  ),
                  child: Container(
                    color: i == activeIdx
                        ? p.accent.withValues(alpha: .10)
                        : Colors.transparent,
                    padding: EdgeInsets.symmetric(
                      vertical: 7,
                      horizontal: isWide ? 0 : 20,
                    ),
                    child: _buildLyricLineText(
                      _displayLyric(_lyrics[i]),
                      current: i == currentIdx,
                      isWide: isWide,
                      highlight: query,
                    ),
                  ),
                ),
              ),
            SizedBox(height: edgeSpace),
          ],
        ),
      ),
    );
  }

  List<int> get _lyricSearchMatches {
    final query = _lyricSearchCtrl.text.trim().toLowerCase();
    if (query.isEmpty) return const [];
    return [
      for (var i = 0; i < _lyrics.length; i++)
        if (_displayLyric(_lyrics[i]).toLowerCase().contains(query)) i,
    ];
  }

  void _onLyricSearchChanged(String _) {
    final matches = _lyricSearchMatches;
    setState(() => _lyricSearchIndex = 0);
    if (matches.isNotEmpty) _scrollToLyricIndex(matches.first);
  }

  void _stepLyricSearch(int delta) {
    final matches = _lyricSearchMatches;
    if (matches.isEmpty) return;
    final next = (_lyricSearchIndex + delta) % matches.length;
    final index = next < 0 ? next + matches.length : next;
    setState(() => _lyricSearchIndex = index);
    _scrollToLyricIndex(matches[index]);
  }

  void _closeLyricSearch() {
    _lyricSearchCtrl.clear();
    _lyricSearchIndex = 0;
    _lyricAutoFollow = true;
    _lyricFollowTimer?.cancel();
    _lastAutoIdx = -1;
    _requestLyricAlignment(force: true);
  }

  /// 搜索跳转只手动画布，不改变播放进度；返回播放时自动跟随恢复。
  void _scrollToLyricIndex(int index) {
    _lyricAutoFollow = false;
    _lyricFollowTimer?.cancel();
    ++_lyricScrollToken;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _renderedLyricTarget(index);
      if (target != null) unawaited(_animateLyricTo(target));
    });
  }

  void _toggleLyricSearch() {
    setState(() {
      _lyricSearchOpen = !_lyricSearchOpen;
      if (_lyricSearchOpen) {
        _lyricSearchIndex = 0;
      } else {
        _closeLyricSearch();
      }
    });
  }

  Widget _buildLyricSearchOverlay() {
    final total = _lyricSearchMatches.length;
    final current = total == 0 ? 0 : _lyricSearchIndex.clamp(0, total - 1) + 1;
    return _ExpandableLyricSearchBar(
      open: _lyricSearchOpen,
      hasLyrics: _lyrics.isNotEmpty,
      controller: _lyricSearchCtrl,
      matchCurrent: current,
      matchTotal: total,
      palette: p,
      searchTooltip: context.l10n.playerLyricsSearch,
      searchHint: context.l10n.playerLyricsSearchHint,
      onOpen: _toggleLyricSearch,
      onClose: () => setState(() {
        _lyricSearchOpen = false;
        _closeLyricSearch();
      }),
      onChanged: _onLyricSearchChanged,
      onPrevious: () => _stepLyricSearch(-1),
      onNext: () => _stepLyricSearch(1),
    );
  }

  Widget _buildLyricLineText(
    String text, {
    required bool current,
    required bool isWide,
    String highlight = '',
  }) {
    final alignment = isWide ? Alignment.centerLeft : Alignment.center;
    final textAlign = isWide ? TextAlign.start : TextAlign.center;
    final activeStyle = TextStyle(
      fontFamily: kAppFontFamily,
      fontSize: isWide ? 18 : 16,
      fontWeight: FontWeight.w700,
      color: p.text,
    );
    final inactiveStyle = TextStyle(
      fontFamily: kAppFontFamily,
      fontSize: isWide ? 15 : 14.5,
      fontWeight: FontWeight.normal,
      color: p.dim,
    );
    final lineStyle = current ? activeStyle : inactiveStyle;
    return Stack(
      alignment: alignment,
      children: [
        // 每一行始终按高亮样式预留空间，切换高亮时行高和换行不变。
        ExcludeSemantics(
          child: Opacity(
            opacity: 0,
            child: Text(text, textAlign: textAlign, style: activeStyle),
          ),
        ),
        AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          style: lineStyle,
          child: Text.rich(
            TextSpan(children: _highlightSpans(text, highlight, lineStyle)),
            textAlign: textAlign,
          ),
        ),
      ],
    );
  }

  List<TextSpan> _highlightSpans(String text, String query, TextStyle style) {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return [TextSpan(text: text)];
    final lower = text.toLowerCase();
    final spans = <TextSpan>[];
    var start = 0;
    while (true) {
      final hit = lower.indexOf(needle, start);
      if (hit < 0) {
        if (start < text.length) {
          spans.add(TextSpan(text: text.substring(start)));
        }
        break;
      }
      if (hit > start) {
        spans.add(TextSpan(text: text.substring(start, hit)));
      }
      spans.add(
        TextSpan(
          text: text.substring(hit, hit + needle.length),
          style: style.copyWith(
            color: p.text,
            backgroundColor: p.accent.withValues(alpha: .28),
          ),
        ),
      );
      start = hit + needle.length;
    }
    return spans;
  }

  bool _handleLyricScrollNotification(ScrollNotification notification) {
    final userDriven =
        notification is ScrollStartNotification &&
            notification.dragDetails != null ||
        notification is ScrollUpdateNotification &&
            notification.dragDetails != null ||
        notification is OverscrollNotification &&
            notification.dragDetails != null;
    if (userDriven) _onLyricUserScroll();
    return false;
  }

  void _trackLyricViewport(Size size, {required bool isWide}) {
    final changed =
        (_lyricViewportSize.width - size.width).abs() > .5 ||
        (_lyricViewportSize.height - size.height).abs() > .5 ||
        _lyricViewportIsWide != isWide;
    if (changed) {
      _lyricViewportSize = size;
      _lyricViewportIsWide = isWide;
      _lastAutoIdx = -1;
    }
    if (changed || _lastAutoIdx < 0) {
      _requestLyricAlignment(animated: false, force: true);
    }
  }

  Widget _topBar({bool showControls = true, bool showFileName = false}) {
    return SizedBox(
      height: kMinInteractiveDimension,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.keyboard_arrow_down, size: 26),
            ),
          ),
          if (showFileName)
            // 文件名过长时横向滚动；两侧留出返回与更多按钮的位置
            Positioned(
              left: 100,
              right: 100,
              top: 0,
              bottom: 0,
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: _MarqueeText(
                  text: track.title.replaceAll(
                    RegExp(r'\.(mp3|wav|flac|m4a|aac|ogg|opus)$'),
                    '',
                  ),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            )
          else
            Text(
              context.l10n.playerPageTopBarText,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          // 桌面歌词/更多仅出现在歌词页右上（封面页通过左右滑动进入歌词页）
          if (showControls)
            Align(
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    onPressed: _toggleDesktopLyrics,
                    tooltip: context.l10n.desktopLyrics,
                    icon: Icon(
                      app.desktopLyricsOn
                          ? Icons.lyrics
                          : Icons.lyrics_outlined,
                      size: 22,
                      color: app.desktopLyricsOn ? p.accent : null,
                    ),
                  ),
                  IconButton(
                    onPressed: _showLyricSettings,
                    icon: const Icon(Icons.more_horiz, size: 22),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _toggleDesktopLyrics() async {
    final l10n = context.l10n;
    if (!app.desktopLyricsOn && Platform.isAndroid) {
      final ok = await AndroidLyricsOverlay.instance.requestPermission();
      if (!ok) {
        if (mounted) _toast(l10n.playerPageToggleDesktopLyricsToast);
        return; // 保持关闭
      }
    }
    app.setDesktopLyricsOn(!app.desktopLyricsOn);
    LyricsHub.instance.refreshOverlay();
  }

  Widget _coverBody({required bool alignLeft}) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: alignLeft ? 24 : 20),
      child: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (ctx, c) {
                final size = math.min(c.maxWidth * 0.8, c.maxHeight * 0.9);
                const btn = 44.0;
                const edgePad = 10.0;
                // 按钮中心贴近窗口左右边缘时的偏移
                final edgeOffset = c.maxWidth / 2 - edgePad - btn / 2;
                // 封面上的最小落点（靠近封面左右边）
                final minOffset = size * 0.34;
                // 按钮刚好在封面外侧时需要的偏移
                final clearOffset = size / 2 + 16;
                final t = ((edgeOffset - minOffset) / (clearOffset - minOffset))
                    .clamp(0.0, 1.0);
                final offset = minOffset + (edgeOffset - minOffset) * t;
                final half = math.max(c.maxWidth / 2, 1.0);
                final ax = (offset / half).clamp(0.0, 1.0);
                final cover = SizedBox(
                  width: size,
                  height: size,
                  child: CoverArt(work: work, radius: 14),
                );
                final left = _seekCircle(
                  Icons.replay,
                  app.playbackSeekBackwardSeconds,
                  context.l10n.seekBackward,
                  () => _seekRelative(-app.playbackSeekBackwardSeconds),
                );
                final right = _seekCircle(
                  Icons.rotate_right,
                  app.playbackSeekForwardSeconds,
                  context.l10n.seekForward,
                  () => _seekRelative(app.playbackSeekForwardSeconds),
                );
                return SizedBox(
                  width: c.maxWidth,
                  height: size,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      cover,
                      AnimatedAlign(
                        alignment: Alignment(-ax, 0),
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        child: left,
                      ),
                      AnimatedAlign(
                        alignment: Alignment(ax, 0),
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        child: right,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          Text(
            track.title.replaceAll(
              RegExp(r'\.(mp3|wav|flac|m4a|aac|ogg|opus)$'),
              '',
            ),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            '${work.title} · ${work.circle}',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: p.muted),
          ),
          const SizedBox(height: 10),
          _buildProgressBar(
            activeColor: p.accent,
            height: 28,
            showThumb: true,
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(_fmt(_pos), style: TextStyle(fontSize: 11, color: p.dim)),
              Text(
                _dur > 0 ? _fmt(_dur) : '--:--',
                style: TextStyle(fontSize: 11, color: p.dim),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _controls(),
          const SizedBox(height: 2),
          _volumeControl(),
          const SizedBox(height: 10),
          _utils(),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  Widget _controls() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // 播放模式：列表播放 -> 循环播放 -> 单曲循环 -> 列表播放
        IconButton(
          onPressed: _cyclePlayMode,
          icon: Icon(
            app.playMode == 1
                ? Icons.repeat
                : app.playMode == 2
                ? Icons.repeat_one
                : Icons.playlist_play,
            size: 20,
          ),
          color: app.playMode == 0 ? p.dim : p.accent,
          tooltip: _playModeLabel,
        ),
        IconButton(
          onPressed: _prev,
          icon: const Icon(Icons.skip_previous, size: 26),
          color: p.text,
        ),
        const SizedBox(width: 6),
        Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              colors: [p.accent, p.accent2],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            boxShadow: [
              BoxShadow(color: p.accent.withValues(alpha: .3), blurRadius: 30),
            ],
          ),
          child: IconButton(
            onPressed: _togglePlayback,
            icon: Icon(
              app.playing ? Icons.pause : Icons.play_arrow,
              size: 30,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(width: 6),
        IconButton(
          onPressed: _next,
          icon: const Icon(Icons.skip_next, size: 26),
          color: p.text,
        ),
        // 播放列表
        IconButton(
          onPressed: _showQueue,
          icon: const Icon(Icons.queue_music, size: 20),
          color: p.dim,
          tooltip: context.l10n.playlist,
        ),
      ],
    );
  }

  String get _playModeLabel => switch (app.playMode) {
    1 => context.l10n.playerPagePlayModeLabelText,
    2 => context.l10n.playerPagePlayModeLabelText2,
    _ => context.l10n.playerPagePlayModeLabelText3,
  };

  void _cyclePlayMode() {
    app.playMode = (app.playMode + 1) % 3;
    app.notify();
    setState(() {});
    _toast(_playModeLabel);
  }

  void _showQueue() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => PlaybackQueueSheet(
        app: app,
        onSelectTrack: (index) {
          Navigator.pop(context);
          _jumpTo(index);
        },
      ),
    );
  }

  Widget _volumeControl() {
    final max = app.volumeMax.toDouble();
    final v = app.volume.clamp(0, max).toDouble();
    final boostColor = app.volumeBoostLevel == 2
        ? Colors.orange
        : app.volumeBoost
        ? p.accent
        : p.muted;
    return Row(
      children: [
        Icon(
          app.volume <= 0
              ? Icons.volume_off
              : app.volume < 55
              ? Icons.volume_down
              : Icons.volume_up,
          size: 17,
          color: p.dim,
        ),
        Expanded(
          child: SizedBox(
            height: 30,
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
              ),
              child: Slider(
                value: v,
                max: max,
                activeColor: p.accent,
                inactiveColor: p.track,
                onChanged: (nv) {
                  app.setVolume(nv);
                  unawaited(_player.setVolume(nv));
                },
              ),
            ),
          ),
        ),
        SizedBox(
          width: 30,
          child: Text(
            '${v.round()}',
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 11.5, color: p.dim),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          onPressed: app.limiterOn ? null : _toggleBoost,
          tooltip: app.volumeBoostLevel == 2
              ? context.l10n.playerPageVolumeControlTooltip3
              : app.volumeBoostLevel == 1
              ? context.l10n.playerPageVolumeControlTooltip
              : context.l10n.playerPageVolumeControlTooltip2,
          style: IconButton.styleFrom(
            foregroundColor: boostColor,
            backgroundColor: app.volumeBoost
                ? boostColor.withValues(alpha: .12)
                : p.surface2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          icon: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.volume_up_rounded, size: 18),
              const SizedBox(height: 3),
              Text(
                '${context.l10n.playerLoudnessBoostLabel}${app.volumeBoostLevel == 2 ? '+' : ''}',
                style: TextStyle(fontSize: 10, color: boostColor),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _seekCircle(
    IconData icon,
    int seconds,
    String label,
    VoidCallback onTap,
  ) {
    final color = p.text.withValues(alpha: .75);
    return Tooltip(
      message: context.l10n.playerPageSeekCircleMessage(
        (label).toString(),
        (seconds).toString(),
      ),
      child: Material(
        color: p.surface2.withValues(alpha: .5),
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(icon, size: 32, color: color),
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    '$seconds',
                    style: TextStyle(
                      fontSize: 10,
                      height: 1,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _utils() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: [
        _util(
          Icons.article_outlined,
          context.l10n.workDetails,
          () => Navigator.of(context).push(buildWorkRoute(app, work)),
        ),
        _util(
          Icons.equalizer_outlined,
          context.l10n.equalizer,
          () => showEqSheet(context, app),
        ),
        _util(
          Icons.tune,
          context.l10n.audioTools,
          () => showAudioToolsSheet(
            context,
            app,
            loopStartMs: _loopStartMs,
            loopEndMs: _loopEndMs,
            onSetLoop: _setLoopPoint,
            onStartLoop: _startLoop,
            onClearLoop: _clearLoop,
          ),
        ),
        if (app.playbackSpeedEnabled)
          _util(
            Icons.speed,
            '${app.playbackRate}×',
            () => showPlaybackSpeedSheet(context, app),
          ),
        _util(
          Icons.timer_outlined,
          app.sleepEndAt != null
              ? context.l10n.playerPageUtilsUtil2
              : context.l10n.playerPageUtilsUtil,
          () => showSleepSheet(context, app),
        ),
      ],
    );
  }

  void _setKeepScreenOn() {
    if (!Platform.isAndroid) return;
    unawaited(
      _screenOnChannel.invokeMethod<void>(
        'setEnabled',
        app.keepScreenOn && app.playing && _appInForeground,
      ),
    );
  }

  Widget _util(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Column(
        children: [
          Icon(icon, size: 18, color: p.muted),
          const SizedBox(height: 3),
          Text(label, style: TextStyle(fontSize: 10, color: p.muted)),
        ],
      ),
    );
  }

  // ---------- 歌词页（仅歌词与歌词控件，无翻译） ----------
  Widget _lyricsPanel({required bool showTopBar}) {
    return Column(
      children: [
        if (showTopBar) _topBar(showControls: true, showFileName: true),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: _lyrics.isEmpty
                    ? Center(
                        child: Text(
                          LyricsHub.instance.loading
                              ? context.l10n.playerPageLyricsPanelText
                              : context.l10n.playerPageWideLyricsPanelText,
                          style: TextStyle(fontSize: 13, color: p.dim),
                        ),
                      )
                    : LayoutBuilder(
                        builder: (ctx, c) {
                          final h = c.maxHeight;
                          _trackLyricViewport(
                            Size(c.maxWidth, h * 0.6),
                            isWide: false,
                          );
                          return Stack(
                            children: [
                              // 歌词仅在垂直居中的 60% 面积内展示（上下各 20% 留白）
                              Positioned(
                                top: h * 0.2,
                                left: 0,
                                right: 0,
                                height: h * 0.6,
                                child: ShaderMask(
                                  blendMode: BlendMode.dstIn,
                                  shaderCallback: (bounds) => LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: const [
                                      Colors.transparent,
                                      Colors.white,
                                      Colors.white,
                                      Colors.transparent,
                                    ],
                                    stops: const [0.0, 0.14, 0.86, 1.0],
                                  ).createShader(bounds),
                                  child: _buildLyricScrollView(
                                    viewportHeight: h * 0.6,
                                    isWide: false,
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
              ),
              Positioned(
                top: 8,
                left: 14,
                right: 14,
                child: _buildLyricSearchOverlay(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ---------- 歌词设置（顶部「更多」按钮） ----------
  void _showLyricSettings() {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
          child: StatefulBuilder(
            builder: (ctx, setDlg) => SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.lyrics_outlined, size: 18, color: p.accent),
                      const SizedBox(width: 8),
                      Text(
                        context.l10n.playerPageShowLyricSettingsText3,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: p.text,
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: () => Navigator.pop(ctx),
                        child: Icon(Icons.close, size: 18, color: p.dim),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    context.l10n.playerPageShowLyricSettingsText2,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: p.muted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _convPill(ctx, setDlg, 'orig', context.l10n.close),
                      const SizedBox(width: 8),
                      _convPill(
                        ctx,
                        setDlg,
                        'tw',
                        context.l10n.simplifiedToTraditional,
                      ),
                      const SizedBox(width: 8),
                      _convPill(
                        ctx,
                        setDlg,
                        'zh',
                        context.l10n.traditionalToSimplified,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _lyricSwitchTile(
                    icon: Icons.filter_alt_outlined,
                    title: context.l10n.lyricsSkipEmpty,
                    sub: context.l10n.lyricsSkipEmptyDescription,
                    value: app.lyricsSkipEmpty,
                    onChanged: (value) {
                      app.setLyricsSkipEmpty(value);
                      setDlg(() {});
                    },
                  ),
                  Row(
                    children: [
                      Text(
                        context.l10n.playerPageShowLyricSettingsText4,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: p.muted,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${_lrcOffsetMs > 0 ? '+' : ''}${(_lrcOffsetMs / 1000).toStringAsFixed(1)} s',
                        style: TextStyle(fontSize: 13, color: p.text),
                      ),
                      const SizedBox(width: 6),
                      if (_lrcOffsetMs != 0)
                        GestureDetector(
                          onTap: () => setDlg(() => _lrcOffsetMs = 0),
                          child: Text(
                            context.l10n.playerPageShowLyricSettingsText,
                            style: TextStyle(fontSize: 12, color: p.accent),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      _offsetBtn(ctx, setDlg, Icons.remove, -100),
                      Expanded(
                        child: Slider(
                          value: _lrcOffsetMs.toDouble().clamp(-10000, 10000),
                          min: -10000,
                          max: 10000,
                          divisions: 200,
                          activeColor: p.accent,
                          inactiveColor: p.track,
                          onChanged: (v) => setDlg(
                            () => _lrcOffsetMs = (v / 100).round() * 100,
                          ),
                        ),
                      ),
                      _offsetBtn(ctx, setDlg, Icons.add, 100),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    decoration: BoxDecoration(
                      color: p.surface2.withValues(alpha: .55),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: p.line),
                    ),
                    child: Column(
                      children: [
                        _lyricSettingTile(
                          icon: Icons.cloud_download_outlined,
                          title: context.l10n.playerPagePickOnlineLyricText,
                          sub: _lyricSourceName ?? context.l10n.autoMatch,
                          onTap: () => _pickOnlineLyric(ctx),
                        ),
                        Divider(height: 1, indent: 52, color: p.line),
                        _lyricSettingTile(
                          icon: Icons.folder_open_outlined,
                          title: context.l10n.playerPageShowLyricSettingsTitle,
                          sub: _lyricSourceName != null
                              ? context.l10n.lyricsLibraryPageBuildNavItem2
                              : context.l10n.playerPageShowLyricSettingsSub2,
                          onTap: _pickOfflineLyric,
                        ),
                        Divider(height: 1, indent: 52, color: p.line),
                        _libraryAutoTile(setDlg),
                        Divider(height: 1, indent: 52, color: p.line),
                        _lyricSettingTile(
                          icon: Icons.translate,
                          title: context.l10n.lyricsTranslate,
                          sub: context.l10n.lyricsTranslateDescription,
                          onTap:
                              LyricsHub.instance.allLyrics.isEmpty ||
                                  LyricsHub.instance.loading
                              ? null
                              : () {
                                  Navigator.pop(ctx);
                                  _translateLyrics();
                                },
                        ),
                        if (app.lyricsLibraryAuto) ...[
                          Divider(height: 1, indent: 52, color: p.line),
                          _lyricSettingTile(
                            icon: Icons.library_music_outlined,
                            title:
                                context.l10n.playerPageShowLyricSettingsTitle2,
                            sub: app.playWork == null
                                ? context.l10n.playerPageShowLyricSettingsSub
                                : context.l10n.playerPageShowLyricSettingsSub3,
                            onTap: app.playWork == null
                                ? null
                                : () => _pickLibraryLyric(),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _translateLyrics() async {
    final hub = LyricsHub.instance;
    final selection = hub.captureSelection();
    if (selection == null || hub.allLyrics.isEmpty || hub.loading) return;
    final source = hub.allLyrics;
    final l10n = context.l10n;
    final saved = await showDialog<LyricsTranslationResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => LyricsTranslationDialog(
        app: app,
        selection: selection,
        source: source,
      ),
    );
    if (mounted && saved != null) {
      final message = l10n.lyricsTranslationSaved(saved.path);
      final fallback = saved.fallback;
      if (fallback == null) {
        _toast(message);
      } else {
        _toast(
          '${fallback.message(l10n)}\n$message',
          duration: const Duration(seconds: 4),
        );
      }
    }
  }

  Widget _convPill(
    BuildContext ctx,
    StateSetter setDlg,
    String value,
    String label,
  ) {
    final selected = app.conv == value;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          setDlg(() {});
          app.setConv(value);
        },
        child: Container(
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? p.accent.withValues(alpha: .12) : p.surface2,
            border: Border.all(color: selected ? p.accent : p.line),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.normal,
              color: selected ? p.accent : p.muted,
            ),
          ),
        ),
      ),
    );
  }

  Widget _offsetBtn(
    BuildContext ctx,
    StateSetter setDlg,
    IconData icon,
    int delta,
  ) {
    return GestureDetector(
      onTap: () => setDlg(() {
        _lrcOffsetMs = (_lrcOffsetMs + delta).clamp(-10000, 10000);
      }),
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: p.surface2,
          border: Border.all(color: p.line),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(icon, size: 17, color: p.muted),
      ),
    );
  }

  Widget _lyricSettingTile({
    required IconData icon,
    required String title,
    required String sub,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
        child: Row(
          children: [
            _lyricSettingIcon(icon),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontSize: 13.5, color: p.text)),
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: p.dim),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 18, color: p.dim),
          ],
        ),
      ),
    );
  }

  Widget _libraryAutoTile(StateSetter setDlg) {
    return _lyricSwitchTile(
      icon: Icons.library_music_outlined,
      title: context.l10n.playerPageLibraryAutoTileText,
      sub: context.l10n.playerPageLibraryAutoTileText2,
      value: app.lyricsLibraryAuto,
      onChanged: (value) {
        app.setLyricsLibraryAuto(value);
        setDlg(() {});
      },
    );
  }

  Widget _lyricSwitchTile({
    required IconData icon,
    required String title,
    required String sub,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 10),
        child: Row(
          children: [
            _lyricSettingIcon(icon),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontSize: 13.5, color: p.text)),
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: p.dim),
                  ),
                ],
              ),
            ),
            Switch.adaptive(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }

  Widget _lyricSettingIcon(IconData icon) {
    return Container(
      width: 32,
      height: 32,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: p.accent.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(icon, size: 17, color: p.accent),
    );
  }

  Future<void> _pickOnlineLyric(BuildContext rootCtx) async {
    final rootCtxL10n = rootCtx.l10n;
    final selection = LyricsHub.instance.captureSelection();
    if (selection == null) return;
    List<LyricCandidate> cands;
    try {
      cands = await ApiService.lyricCandidates(
        app,
        selection.work,
        trackTitle: selection.track.title,
        trackPath: selection.track.path,
      );
    } catch (_) {
      cands = const [];
    }
    if (!mounted ||
        !rootCtx.mounted ||
        !LyricsHub.instance.isSelectionCurrent(selection)) {
      return;
    }
    if (cands.isEmpty) {
      _toast(rootCtxL10n.playerPagePickOnlineLyricToast);
      return;
    }
    showDialog(
      context: rootCtx,
      builder: (ctx) => Dialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420, maxHeight: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.cloud_download_outlined,
                      size: 18,
                      color: p.accent,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      rootCtxL10n.playerPagePickOnlineLyricText,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: p.text,
                      ),
                    ),
                    const Spacer(),
                    GestureDetector(
                      onTap: () => Navigator.pop(ctx),
                      child: Icon(Icons.close, size: 18, color: p.dim),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: p.line),
              Flexible(
                child: SmoothListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  children: [
                    _onlineLyricItem(
                      ctx,
                      title: rootCtxL10n.autoMatch,
                      sub: rootCtxL10n.playerPagePickOnlineLyricSub,
                      selected: _lyricSourceName == null,
                      onTap: () async {
                        await _loadOnlineLyric(ctx, selection, null);
                      },
                    ),
                    ...cands.map(
                      (c) => _onlineLyricItem(
                        ctx,
                        title: c.title,
                        sub: c.path,
                        selected: _lyricSourceName == c.title,
                        onTap: () async {
                          await _loadOnlineLyric(ctx, selection, c);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _onlineLyricItem(
    BuildContext ctx, {
    required String title,
    required String sub,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: selected ? p.accent : p.text,
                      fontWeight: selected
                          ? FontWeight.w700
                          : FontWeight.normal,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: p.dim),
                  ),
                ],
              ),
            ),
            if (selected) Icon(Icons.check_circle, size: 16, color: p.accent),
          ],
        ),
      ),
    );
  }

  Future<void> _loadOnlineLyric(
    BuildContext ctx,
    LyricsTrackSelection selection,
    LyricCandidate? pick,
  ) async {
    final ctxL10n = ctx.l10n;
    final loaded = await LyricsHub.instance.loadOnlineSelection(
      selection,
      pick,
    );
    if (!mounted || !LyricsHub.instance.isSelectionCurrent(selection)) return;
    if (!loaded) {
      _toast(ctxL10n.playerPageLoadOnlineLyricToast);
      return;
    }
    if (ctx.mounted) Navigator.pop(ctx);
    _maybeAutoScrollLyric();
  }

  Future<void> _pickOfflineLyric() async {
    final l10n = context.l10n;
    final selection = LyricsHub.instance.captureSelection();
    if (selection == null) return;
    final res = await FilePicker.pickFiles(
      dialogTitle: l10n.playerPageResDialogTitle,
      type: FileType.custom,
      allowedExtensions: ['lrc', 'txt', 'vtt', 'srt', 'ass', 'ssa'],
    );
    if (res == null || res.files.isEmpty) return;
    final f = res.files.single;
    final path = f.path;
    if (path == null ||
        !mounted ||
        !LyricsHub.instance.isSelectionCurrent(selection)) {
      return;
    }
    final loaded = await LyricsHub.instance.loadManualLyrics(
      selection,
      () async {
        final bytes = await File(path).readAsBytes();
        final decoded = apiDecodeText(bytes: bytes, encoding: '');
        return ApiService.parseLyrics(decoded.text);
      },
      sourceName: f.name,
    );
    if (!mounted || !LyricsHub.instance.isSelectionCurrent(selection)) return;
    if (!loaded) {
      _toast(l10n.playerPagePickOfflineLyricToast);
      return;
    }
    _maybeAutoScrollLyric();
  }

  Future<void> _pickLibraryLyric() async {
    final l10n = context.l10n;
    final selection = LyricsHub.instance.captureSelection();
    if (selection == null) return;
    final files = await LyricsLibraryService.instance.matchingFiles(
      workId: selection.work.rj,
      trackTitle: selection.track.title,
      trackPath: selection.track.path,
    );
    if (!mounted || !LyricsHub.instance.isSelectionCurrent(selection)) return;
    if (files.isEmpty) {
      _toast(l10n.playerPagePickLibraryLyricToast);
      return;
    }
    final selected = await showModalBottomSheet<LyricsLibraryFile>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SmoothListView.builder(
          shrinkWrap: true,
          itemCount: files.length,
          itemBuilder: (_, i) => ListTile(
            leading: Icon(
              i == 0 ? Icons.star : Icons.lyrics_outlined,
              color: i == 0 ? p.accent : null,
            ),
            title: Text(files[i].name),
            subtitle: Text(files[i].relativePath),
            onTap: () => Navigator.pop(ctx, files[i]),
          ),
        ),
      ),
    );
    if (selected == null ||
        !mounted ||
        !LyricsHub.instance.isSelectionCurrent(selection)) {
      return;
    }
    final loaded = await LyricsHub.instance.loadManualLyrics(
      selection,
      () => LyricsLibraryService.instance.loadFile(selected),
      sourceName: selected.relativePath,
    );
    if (!mounted || !LyricsHub.instance.isSelectionCurrent(selection)) return;
    if (!loaded) {
      _toast(l10n.playerPageLoadOnlineLyricToast);
      return;
    }
    _maybeAutoScrollLyric();
  }

  int _currentLyricIdx() => _lyricIdxAt(_positionMs);

  int _lyricIdxAt(int positionMs) =>
      LyricsHub.cueIndexAt(_lyrics, positionMs - _lrcOffsetMs);

  /// 播放位置变化时：若处于自动跟随状态，把当前行滚到中间。
  void _maybeAutoScrollLyric() {
    _requestLyricAlignment();
  }

  void _requestLyricAlignment({bool animated = true, bool force = false}) {
    if (!_lyricAutoFollow || _lyrics.isEmpty) return;
    final idx = _currentLyricIdx();
    if (!force && idx == _lastAutoIdx) return;
    _lastAutoIdx = idx;
    final token = ++_lyricScrollToken;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _alignLyricToRenderedLine(idx, token, animated: animated);
    });
  }

  void _alignLyricToRenderedLine(
    int idx,
    int token, {
    required bool animated,
    int attempt = 0,
  }) {
    if (!mounted ||
        token != _lyricScrollToken ||
        !_lyricAutoFollow ||
        idx < 0 ||
        idx >= _lyrics.length) {
      return;
    }
    if (!_lyricScroll.hasClients) {
      _retryLyricAlignment(idx, token, animated, attempt);
      return;
    }

    final target = _renderedLyricTarget(idx);
    if (target == null) {
      _retryLyricAlignment(idx, token, animated, attempt);
      return;
    }
    if (animated) {
      unawaited(_animateLyricTo(target));
    } else {
      _lyricScroll.jumpTo(target);
    }
  }

  void _transitionToRenderedLyric(int idx) {
    if (!_lyricAutoFollow || idx < 0 || idx >= _lyrics.length) return;
    final target = _renderedLyricTarget(idx);
    if (target == null) return;
    ++_lyricScrollToken;
    _lastAutoIdx = idx;
    unawaited(_animateLyricTo(target));
  }

  double? _renderedLyricTarget(int idx) {
    if (!_lyricScroll.hasClients || idx < 0 || idx >= _lyrics.length) {
      return null;
    }
    final renderObject = _lyricKeys[idx]?.currentContext?.findRenderObject();
    if (renderObject == null || !renderObject.attached) return null;
    // 所有歌词行都已参与布局，因此目标位置完全取自真实 RenderObject，
    // 不再使用字体、换行数或累计行高估算。
    final viewport = RenderAbstractViewport.of(renderObject);
    return viewport
        .getOffsetToReveal(renderObject, .5)
        .offset
        .clamp(0.0, _lyricScroll.position.maxScrollExtent)
        .toDouble();
  }

  void _retryLyricAlignment(int idx, int token, bool animated, int attempt) {
    if (attempt >= 6) {
      if (token == _lyricScrollToken) {
        _lastAutoIdx = -1;
      }
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _alignLyricToRenderedLine(
        idx,
        token,
        animated: animated,
        attempt: attempt + 1,
      );
    });
  }

  Future<void> _animateLyricTo(double target) async {
    try {
      await _lyricScroll.animateTo(
        target,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    } catch (_) {
      // 页面切换或用户接管滚动时，当前动画允许被正常取消。
    }
  }

  /// 歌词实际显示文本（繁简互转）
  String _displayLyric(LyricLine l) {
    if (app.conv == 'orig') return l.jp;
    var zh = l.zh;
    if (app.conv == 'tw' || app.conv == 'zh') {
      final mode = app.conv == 'tw' ? 's2t' : 't2s';
      final key = '$mode|$zh';
      var out = _convCache[key];
      if (out == null) {
        try {
          out = apiConvertText(text: zh, mode: mode);
        } catch (_) {
          out = zh;
        }
        _convCache[key] = out;
      }
      return out;
    }
    return zh;
  }

  /// 用户手动滑动歌词列表：暂停自动跟随，3 秒无操作后回到当前行
  void _onLyricUserScroll() {
    // dragDetails 只会来自真实触摸/鼠标拖动；递增 token 立即废弃
    // 正在执行或等待布局的自动定位请求。
    ++_lyricScrollToken;
    _lyricAutoFollow = false;
    _lyricFollowTimer?.cancel();
    _lyricFollowTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || _lyricSearchOpen) return;
      _lyricAutoFollow = true;
      _lastAutoIdx = -1;
      _requestLyricAlignment(force: true);
    });
  }

  Widget _buildProgressBar({
    required Color activeColor,
    required double height,
    required bool showThumb,
  }) {
    final max = math.max(_dur, 1).toDouble();
    return _PlaybackProgressBar(
      value: _pos.toDouble().clamp(0.0, max),
      secondaryValue: _bufferedPos.toDouble().clamp(0.0, max),
      max: max,
      loading: _opening || _buffering || _reconnecting,
      activeColor: activeColor,
      inactiveColor: p.track,
      height: height,
      showThumb: showThumb,
      onChanged: (v) => _seekTo(Duration(seconds: v.round())),
    );
  }

  void _toast(
    String msg, {
    Duration duration = const Duration(milliseconds: 1600),
  }) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(msg), duration: duration));
  }
}

/// 单行文本：宽度足够时居中静止；超出时先停顿，再无缝首尾循环横向滚动。
/// 参考 pub 社区 marquee 包的做法（两份文本 + 间距构成完整循环周期）。
/// 每次布局只做一次 TextPainter 测量；动画仅在溢出且允许动态效果时运行，
/// 每帧只改 Transform 偏移，不触发子树重建。
class _MarqueeText extends StatefulWidget {
  const _MarqueeText({required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<_MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<_MarqueeText>
    with SingleTickerProviderStateMixin {
  static const double _pxPerSecond = 32;
  static const double _pauseMs = 1500;
  static const double _gap = 48;

  late final AnimationController _ctrl = AnimationController(vsync: this);
  Animation<double>? _offset;
  double _textWidth = 0;
  bool _shouldScroll = false;
  String? _lastText;
  TextStyle? _lastStyle;
  TextScaler? _lastTextScaler;
  bool? _lastReduceMotion;
  double _lastWidth = -1;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _sync(
    double maxWidth,
    TextStyle effectiveStyle,
    TextScaler textScaler,
    bool reduceMotion,
  ) {
    if (maxWidth == _lastWidth &&
        widget.text == _lastText &&
        effectiveStyle == _lastStyle &&
        textScaler == _lastTextScaler &&
        reduceMotion == _lastReduceMotion) {
      return;
    }
    _lastWidth = maxWidth;
    _lastText = widget.text;
    _lastStyle = effectiveStyle;
    _lastTextScaler = textScaler;
    _lastReduceMotion = reduceMotion;

    final painter = TextPainter(
      text: TextSpan(text: widget.text, style: effectiveStyle),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    _textWidth = painter.width;
    painter.dispose();

    _shouldScroll = !reduceMotion && _textWidth > maxWidth;
    if (!_shouldScroll) {
      _ctrl.stop();
      _ctrl.value = 0;
      _offset = null;
      return;
    }

    final cycleDistance = _textWidth + _gap;
    final scrollMs = cycleDistance / _pxPerSecond * 1000;
    _ctrl.duration = Duration(milliseconds: (_pauseMs + scrollMs).round());
    _offset = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween(0.0), weight: _pauseMs),
      TweenSequenceItem(
        tween: Tween(begin: 0.0, end: cycleDistance),
        weight: scrollMs,
      ),
    ]).animate(_ctrl);
    _ctrl.repeat();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(widget.style);
    final textScaler = MediaQuery.textScalerOf(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return LayoutBuilder(
      builder: (ctx, c) {
        _sync(c.maxWidth, effectiveStyle, textScaler, reduceMotion);
        final offset = _offset;
        if (!_shouldScroll || offset == null) {
          return Align(
            alignment: Alignment.center,
            child: Text(
              widget.text,
              style: effectiveStyle,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
            ),
          );
        }
        final label = Text(
          widget.text,
          style: effectiveStyle,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.visible,
        );
        final track = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            label,
            const SizedBox(width: _gap),
            ExcludeSemantics(child: label),
          ],
        );
        return ClipRect(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => const LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                Colors.transparent,
                Colors.white,
                Colors.white,
                Colors.transparent,
              ],
              stops: [0.0, 0.06, 0.94, 1.0],
            ).createShader(bounds),
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              minWidth: 0,
              maxWidth: double.infinity,
              child: AnimatedBuilder(
                animation: offset,
                child: track,
                builder: (_, child) => Transform.translate(
                  offset: Offset(-offset.value, 0),
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PlayerPageScrollBehavior extends MaterialScrollBehavior {
  const _PlayerPageScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
    PointerDeviceKind.trackpad,
  };
}

/// 播放进度条：常态为标准 Slider；打开、缓冲或重连时保持可拖拽定位，
/// 并在未播放区域显示从右向左弹性滑入的单个数据块加载动效。
class _PlaybackProgressBar extends StatefulWidget {
  const _PlaybackProgressBar({
    required this.value,
    required this.secondaryValue,
    required this.max,
    required this.loading,
    required this.activeColor,
    required this.inactiveColor,
    required this.onChanged,
    required this.height,
    required this.showThumb,
  });

  final double value;
  final double secondaryValue;
  final double max;
  final bool loading;
  final Color activeColor;
  final Color inactiveColor;
  final ValueChanged<double> onChanged;
  final double height;
  final bool showThumb;

  @override
  State<_PlaybackProgressBar> createState() => _PlaybackProgressBarState();
}

class _PlaybackProgressBarState extends State<_PlaybackProgressBar>
    with SingleTickerProviderStateMixin {
  static const double _overlayRadius = 12.0;

  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1150),
  );
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant _PlaybackProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loading != widget.loading) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    final shouldAnimate = widget.loading && !_reduceMotion;
    if (shouldAnimate) {
      if (!_ctrl.isAnimating) _ctrl.repeat();
    } else {
      if (_ctrl.isAnimating) _ctrl.stop();
      if (!widget.loading) _ctrl.value = 0;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveMax = math.max(widget.max, 1.0);
    final clampedValue = widget.value.clamp(0.0, effectiveMax);
    final clampedSecondary = widget.secondaryValue.clamp(0.0, effectiveMax);
    final horizontalInset = widget.showThumb ? _overlayRadius : 0.0;

    return SizedBox(
      height: widget.height,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.loading)
            Positioned.fill(
              child: IgnorePointer(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: horizontalInset),
                  child: Center(
                    child: SizedBox(
                      height: 4,
                      width: double.infinity,
                      child: RepaintBoundary(
                        child: CustomPaint(
                          painter: _LoadingProgressTrackPainter(
                            progress: _ctrl,
                            playedFraction: clampedValue / effectiveMax,
                            bufferedFraction: clampedSecondary / effectiveMax,
                            activeColor: widget.activeColor,
                            inactiveColor: widget.inactiveColor,
                            staticFallback: _reduceMotion,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              trackShape: const RoundedRectSliderTrackShape(),
              thumbShape: widget.showThumb
                  ? const RoundSliderThumbShape(enabledThumbRadius: 6)
                  : SliderComponentShape.noThumb,
              overlayShape: widget.showThumb
                  ? const RoundSliderOverlayShape(overlayRadius: _overlayRadius)
                  : SliderComponentShape.noOverlay,
              thumbColor: widget.activeColor,
              overlayColor: widget.activeColor.withValues(alpha: .12),
            ),
            child: Slider(
              value: clampedValue,
              secondaryTrackValue: clampedSecondary,
              max: effectiveMax,
              activeColor: widget.loading
                  ? Colors.transparent
                  : widget.activeColor,
              secondaryActiveColor: widget.loading
                  ? Colors.transparent
                  : widget.activeColor.withValues(alpha: .32),
              inactiveColor: widget.loading
                  ? Colors.transparent
                  : widget.inactiveColor,
              thumbColor: widget.activeColor,
              onChanged: widget.onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadingProgressTrackPainter extends CustomPainter {
  const _LoadingProgressTrackPainter({
    required this.progress,
    required this.playedFraction,
    required this.bufferedFraction,
    required this.activeColor,
    required this.inactiveColor,
    required this.staticFallback,
  }) : super(repaint: progress);

  static const Curve _headCurve = Interval(
    0.0,
    0.78,
    curve: Cubic(0.16, 1.0, 0.30, 1.0),
  );
  static const Curve _tailCurve = Interval(
    0.14,
    0.94,
    curve: Cubic(0.45, 0.0, 0.22, 1.0),
  );

  final Animation<double> progress;
  final double playedFraction;
  final double bufferedFraction;
  final Color activeColor;
  final Color inactiveColor;
  final bool staticFallback;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final rect = Offset.zero & size;
    final trackRadius = Radius.circular(size.height / 2);
    final trackRRect = RRect.fromRectAndRadius(rect, trackRadius);

    canvas.save();
    canvas.clipRRect(trackRRect);

    // 基础轨道、已缓冲段与当前已播放段（已播放段保持正常不透明度）。
    canvas.drawRect(rect, Paint()..color = inactiveColor);
    if (bufferedFraction > 0) {
      canvas.drawRect(
        Rect.fromLTWH(
          0,
          0,
          size.width * bufferedFraction.clamp(0.0, 1.0),
          size.height,
        ),
        Paint()..color = activeColor.withValues(alpha: .32),
      );
    }
    final playedX = size.width * playedFraction.clamp(0.0, 1.0);
    if (playedX > 0) {
      canvas.drawRect(
        Rect.fromLTWH(0, 0, playedX, size.height),
        Paint()..color = activeColor,
      );
    }

    // 在未播放区域从右向左发送单个弹性数据块。
    final unplayedWidth = size.width - playedX;
    if (unplayedWidth > 2.0) {
      canvas.save();
      canvas.clipRect(Rect.fromLTRB(playedX, 0, size.width, size.height));
      final t = staticFallback ? 0.34 : progress.value;
      final leftEdge = size.width - _headCurve.transform(t) * unplayedWidth;
      final rightEdge = size.width - _tailCurve.transform(t) * unplayedWidth;
      if (rightEdge - leftEdge > 0.5) {
        final blockRect = Rect.fromLTRB(leftEdge, 0, rightEdge, size.height);
        final headHighlight = Color.lerp(activeColor, Colors.white, 0.38)!;
        final blockPaint = Paint()
          ..shader = LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              headHighlight,
              activeColor,
              activeColor.withValues(alpha: .65),
            ],
            stops: const [0.0, 0.45, 1.0],
          ).createShader(blockRect);
        canvas.drawRRect(
          RRect.fromRectAndRadius(blockRect, trackRadius),
          blockPaint,
        );
      }
      canvas.restore();
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LoadingProgressTrackPainter oldDelegate) {
    return oldDelegate.playedFraction != playedFraction ||
        oldDelegate.bufferedFraction != bufferedFraction ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.inactiveColor != inactiveColor ||
        oldDelegate.staticFallback != staticFallback;
  }
}

/// 歌词搜索栏：收起时为右上角 40×40 圆形按钮，点击后锚定右缘向左平滑展开为完整搜索框。
class _ExpandableLyricSearchBar extends StatefulWidget {
  const _ExpandableLyricSearchBar({
    required this.open,
    required this.hasLyrics,
    required this.controller,
    required this.matchCurrent,
    required this.matchTotal,
    required this.palette,
    required this.searchTooltip,
    required this.searchHint,
    required this.onOpen,
    required this.onClose,
    required this.onChanged,
    required this.onPrevious,
    required this.onNext,
  });

  final bool open;
  final bool hasLyrics;
  final TextEditingController controller;
  final int matchCurrent;
  final int matchTotal;
  final Palette palette;
  final String searchTooltip;
  final String searchHint;
  final VoidCallback onOpen;
  final VoidCallback onClose;
  final ValueChanged<String> onChanged;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  State<_ExpandableLyricSearchBar> createState() =>
      _ExpandableLyricSearchBarState();
}

class _ExpandableLyricSearchBarState extends State<_ExpandableLyricSearchBar>
    with SingleTickerProviderStateMixin {
  static const double _collapsedSize = 40.0;

  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    reverseDuration: const Duration(milliseconds: 210),
  );
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _ctrl,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _ctrl.value = widget.open ? 1.0 : 0.0;
    _ctrl.addStatusListener(_onStatusChanged);
  }

  void _onStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted) {
      setState(() {});
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) {
      _ctrl.value = widget.open ? 1.0 : 0.0;
    }
  }

  @override
  void didUpdateWidget(covariant _ExpandableLyricSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.open != widget.open) {
      if (_reduceMotion) {
        _ctrl.value = widget.open ? 1.0 : 0.0;
      } else if (widget.open) {
        _ctrl.forward();
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _ctrl.removeStatusListener(_onStatusChanged);
    _curve.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = math.max(_collapsedSize, constraints.maxWidth);
        return AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            final t = _curve.value;
            final width = _collapsedSize + (maxWidth - _collapsedSize) * t;
            final radius = 20.0 - 8.0 * t;
            final bgColor = Color.lerp(
              widget.palette.surface2.withValues(alpha: .78),
              widget.palette.surface2,
              t,
            )!;
            final borderColor = Color.lerp(
              widget.palette.line,
              widget.palette.accent,
              t,
            )!;
            final showExpanded = widget.open || !_ctrl.isDismissed;
            final contentOpacity = ((t - 0.12) / 0.88).clamp(0.0, 1.0);

            return Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: width,
                height: _collapsedSize,
                child: Material(
                  color: bgColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(radius),
                    side: BorderSide(color: borderColor),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: showExpanded
                      ? IgnorePointer(
                          ignoring: !widget.open,
                          child: ClipRect(
                            child: OverflowBox(
                              alignment: Alignment.centerLeft,
                              minWidth: maxWidth,
                              maxWidth: maxWidth,
                              minHeight: _collapsedSize,
                              maxHeight: _collapsedSize,
                              child: SizedBox(
                                width: maxWidth,
                                height: _collapsedSize,
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 10),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.search,
                                        size: 16,
                                        color: widget.palette.dim,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Opacity(
                                          opacity: contentOpacity,
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: TextField(
                                                  controller: widget.controller,
                                                  autofocus: widget.open,
                                                  onChanged: widget.onChanged,
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    color: widget.palette.text,
                                                  ),
                                                  decoration: InputDecoration(
                                                    hintText: widget.searchHint,
                                                    hintStyle: TextStyle(
                                                      fontSize: 12,
                                                      color: widget.palette.dim,
                                                    ),
                                                    border: InputBorder.none,
                                                    isDense: true,
                                                  ),
                                                ),
                                              ),
                                              Text(
                                                '${widget.matchCurrent}/${widget.matchTotal}',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: widget.palette.dim,
                                                ),
                                              ),
                                              IconButton(
                                                onPressed:
                                                    widget.matchTotal == 0
                                                    ? null
                                                    : widget.onPrevious,
                                                icon: const Icon(
                                                  Icons.keyboard_arrow_up,
                                                  size: 18,
                                                ),
                                                visualDensity:
                                                    VisualDensity.compact,
                                              ),
                                              IconButton(
                                                onPressed:
                                                    widget.matchTotal == 0
                                                    ? null
                                                    : widget.onNext,
                                                icon: const Icon(
                                                  Icons.keyboard_arrow_down,
                                                  size: 18,
                                                ),
                                                visualDensity:
                                                    VisualDensity.compact,
                                              ),
                                              IconButton(
                                                onPressed: widget.onClose,
                                                icon: const Icon(
                                                  Icons.close,
                                                  size: 17,
                                                ),
                                                visualDensity:
                                                    VisualDensity.compact,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      : IconButton(
                          onPressed: widget.onOpen,
                          tooltip: widget.searchTooltip,
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.search,
                            size: 19,
                            color: widget.hasLyrics
                                ? widget.palette.text
                                : widget.palette.dim,
                          ),
                        ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
