import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'app_motion.dart';

/// 播放器页展开来源。
enum PlayerLaunchMode {
  /// 从迷你播放器点击展开：以迷你播放器边缘为起点做圆角矩形扩散（方案 A）。
  fromMiniPlayer,

  /// 从点击媒体条目展开：从底部向上滑入展开。
  fromMedia,
}

/// 传给 `/player` 路由的参数。
class PlayerRouteArgs {
  const PlayerRouteArgs({
    this.launchMode = PlayerLaunchMode.fromMiniPlayer,
    this.sourceRect,
  });

  final PlayerLaunchMode launchMode;

  /// 进入动画起点矩形（Navigator 局部逻辑坐标）。为空时自动回退到当前已挂载的迷你播放器位置。
  final Rect? sourceRect;
}

/// 维护当前已挂载迷你播放器（`MiniPlayer`）的锚点栈，供播放器路由精确计算
/// 扩散起点与统一反向收敛终点（兼容 Windows 自定义标题栏及 `_UiScale`）。
class MiniPlayerAnchor {
  MiniPlayerAnchor._();

  static final List<GlobalKey> _stack = <GlobalKey>[];

  static void register(GlobalKey key) {
    _stack.remove(key);
    _stack.add(key);
  }

  static void unregister(GlobalKey key) {
    _stack.remove(key);
  }

  /// 计算指定 [key] 在 [context] 所属 [Navigator] 逻辑坐标系下的矩形。
  static Rect? rectOf(GlobalKey key, BuildContext context) {
    final target = key.currentContext?.findRenderObject();
    if (target is! RenderBox || !target.hasSize || !target.attached) {
      return null;
    }
    final nav = Navigator.maybeOf(context)?.context.findRenderObject();
    if (nav is RenderBox && nav.hasSize && nav.attached) {
      final offset = target.localToGlobal(Offset.zero, ancestor: nav);
      return offset & target.size;
    }
    final offset = target.localToGlobal(Offset.zero);
    return offset & target.size;
  }

  /// 返回栈顶仍有效挂载的迷你播放器矩形；找不到时回退到底部浮窗默认矩形。
  static Rect resolveRect(BuildContext context, {Size? viewportSize}) {
    for (var i = _stack.length - 1; i >= 0; i--) {
      final rect = rectOf(_stack[i], context);
      if (rect != null && !rect.isEmpty) {
        return rect;
      }
    }
    final size = viewportSize ?? MediaQuery.sizeOf(context);
    final bottomOffset = size.width >= 700 ? 12.0 : 8.0;
    const height = 60.0;
    const sideMargin = 10.0;
    return Rect.fromLTWH(
      sideMargin,
      (size.height - height - bottomOffset).clamp(0.0, size.height),
      (size.width - sideMargin * 2).clamp(0.0, size.width),
      height,
    );
  }
}

/// 播放器页自定义路由转场（方案 A：容器边缘扩张）：
///
/// - 从迷你播放器进入：以迷你播放器边缘矩形和 `22px` 圆角为起点，通过原生
///   [ClipRRect] 快速路径平滑扩张至全屏，不重建播放器子树。
/// - 从点击媒体进入：从底部向上滑入展开。
/// - 离开播放器页：无论入口来源，统一按方案 A 反向收敛回当前底层迷你播放器位置。
/// - 系统开启「减少动态效果」时直接无动画切换。
class PlayerPageRoute<T> extends PageRoute<T> {
  PlayerPageRoute({
    required this.builder,
    this.launchMode = PlayerLaunchMode.fromMiniPlayer,
    this.sourceRect,
    this.sourceRadius = 22.0,
    super.settings,
  });

  final WidgetBuilder builder;
  final PlayerLaunchMode launchMode;
  final Rect? sourceRect;
  final double sourceRadius;

  static const Duration _reverseDuration = Duration(milliseconds: 260);

  @override
  bool get opaque => false;

  @override
  bool get maintainState => true;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => AppMotion.emphasized;

  @override
  Duration get reverseTransitionDuration => _reverseDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return builder(context);
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (AppMotion.isReduced(context)) return child;

    final isReversing =
        animation.status == AnimationStatus.reverse ||
        animation.status == AnimationStatus.dismissed;

    // 仅「从媒体点击进入」使用从底部向上展开；离开时统一收敛回迷你播放器。
    if (launchMode == PlayerLaunchMode.fromMedia && !isReversing) {
      return _BottomSlideTransition(animation: animation, child: child);
    }

    return _EdgeExpandTransition(
      animation: animation,
      isReversing: isReversing,
      preferredRect: isReversing ? null : sourceRect,
      sourceRadius: sourceRadius,
      child: child,
    );
  }
}

class _BottomSlideTransition extends StatelessWidget {
  const _BottomSlideTransition({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final raw = animation.value.clamp(0.0, 1.0);
        final eased = AppMotion.standardCurve.transform(raw);
        final opacity = (raw * 2.2).clamp(0.0, 1.0);
        return Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: ColoredBox(
                color: Colors.black.withValues(alpha: 0.22 * eased),
              ),
            ),
            FractionalTranslation(
              translation: Offset(0, 1 - eased),
              child: Opacity(opacity: opacity, child: child),
            ),
          ],
        );
      },
    );
  }
}

class _EdgeExpandTransition extends StatefulWidget {
  const _EdgeExpandTransition({
    required this.animation,
    required this.isReversing,
    required this.preferredRect,
    required this.sourceRadius,
    required this.child,
  });

  final Animation<double> animation;
  final bool isReversing;
  final Rect? preferredRect;
  final double sourceRadius;
  final Widget child;

  @override
  State<_EdgeExpandTransition> createState() => _EdgeExpandTransitionState();
}

class _EdgeExpandTransitionState extends State<_EdgeExpandTransition> {
  Rect? _cachedRect;
  bool _lastReversing = false;

  @override
  Widget build(BuildContext context) {
    // 切换为反向收敛时重新捕获当前底层页面 MiniPlayer 位置，确保准确回收到位。
    if (widget.isReversing != _lastReversing) {
      _lastReversing = widget.isReversing;
      _cachedRect = null;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportSize = Size(
          constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : MediaQuery.sizeOf(context).width,
          constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : MediaQuery.sizeOf(context).height,
        );
        final fullRect = Offset.zero & viewportSize;
        final anchorRect = _cachedRect ??=
            widget.preferredRect ??
            MiniPlayerAnchor.resolveRect(context, viewportSize: viewportSize);

        return AnimatedBuilder(
          animation: widget.animation,
          child: widget.child,
          builder: (context, child) {
            final raw = widget.animation.value.clamp(0.0, 1.0);
            final eased = widget.isReversing
                ? AppMotion.symmetricCurve.transform(raw)
                : AppMotion.standardCurve.transform(raw);
            final rect = Rect.lerp(anchorRect, fullRect, eased) ?? fullRect;
            final radius = lerpDouble(widget.sourceRadius, 0.0, eased) ?? 0.0;
            final opacity = (raw * 3.5).clamp(0.0, 1.0);

            return Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.18 * eased),
                  ),
                ),
                ClipRRect(
                  clipper: _RectRRectClipper(rect: rect, radius: radius),
                  child: Opacity(opacity: opacity, child: child),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _RectRRectClipper extends CustomClipper<RRect> {
  const _RectRRectClipper({required this.rect, required this.radius});

  final Rect rect;
  final double radius;

  @override
  RRect getClip(Size size) =>
      RRect.fromRectAndRadius(rect, Radius.circular(radius));

  @override
  bool shouldReclip(_RectRRectClipper oldClipper) =>
      oldClipper.rect != rect || oldClipper.radius != radius;
}
