part of '../player_page.dart';

/// 单行文本：宽度足够时居中静止；超出时先停顿，再无缝首尾循环横向滚动。
/// 参考 pub 社区 marquee 包的做法（两份文本 + 间距构成完整循环周期）。
/// 每次布局只做一次 TextPainter 测量；动画仅在溢出且允许动态效果时运行，
/// 每帧只改 Transform 偏移，不触发子树重建。
class _MarqueeText extends StatefulWidget {
  const _MarqueeText({required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<_MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<_MarqueeText>
    with SingleTickerProviderStateMixin {
  static const double _pxPerSecond = 32;
  static const double _pauseMs = 1500;
  static const double _gap = 48;

  late final AnimationController _ctrl = AnimationController(vsync: this);
  Animation<double>? _offset;
  double _textWidth = 0;
  bool _shouldScroll = false;
  String? _lastText;
  TextStyle? _lastStyle;
  TextScaler? _lastTextScaler;
  bool? _lastReduceMotion;
  double _lastWidth = -1;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _sync(
    double maxWidth,
    TextStyle effectiveStyle,
    TextScaler textScaler,
    bool reduceMotion,
  ) {
    if (maxWidth == _lastWidth &&
        widget.text == _lastText &&
        effectiveStyle == _lastStyle &&
        textScaler == _lastTextScaler &&
        reduceMotion == _lastReduceMotion) {
      return;
    }
    _lastWidth = maxWidth;
    _lastText = widget.text;
    _lastStyle = effectiveStyle;
    _lastTextScaler = textScaler;
    _lastReduceMotion = reduceMotion;

    final painter = TextPainter(
      text: TextSpan(text: widget.text, style: effectiveStyle),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    _textWidth = painter.width;
    painter.dispose();

    _shouldScroll = !reduceMotion && _textWidth > maxWidth;
    if (!_shouldScroll) {
      _ctrl.stop();
      _ctrl.value = 0;
      _offset = null;
      return;
    }

    final cycleDistance = _textWidth + _gap;
    final scrollMs = cycleDistance / _pxPerSecond * 1000;
    _ctrl.duration = Duration(milliseconds: (_pauseMs + scrollMs).round());
    _offset = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween(0.0), weight: _pauseMs),
      TweenSequenceItem(
        tween: Tween(begin: 0.0, end: cycleDistance),
        weight: scrollMs,
      ),
    ]).animate(_ctrl);
    _ctrl.repeat();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(widget.style);
    final textScaler = MediaQuery.textScalerOf(context);
    final reduceMotion = AppMotion.isReduced(context);
    return LayoutBuilder(
      builder: (ctx, c) {
        _sync(c.maxWidth, effectiveStyle, textScaler, reduceMotion);
        final offset = _offset;
        if (!_shouldScroll || offset == null) {
          return Align(
            alignment: Alignment.center,
            child: Text(
              widget.text,
              style: effectiveStyle,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
            ),
          );
        }
        final label = Text(
          widget.text,
          style: effectiveStyle,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.visible,
        );
        final track = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            label,
            const SizedBox(width: _gap),
            ExcludeSemantics(child: label),
          ],
        );
        return ClipRect(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => const LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                Colors.transparent,
                Colors.white,
                Colors.white,
                Colors.transparent,
              ],
              stops: [0.0, 0.06, 0.94, 1.0],
            ).createShader(bounds),
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              minWidth: 0,
              maxWidth: double.infinity,
              child: AnimatedBuilder(
                animation: offset,
                child: track,
                builder: (_, child) => Transform.translate(
                  offset: Offset(-offset.value, 0),
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PlayerPageScrollBehavior extends MaterialScrollBehavior {
  const _PlayerPageScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
    PointerDeviceKind.trackpad,
  };
}

/// 播放进度条：常态为标准 Slider；打开、缓冲或重连时保持可拖拽定位，
/// 并在未播放区域显示从右向左弹性滑入的单个数据块加载动效。
class _PlaybackProgressBar extends StatefulWidget {
  const _PlaybackProgressBar({
    required this.value,
    required this.secondaryValue,
    required this.max,
    required this.loading,
    required this.activeColor,
    required this.inactiveColor,
    required this.onChanged,
    required this.height,
    required this.showThumb,
  });

  final double value;
  final double secondaryValue;
  final double max;
  final bool loading;
  final Color activeColor;
  final Color inactiveColor;
  final ValueChanged<double> onChanged;
  final double height;
  final bool showThumb;

  @override
  State<_PlaybackProgressBar> createState() => _PlaybackProgressBarState();
}

class _PlaybackProgressBarState extends State<_PlaybackProgressBar>
    with SingleTickerProviderStateMixin {
  static const double _overlayRadius = 12.0;

  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1150),
  );
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = AppMotion.isReduced(context);
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant _PlaybackProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loading != widget.loading) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    final shouldAnimate = widget.loading && !_reduceMotion;
    if (shouldAnimate) {
      if (!_ctrl.isAnimating) _ctrl.repeat();
    } else {
      if (_ctrl.isAnimating) _ctrl.stop();
      if (!widget.loading) _ctrl.value = 0;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveMax = math.max(widget.max, 1.0);
    final clampedValue = widget.value.clamp(0.0, effectiveMax);
    final clampedSecondary = widget.secondaryValue.clamp(0.0, effectiveMax);
    final horizontalInset = widget.showThumb ? _overlayRadius : 0.0;

    return SizedBox(
      height: widget.height,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.loading)
            Positioned.fill(
              child: IgnorePointer(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: horizontalInset),
                  child: Center(
                    child: SizedBox(
                      height: 4,
                      width: double.infinity,
                      child: RepaintBoundary(
                        child: CustomPaint(
                          painter: _LoadingProgressTrackPainter(
                            progress: _ctrl,
                            playedFraction: clampedValue / effectiveMax,
                            bufferedFraction: clampedSecondary / effectiveMax,
                            activeColor: widget.activeColor,
                            inactiveColor: widget.inactiveColor,
                            staticFallback: _reduceMotion,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              trackShape: const RoundedRectSliderTrackShape(),
              thumbShape: widget.showThumb
                  ? const RoundSliderThumbShape(enabledThumbRadius: 6)
                  : SliderComponentShape.noThumb,
              overlayShape: widget.showThumb
                  ? const RoundSliderOverlayShape(overlayRadius: _overlayRadius)
                  : SliderComponentShape.noOverlay,
              thumbColor: widget.activeColor,
              overlayColor: widget.activeColor.withValues(alpha: .12),
            ),
            child: Slider(
              value: clampedValue,
              secondaryTrackValue: clampedSecondary,
              max: effectiveMax,
              activeColor: widget.loading
                  ? Colors.transparent
                  : widget.activeColor,
              secondaryActiveColor: widget.loading
                  ? Colors.transparent
                  : widget.activeColor.withValues(alpha: .32),
              inactiveColor: widget.loading
                  ? Colors.transparent
                  : widget.inactiveColor,
              thumbColor: widget.activeColor,
              onChanged: widget.onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadingProgressTrackPainter extends CustomPainter {
  const _LoadingProgressTrackPainter({
    required this.progress,
    required this.playedFraction,
    required this.bufferedFraction,
    required this.activeColor,
    required this.inactiveColor,
    required this.staticFallback,
  }) : super(repaint: progress);

  static const Curve _headCurve = Interval(
    0.0,
    0.78,
    curve: Cubic(0.16, 1.0, 0.30, 1.0),
  );
  static const Curve _tailCurve = Interval(
    0.14,
    0.94,
    curve: Cubic(0.45, 0.0, 0.22, 1.0),
  );

  final Animation<double> progress;
  final double playedFraction;
  final double bufferedFraction;
  final Color activeColor;
  final Color inactiveColor;
  final bool staticFallback;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final rect = Offset.zero & size;
    final trackRadius = Radius.circular(size.height / 2);
    final trackRRect = RRect.fromRectAndRadius(rect, trackRadius);

    canvas.save();
    canvas.clipRRect(trackRRect);

    // 基础轨道、已缓冲段与当前已播放段（已播放段保持正常不透明度）。
    canvas.drawRect(rect, Paint()..color = inactiveColor);
    if (bufferedFraction > 0) {
      canvas.drawRect(
        Rect.fromLTWH(
          0,
          0,
          size.width * bufferedFraction.clamp(0.0, 1.0),
          size.height,
        ),
        Paint()..color = activeColor.withValues(alpha: .32),
      );
    }
    final playedX = size.width * playedFraction.clamp(0.0, 1.0);
    if (playedX > 0) {
      canvas.drawRect(
        Rect.fromLTWH(0, 0, playedX, size.height),
        Paint()..color = activeColor,
      );
    }

    // 在未播放区域从右向左发送单个弹性数据块。
    final unplayedWidth = size.width - playedX;
    if (unplayedWidth > 2.0) {
      canvas.save();
      canvas.clipRect(Rect.fromLTRB(playedX, 0, size.width, size.height));
      final t = staticFallback ? 0.34 : progress.value;
      final leftEdge = size.width - _headCurve.transform(t) * unplayedWidth;
      final rightEdge = size.width - _tailCurve.transform(t) * unplayedWidth;
      if (rightEdge - leftEdge > 0.5) {
        final blockRect = Rect.fromLTRB(leftEdge, 0, rightEdge, size.height);
        final headHighlight = Color.lerp(activeColor, Colors.white, 0.38)!;
        final blockPaint = Paint()
          ..shader = LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              headHighlight,
              activeColor,
              activeColor.withValues(alpha: .65),
            ],
            stops: const [0.0, 0.45, 1.0],
          ).createShader(blockRect);
        canvas.drawRRect(
          RRect.fromRectAndRadius(blockRect, trackRadius),
          blockPaint,
        );
      }
      canvas.restore();
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LoadingProgressTrackPainter oldDelegate) {
    return oldDelegate.playedFraction != playedFraction ||
        oldDelegate.bufferedFraction != bufferedFraction ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.inactiveColor != inactiveColor ||
        oldDelegate.staticFallback != staticFallback;
  }
}

/// 歌词搜索栏：收起时为右上角 40×40 圆形按钮，点击后锚定右缘向左平滑展开为完整搜索框。
class _ExpandableLyricSearchBar extends StatefulWidget {
  const _ExpandableLyricSearchBar({
    required this.open,
    required this.hasLyrics,
    required this.controller,
    required this.matchCurrent,
    required this.matchTotal,
    required this.palette,
    required this.searchTooltip,
    required this.searchHint,
    required this.onOpen,
    required this.onClose,
    required this.onChanged,
    required this.onPrevious,
    required this.onNext,
  });

  final bool open;
  final bool hasLyrics;
  final TextEditingController controller;
  final int matchCurrent;
  final int matchTotal;
  final Palette palette;
  final String searchTooltip;
  final String searchHint;
  final VoidCallback onOpen;
  final VoidCallback onClose;
  final ValueChanged<String> onChanged;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  State<_ExpandableLyricSearchBar> createState() =>
      _ExpandableLyricSearchBarState();
}

class _ExpandableLyricSearchBarState extends State<_ExpandableLyricSearchBar>
    with SingleTickerProviderStateMixin {
  static const double _collapsedSize = 40.0;

  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: AppMotion.tab,
    reverseDuration: AppMotion.medium,
  );
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _ctrl,
    curve: AppMotion.standardCurve,
    reverseCurve: AppMotion.exitCurve,
  );
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _ctrl.value = widget.open ? 1.0 : 0.0;
    _ctrl.addStatusListener(_onStatusChanged);
  }

  void _onStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted) {
      setState(() {});
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = AppMotion.isReduced(context);
    if (_reduceMotion) {
      _ctrl.value = widget.open ? 1.0 : 0.0;
    }
  }

  @override
  void didUpdateWidget(covariant _ExpandableLyricSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.open != widget.open) {
      if (_reduceMotion) {
        _ctrl.value = widget.open ? 1.0 : 0.0;
      } else if (widget.open) {
        _ctrl.forward();
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _ctrl.removeStatusListener(_onStatusChanged);
    _curve.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = math.max(_collapsedSize, constraints.maxWidth);
        return AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            final t = _curve.value;
            final width = _collapsedSize + (maxWidth - _collapsedSize) * t;
            final radius = 20.0 - 8.0 * t;
            final bgColor = Color.lerp(
              widget.palette.surface2.withValues(alpha: .78),
              widget.palette.surface2,
              t,
            )!;
            final borderColor = Color.lerp(
              widget.palette.line,
              widget.palette.accent,
              t,
            )!;
            final showExpanded = widget.open || !_ctrl.isDismissed;
            final contentOpacity = ((t - 0.12) / 0.88).clamp(0.0, 1.0);

            return Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: width,
                height: _collapsedSize,
                child: Material(
                  color: bgColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(radius),
                    side: BorderSide(color: borderColor),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: showExpanded
                      ? IgnorePointer(
                          ignoring: !widget.open,
                          child: ClipRect(
                            child: OverflowBox(
                              alignment: Alignment.centerLeft,
                              minWidth: maxWidth,
                              maxWidth: maxWidth,
                              minHeight: _collapsedSize,
                              maxHeight: _collapsedSize,
                              child: SizedBox(
                                width: maxWidth,
                                height: _collapsedSize,
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 10),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.search,
                                        size: 16,
                                        color: widget.palette.dim,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Opacity(
                                          opacity: contentOpacity,
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: TextField(
                                                  controller: widget.controller,
                                                  autofocus: widget.open,
                                                  onChanged: widget.onChanged,
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    color: widget.palette.text,
                                                  ),
                                                  decoration: InputDecoration(
                                                    hintText: widget.searchHint,
                                                    hintStyle: TextStyle(
                                                      fontSize: 12,
                                                      color: widget.palette.dim,
                                                    ),
                                                    border: InputBorder.none,
                                                    isDense: true,
                                                  ),
                                                ),
                                              ),
                                              Text(
                                                '${widget.matchCurrent}/${widget.matchTotal}',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: widget.palette.dim,
                                                ),
                                              ),
                                              IconButton(
                                                onPressed:
                                                    widget.matchTotal == 0
                                                    ? null
                                                    : widget.onPrevious,
                                                icon: const Icon(
                                                  Icons.keyboard_arrow_up,
                                                  size: 18,
                                                ),
                                                visualDensity:
                                                    VisualDensity.compact,
                                              ),
                                              IconButton(
                                                onPressed:
                                                    widget.matchTotal == 0
                                                    ? null
                                                    : widget.onNext,
                                                icon: const Icon(
                                                  Icons.keyboard_arrow_down,
                                                  size: 18,
                                                ),
                                                visualDensity:
                                                    VisualDensity.compact,
                                              ),
                                              IconButton(
                                                onPressed: widget.onClose,
                                                icon: const Icon(
                                                  Icons.close,
                                                  size: 17,
                                                ),
                                                visualDensity:
                                                    VisualDensity.compact,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      : IconButton(
                          onPressed: widget.onOpen,
                          tooltip: widget.searchTooltip,
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.search,
                            size: 19,
                            color: widget.hasLyrics
                                ? widget.palette.text
                                : widget.palette.dim,
                          ),
                        ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
