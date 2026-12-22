import 'package:flutter/material.dart';

import '../motion/app_motion.dart';
import '../theme/app_theme.dart';

/// 统一的悬浮控件装饰（胶囊分类、排序下拉、升/降序与筛选按钮）。
///
/// - 浅色模式：`p.mini` 半透明亮底 + 柔和冷灰阴影，与背景拉开层次。
/// - 深色模式：`p.mini` 底色 + `p.border` 描边 + 深沉投影，避免在深背景上发糊。
/// - 选中态：`p.accent` 实底 + 柔和蓝色投影。
/// - 激活态（未选中但已启用筛选/升序）：高亮描边 `p.accent`。
BoxDecoration floatingControlDecoration(
  Palette p,
  Brightness brightness, {
  bool selected = false,
  bool active = false,
  double radius = 999,
}) {
  final isDark = brightness == Brightness.dark;
  final Color bg = selected ? p.accent : p.mini;
  final Color borderColor = selected
      ? p.accent
      : active
      ? p.accent
      : isDark
      ? p.border
      : p.line;
  final List<BoxShadow> shadows = selected
      ? [
          BoxShadow(
            color: p.accent.withValues(alpha: isDark ? 0.34 : 0.24),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ]
      : isDark
      ? [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.36),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ]
      : [
          BoxShadow(
            color: const Color(0xFF17233D).withValues(alpha: 0.09),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
          BoxShadow(
            color: const Color(0xFF17233D).withValues(alpha: 0.04),
            blurRadius: 3,
            offset: const Offset(0, 1),
          ),
        ];

  return BoxDecoration(
    color: bg,
    border: Border.all(color: borderColor),
    borderRadius: BorderRadius.circular(radius),
    boxShadow: shadows,
  );
}

class Pill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget? trailing;
  final bool wrapLabel;
  final bool floating;
  const Pill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.trailing,
    this.wrapLabel = false,
    this.floating = false,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final p = brightness == Brightness.dark ? AppColors.dark : AppColors.light;
    final title = Text(
      label,
      style: TextStyle(
        fontSize: 12.5,
        color: selected ? Colors.white : p.muted,
      ),
    );
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppMotion.duration(context, AppMotion.micro),
        curve: AppMotion.standardCurve,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: floating
            ? floatingControlDecoration(p, brightness, selected: selected)
            : BoxDecoration(
                color: selected ? p.accent : p.surface,
                border: Border.all(color: selected ? p.accent : p.line),
                borderRadius: BorderRadius.circular(999),
              ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (wrapLabel) Flexible(child: title) else title,
            if (trailing != null) ...[const SizedBox(width: 5), trailing!],
          ],
        ),
      ),
    );
  }
}
