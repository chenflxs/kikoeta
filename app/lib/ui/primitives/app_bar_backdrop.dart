import 'package:flutter/material.dart';

import '../motion/app_motion.dart';
import '../theme/app_theme.dart';

/// 标题栏滚动背景过渡组件（配合 `AppBar.flexibleSpace` 使用）：
///
/// 禁用 Material 3 默认突变的 `scrolledUnderElevation` / `surfaceTintColor` 后，
/// 通过 [ScrollNotificationObserver] 监听主纵向滚动状态，仅在跨越阈值时触发一次
/// [setState]，并以 [AppMotion.routeEnter]（280ms）+ [AppMotion.standardCurve]
/// 平滑过渡背景色（`p.bg` ↔ `p.bg2`），不绘制分割线。
class AppBarScrollBackdrop extends StatefulWidget {
  const AppBarScrollBackdrop({super.key});

  @override
  State<AppBarScrollBackdrop> createState() => _AppBarScrollBackdropState();
}

class _AppBarScrollBackdropState extends State<AppBarScrollBackdrop> {
  ScrollNotificationObserverState? _scrollObserver;
  bool _scrolledUnder = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scrollObserver?.removeListener(_handleScrollNotification);
    _scrollObserver = ScrollNotificationObserver.maybeOf(context);
    _scrollObserver?.addListener(_handleScrollNotification);
  }

  @override
  void dispose() {
    _scrollObserver?.removeListener(_handleScrollNotification);
    _scrollObserver = null;
    super.dispose();
  }

  void _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return;
    }
    final next = notification.metrics.extentBefore > 4.0;
    if (next != _scrolledUnder) {
      setState(() => _scrolledUnder = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return AnimatedContainer(
      duration: AppMotion.duration(context, AppMotion.routeEnter),
      curve: AppMotion.standardCurve,
      decoration: BoxDecoration(color: _scrolledUnder ? p.bg2 : p.bg),
    );
  }
}
