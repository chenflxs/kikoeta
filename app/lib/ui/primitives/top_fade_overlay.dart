import 'package:flutter/material.dart';

/// 极窄顶部边缘微渐变：仅柔化列表顶边裁切线，不让下方内容发雾。
/// 内部使用 [IgnorePointer]，不阻挡下方列表滚动与点击。
class TopFadeOverlay extends StatelessWidget {
  const TopFadeOverlay({super.key, required this.height, this.color});

  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final base = color ?? Theme.of(context).scaffoldBackgroundColor;
    return IgnorePointer(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0.0, 0.42, 1.0],
              colors: [
                base,
                base.withValues(alpha: 0.42),
                base.withValues(alpha: 0.0),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
