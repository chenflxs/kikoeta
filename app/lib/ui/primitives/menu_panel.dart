import 'package:flutter/material.dart';

import '../motion/app_motion.dart';
import '../theme/app_theme.dart';

/// 通用下拉菜单项（单选圆点 / 复选勾）
class MenuItem extends StatelessWidget {
  final String label;
  final bool selected;
  final bool checkbox;
  final bool indeterminate;
  final VoidCallback? onTap;
  final bool enabled;
  const MenuItem({
    super.key,
    required this.label,
    required this.selected,
    this.onTap,
    this.checkbox = false,
    this.indeterminate = false,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final duration = AppMotion.duration(context, AppMotion.micro);
    return Opacity(
      opacity: enabled ? 1 : 0.38,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: selected || indeterminate
                ? p.accent.withValues(alpha: .08)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    color: selected || indeterminate ? p.accent : p.muted,
                    fontWeight: selected || indeterminate
                        ? FontWeight.w600
                        : FontWeight.normal,
                  ),
                ),
              ),
              if (checkbox)
                AnimatedContainer(
                  duration: duration,
                  curve: AppMotion.standardCurve,
                  width: 19,
                  height: 19,
                  decoration: BoxDecoration(
                    color: selected || indeterminate
                        ? p.accent
                        : Colors.transparent,
                    border: Border.all(
                      color: selected || indeterminate ? p.accent : p.dim,
                      width: 1.5,
                    ),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: selected
                      ? const Icon(Icons.check, size: 13, color: Colors.white)
                      : indeterminate
                      ? Center(
                          child: Container(
                            width: 9,
                            height: 2,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        )
                      : null,
                )
              else
                AnimatedContainer(
                  duration: duration,
                  curve: AppMotion.standardCurve,
                  width: 17,
                  height: 17,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? p.accent : Colors.transparent,
                    border: Border.all(
                      color: selected ? p.accent : p.dim,
                      width: 1.5,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class MenuPanel extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final List<Widget>? footer;
  const MenuPanel({
    super.key,
    required this.title,
    required this.children,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return Container(
      width: 176,
      padding: const EdgeInsets.all(7),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.line),
        boxShadow: const [
          BoxShadow(
            color: Colors.black38,
            blurRadius: 40,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 7, 12, 8),
            child: Text(
              title,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: .6,
                color: p.dim,
              ),
            ),
          ),
          ...children,
          if (footer != null) ...[
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Divider(height: 1),
            ),
            ...footer!,
          ],
        ],
      ),
    );
  }
}
