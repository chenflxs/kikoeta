import 'package:flutter/material.dart';

import '../motion/app_motion.dart';
import '../theme/app_theme.dart';

/// 脉冲范围：向子树提供呼吸动画的值，由占位块各自按此改变自身颜色。
///
/// 以前是拿 `FadeTransition` 包住整个骨架网格，那会让每帧多一次覆盖整块
/// 网格的离屏合成；现在只让纯色占位块重绘，不产生 saveLayer。
class Pulse extends StatefulWidget {
  final Widget child;
  const Pulse({super.key, required this.child});

  /// 最近的脉冲动画（没有 Pulse 祖先时为 null）
  static Animation<double>? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PulseScope>()?.animation;

  @override
  State<Pulse> createState() => _PulseState();
}

class _PulseScope extends InheritedWidget {
  final Animation<double> animation;
  const _PulseScope({required this.animation, required super.child});

  @override
  bool updateShouldNotify(_PulseScope oldWidget) =>
      oldWidget.animation != animation;
}

class _PulseState extends State<Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: AppMotion.pulse,
    value: 1.0,
  );
  late final Animation<double> _a = Tween(
    begin: 0.45,
    end: 1.0,
  ).animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut));

  bool _wasReduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = AppMotion.isReduced(context);
    if (reduced) {
      if (_c.isAnimating || !_wasReduced) {
        _c.stop();
        _c.value = 1.0;
      }
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
    _wasReduced = reduced;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _PulseScope(animation: _a, child: widget.child);
}

/// 骨架占位块
class SkeletonBox extends StatelessWidget {
  final double? width;
  final double height;
  final double radius;
  const SkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = 8,
  });

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final pulse = Pulse.of(context);
    if (pulse == null) return _box(p.surface3);
    return AnimatedBuilder(
      animation: pulse,
      builder: (context, _) => _box(
        Color.lerp(
          p.surface3.withValues(alpha: p.surface3.a * .45),
          p.surface3,
          pulse.value,
        )!,
      ),
    );
  }

  Widget _box(Color color) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}
