import 'package:flutter/widgets.dart';

import '../interaction/smooth_scroll.dart';

/// 按可用宽度自适应列数的网格（竖屏约 2 列，横屏/宽窗自动增加）。
/// 行式懒加载：仅构建可视行，滚出视口的卡片会被回收，
/// 每张卡片包一层 RepaintBoundary 隔离重绘。
/// 鼠标滚轮由 [SmoothWheelScope] 接管为逐帧缓动（见 smooth_scroll.dart）。
class ResponsiveGrid extends StatelessWidget {
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final EdgeInsetsGeometry padding;
  final ScrollPhysics? physics;
  final ScrollController? controller;
  final double maxTileWidth;
  final double aspect;
  const ResponsiveGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.padding = EdgeInsets.zero,
    this.physics,
    this.controller,
    this.maxTileWidth = 210,
    this.aspect = .68,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (ctx, c) {
        final cols = (c.maxWidth / maxTileWidth).floor().clamp(2, 8);
        const gap = 13.0;
        final tile = (c.maxWidth - gap * (cols - 1)) / cols;
        final rows = (itemCount + cols - 1) ~/ cols;
        return SmoothListView.builder(
          controller: controller,
          padding: padding,
          physics: physics,
          itemCount: rows,
          itemBuilder: (ctx, r) {
            final start = r * cols;
            final end = start + cols > itemCount ? itemCount : start + cols;
            return Padding(
              padding: EdgeInsets.only(top: r == 0 ? 0 : gap),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = start; i < end; i++) ...[
                    if (i > start) const SizedBox(width: gap),
                    SizedBox(
                      width: tile,
                      child: RepaintBoundary(child: itemBuilder(ctx, i)),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }
}
