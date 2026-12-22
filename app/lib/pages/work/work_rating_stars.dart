part of '../work_page.dart';

/// 单颗评分星：灰底上按 [fill]（0~1）比例叠一层彩色星。
class _StarButton extends StatelessWidget {
  final double fill;
  final Color color;
  final VoidCallback onTap;

  const _StarButton({
    required this.fill,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(right: 2),
        child: SizedBox(
          width: 18,
          height: 18,
          child: Stack(
            children: [
              Icon(Icons.star, size: 17, color: p.dim),
              ClipRect(
                child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: fill.clamp(0.0, 1.0),
                  child: Icon(Icons.star, size: 17, color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 评分星行：用一个动画控制器把「填充值 + 颜色」从当前状态连续过渡到
/// 新状态（首次加载从 0 填充），避免多段动画叠加造成中途停止或跳变。
/// 已打分时额外显示一颗黄星表示平均分。
class _RatingStars extends StatefulWidget {
  final double value;
  final bool rated;
  final String text;
  final Color activeColor;
  final ValueChanged<int> onRate;
  final VoidCallback onClear;

  const _RatingStars({
    required this.value,
    required this.rated,
    required this.text,
    required this.activeColor,
    required this.onRate,
    required this.onClear,
  });

  @override
  State<_RatingStars> createState() => _RatingStarsState();
}

class _RatingStarsState extends State<_RatingStars>
    with SingleTickerProviderStateMixin {
  static const _yellow = Color(0xFFF5B301);
  static const _curve = AppMotion.standardCurve;

  late final AnimationController _controller;
  double _fromValue = 0;
  double _toValue = 0;
  Color _fromColor = _yellow;
  Color _toColor = _yellow;

  Color get _targetColor => widget.rated ? widget.activeColor : _yellow;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: AppMotion.emphasized,
    );
    _toValue = widget.value;
    _toColor = _targetColor;
    _fromColor = _toColor;
    _controller.forward(from: 0);
  }

  @override
  void didUpdateWidget(covariant _RatingStars oldWidget) {
    super.didUpdateWidget(oldWidget);
    final targetColor = _targetColor;
    if (widget.value == _toValue && targetColor == _toColor) return;
    final t = _curve.transform(_controller.value);
    _fromValue = _fromValue + (_toValue - _fromValue) * t;
    _fromColor = Color.lerp(_fromColor, _toColor, t)!;
    _toValue = widget.value;
    _toColor = targetColor;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _curve.transform(_controller.value);
        final value = _fromValue + (_toValue - _fromValue) * t;
        final color = Color.lerp(_fromColor, _toColor, t)!;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 5; i++)
              _StarButton(
                fill: (value - i).clamp(0.0, 1.0),
                color: color,
                // 已打分时再次点击自己打的那个分值 = 取消打分。
                onTap: widget.rated && widget.value == i + 1
                    ? widget.onClear
                    : () => widget.onRate(i + 1),
              ),
            const SizedBox(width: 6),
            AnimatedSize(
              duration: AppMotion.duration(context, AppMotion.short),
              curve: _curve,
              child: widget.rated
                  ? const Padding(
                      padding: EdgeInsets.only(right: 3),
                      child: Icon(Icons.star, size: 14, color: _yellow),
                    )
                  : const SizedBox.shrink(),
            ),
            Text(widget.text, style: TextStyle(fontSize: 12, color: p.muted)),
          ],
        );
      },
    );
  }
}

class _WorkMenuEntry extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool destructive;

  const _WorkMenuEntry({
    required this.icon,
    required this.label,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = destructive ? Theme.of(context).colorScheme.error : null;
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 12),
        Text(label, style: TextStyle(color: color)),
      ],
    );
  }
}
