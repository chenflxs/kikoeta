import 'package:flutter/material.dart';

import 'data.dart';
import 'pages/player_page.dart';
import 'pages/work_page.dart';
import 'services/download_service.dart';
import 'ui/motion/player_route.dart';

/// 作品详情页路由：使用主题中统一的短距离滑动 + 淡入淡出转场。
Route<void> buildWorkRoute(
  AppState app,
  Work w, {
  VoiceDownload? downloadItem,
}) {
  return MaterialPageRoute<void>(
    builder: (_) => WorkPage(app: app, work: w, downloadItem: downloadItem),
  );
}

/// 播放器页路由：根据入口来源使用容器边缘扩散或底部滑入，离开时统一反向收敛回迷你播放器。
Route<void> buildPlayerRoute(
  AppState app, {
  PlayerLaunchMode launchMode = PlayerLaunchMode.fromMiniPlayer,
  Rect? sourceRect,
  RouteSettings? settings,
}) {
  return PlayerPageRoute<void>(
    settings: settings,
    launchMode: launchMode,
    sourceRect: sourceRect,
    builder: (_) => PlayerPage(app: app),
  );
}
