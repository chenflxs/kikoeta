import 'package:flutter/material.dart';

import '../data.dart';
import '../l10n/strings.dart';
import '../services/lyrics_hub.dart';
import '../services/player_service.dart';
import '../ui/motion/player_route.dart';
import '../ui/theme/app_theme.dart';
import 'cover_art.dart';
import 'mini_player_titles.dart';

/// 迷你播放器浮窗（首页/收藏/更多/作品详情共用）
class MiniPlayer extends StatefulWidget {
  final AppState app;
  const MiniPlayer({super.key, required this.app});

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer> {
  final GlobalKey _boxKey = GlobalKey();

  AppState get app => widget.app;

  @override
  void initState() {
    super.initState();
    MiniPlayerAnchor.register(_boxKey);
  }

  @override
  void dispose() {
    MiniPlayerAnchor.unregister(_boxKey);
    super.dispose();
  }

  void _openPlayer() {
    final sourceRect = MiniPlayerAnchor.rectOf(_boxKey, context);
    Navigator.of(context).pushNamed(
      '/player',
      arguments: PlayerRouteArgs(
        launchMode: PlayerLaunchMode.fromMiniPlayer,
        sourceRect: sourceRect,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final w = app.playWork;
    final t = app.queue.isEmpty
        ? null
        : app.queue[app.trackIdx.clamp(0, app.queue.length - 1)];
    if (w == null) return const SizedBox.shrink();
    return GestureDetector(
      key: _boxKey,
      onTap: _openPlayer,
      child: Container(
        height: 60,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: p.mini,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: p.line),
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 20)],
        ),
        child: Row(
          children: [
            SizedBox(
              width: 42,
              height: 42,
              child: CoverArt(work: w, radius: 10, showBadges: false),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ValueListenableBuilder<String?>(
                valueListenable: LyricsHub.instance.currentLyric,
                builder: (context, lyric, _) => MiniPlayerTitles(
                  key: ValueKey((w.rj, t?.path, t?.url)),
                  playing: app.playing,
                  lyric: lyric,
                  trackTitle: t?.title ?? '',
                  workTitle: w.title,
                  secondaryColor: p.muted,
                ),
              ),
            ),
            IconButton(
              onPressed: () async {
                if (app.playing) {
                  // 真实暂停底层播放器（状态经 playing 事件流自动回同步）
                  try {
                    await AppPlayer.instance.pause();
                  } catch (_) {}
                } else {
                  // 未打开媒体（如重启恢复的队列）：进播放器页打开
                  if (!AppPlayer.instance.opened && app.queue.isNotEmpty) {
                    _openPlayer();
                    return;
                  }
                  try {
                    await AppPlayer.instance.play();
                  } catch (_) {}
                }
              },
              icon: Icon(
                app.playing ? Icons.pause_circle : Icons.play_circle,
                size: 30,
                color: p.text,
              ),
            ),
            IconButton(
              onPressed: () {
                if (app.queue.isEmpty) return;
                if (!app.hasNextTrack) {
                  ScaffoldMessenger.of(context)
                    ..clearSnackBars()
                    ..showSnackBar(
                      SnackBar(
                        content: Text(context.l10n.playerAlreadyLastTrack),
                        duration: const Duration(milliseconds: 1600),
                      ),
                    );
                  return;
                }
                app.trackIdx++;
                app.notify();
              },
              icon: const Icon(Icons.skip_next, size: 24),
              color: p.text,
            ),
          ],
        ),
      ),
    );
  }
}
