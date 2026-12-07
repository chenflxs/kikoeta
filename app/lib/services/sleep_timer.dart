import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../data.dart';
import 'android_media3.dart';
import 'player_service.dart';

/// 定时关闭：到点停止播放；桌面端退出进程，移动端仅释放播放状态。
/// 幂等：触发后立即清除 sleepEndAt，重复检查不会二次触发。
class SleepTimer {
  SleepTimer._();

  static bool _fired = false;
  static bool _fading = false;

  /// 渐弱只缩放播放器输出增益，不改写用户保存的音量。
  static void tick(AppState app) {
    final end = app.sleepEndAt;
    final fade = Duration(seconds: app.sleepFadeSeconds);
    if (end == null || !app.playing || fade == Duration.zero) {
      resetFade(app);
      return;
    }
    final remaining = end.difference(DateTime.now());
    if (remaining <= Duration.zero || remaining > fade) {
      resetFade(app);
      return;
    }
    final progress =
        (fade.inMilliseconds - remaining.inMilliseconds) / fade.inMilliseconds;
    final gain = 1 - progress.clamp(0.0, 1.0);
    _fading = true;
    AppPlayer.instance.player.setVolume(app.volume * gain);
  }

  /// 定时取消、暂停或离开渐弱区间时恢复用户当前音量。
  static void resetFade(AppState app) {
    if (!_fading) return;
    _fading = false;
    AppPlayer.instance.player.setVolume(app.volume);
  }

  static void check(AppState app) {
    tick(app);
    final end = app.sleepEndAt;
    if (end == null) {
      _fired = false;
      return;
    }
    if (!DateTime.now().isAfter(end)) return;
    if (_fired) return;
    _fired = true;

    final wasPlaying = app.playing;
    app.playing = false;
    app.clearSleep();
    resetFade(app);
    if (!wasPlaying) return; // 手册：到点时若未播放则不动作
    AppPlayer.instance.stop();
    app.notify();
    _releaseIfEnabled(app);

    // 桌面端：停止后退出进程（手册 4.6：Windows/Linux/macOS 到点退出）
    if (!kIsWeb &&
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      Future.delayed(const Duration(milliseconds: 600), () => exit(0));
    }
  }

  /// 开关「释放系统接口」开启：延迟清除锁屏媒体卡片与通知。
  /// 延迟执行是为了等停止播放/状态同步产生的 updateState 全部落地，
  /// 避免卡片被重新拉起来（关闭开关时只暂停播放、保留卡片）。
  static void _releaseIfEnabled(AppState app) {
    if (!app.releaseInterface) return;
    Future.delayed(const Duration(milliseconds: 500), () {
      AndroidMedia3.clearSession();
    });
  }

  static Timer start(AppState app) =>
      Timer.periodic(const Duration(seconds: 1), (_) => check(app));

  /// 立即触发定时关闭（供「播放完毕」模式在列表播完后调用）
  static void triggerNow(AppState app) {
    if (_fired) return;
    _fired = true;
    final wasPlaying = app.playing;
    app.playing = false;
    app.clearSleep();
    resetFade(app);
    app.disarmPlayEnd();
    if (!wasPlaying) return; // 手册：到点时若未播放则不动作
    AppPlayer.instance.stop();
    app.notify();
    _releaseIfEnabled(app);

    if (!kIsWeb &&
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      Future.delayed(const Duration(milliseconds: 600), () => exit(0));
    }
  }
}
