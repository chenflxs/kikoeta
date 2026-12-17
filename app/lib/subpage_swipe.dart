import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Adds adjacent-tab swipes with Material 3 shared-axis slide+fade feedback
/// to views backed by a single filtered data set.
class SubpageSwipe extends StatefulWidget {
  const SubpageSwipe({
    super.key,
    required this.index,
    required this.count,
    required this.onChanged,
    required this.child,
  }) : assert(count > 0),
       assert(index >= 0 && index < count);

  final int index;
  final int count;
  final ValueChanged<int> onChanged;
  final Widget child;

  @override
  State<SubpageSwipe> createState() => _SubpageSwipeState();
}

class _SubpageSwipeState extends State<SubpageSwipe>
    with TickerProviderStateMixin {
  static const double _maxDragOffset = 26.0;
  static const double _maxEdgeResistance = 6.0;
  static const double _angleLockRatio = 1.4;
  static const double _angleLockMinSlop = 12.0;
  static const double _minFlingVelocity = 420.0;
  static const double _minFlingDistance = 36.0;

  late final _enterController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );
  late final _dragReturnController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  final _dragOffset = ValueNotifier<double>(0);

  double _distance = 0;
  double _dragReturnStart = 0;
  Offset _startGlobal = Offset.zero;
  int? _startIndex;
  bool _axisLockedHorizontal = false;
  bool _gestureRejected = false;
  double _enterSign = 1.0;
  bool _disableAnimations = false;

  @override
  void initState() {
    super.initState();
    _dragReturnController.addListener(_onDragReturnTick);
  }

  void _onDragReturnTick() {
    final t = Curves.easeOutCubic.transform(_dragReturnController.value);
    _dragOffset.value = _dragReturnStart * (1.0 - t);
  }

  void _resetTracking() {
    _distance = 0;
    _startIndex = null;
    _axisLockedHorizontal = false;
    _gestureRejected = false;
  }

  void _animateDragBack() {
    final current = _dragOffset.value;
    if (current.abs() < 0.1 || _disableAnimations) {
      _dragOffset.value = 0;
      return;
    }
    _dragReturnStart = current;
    _dragReturnController.forward(from: 0);
  }

  void _onStart(DragStartDetails details) {
    _dragReturnController.stop();
    _dragOffset.value = 0;
    _distance = 0;
    _startGlobal = details.globalPosition;
    _startIndex = widget.index;
    _axisLockedHorizontal = false;
    _gestureRejected = false;
  }

  void _onUpdate(DragUpdateDetails details) {
    if (_gestureRejected || _startIndex != widget.index) return;

    _distance += details.primaryDelta ?? 0;
    final dx = (details.globalPosition.dx - _startGlobal.dx).abs();
    final dy = (details.globalPosition.dy - _startGlobal.dy).abs();

    if (!_axisLockedHorizontal &&
        (dx >= _angleLockMinSlop || dy >= _angleLockMinSlop)) {
      if (dx >= dy * _angleLockRatio) {
        _axisLockedHorizontal = true;
      } else {
        _gestureRejected = true;
        _animateDragBack();
        return;
      }
    }

    if (!_axisLockedHorizontal && _distance.abs() < _angleLockMinSlop) {
      return;
    }

    if (_disableAnimations) return;

    final forward = Directionality.of(context) == TextDirection.ltr ? -1.0 : 1.0;
    final step = _distance.sign == forward ? 1 : -1;
    final target = widget.index + step;
    final hasTarget = target >= 0 && target < widget.count;

    final absDist = _distance.abs();
    final maxOffset = hasTarget ? _maxDragOffset : _maxEdgeResistance;
    final scale = hasTarget ? 130.0 : 120.0;
    _dragOffset.value =
        _distance.sign * maxOffset * (1.0 - math.exp(-absDist / scale));
  }

  void _onEnd(DragEndDetails details) {
    final distance = _distance;
    final startIndex = _startIndex;
    final rejected = _gestureRejected;
    _resetTracking();

    if (rejected || startIndex != widget.index) {
      _animateDragBack();
      return;
    }

    final width = context.size?.width ?? 360.0;
    final distanceThreshold = (width * 0.20).clamp(76.0, 120.0);
    final velocity = details.primaryVelocity ?? 0;

    final isDeliberateFling =
        velocity.abs() >= _minFlingVelocity &&
        distance.abs() >= _minFlingDistance &&
        velocity.sign == distance.sign;
    final isDeliberateDrag = distance.abs() >= distanceThreshold;

    if (!isDeliberateFling && !isDeliberateDrag) {
      _animateDragBack();
      return;
    }

    final forward = Directionality.of(context) == TextDirection.ltr ? -1.0 : 1.0;
    final next = widget.index + (distance.sign == forward ? 1 : -1);
    if (next >= 0 && next < widget.count) {
      _dragReturnController.stop();
      _dragOffset.value = 0;
      widget.onChanged(next);
    } else {
      _animateDragBack();
    }
  }

  void _onCancel() {
    _resetTracking();
    _animateDragBack();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (_disableAnimations) {
      _enterController.value = 1;
      _dragReturnController.stop();
      _dragOffset.value = 0;
    }
  }

  @override
  void didUpdateWidget(covariant SubpageSwipe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index || oldWidget.count != widget.count) {
      _resetTracking();
      _dragReturnController.stop();
      _dragOffset.value = 0;
    }
    if (oldWidget.index != widget.index) {
      final isForward = widget.index > oldWidget.index;
      final isLtr = Directionality.of(context) == TextDirection.ltr;
      _enterSign = (isForward == isLtr) ? 1.0 : -1.0;
      if (_disableAnimations) {
        _enterController.value = 1;
      } else {
        _enterController.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _enterController.dispose();
    _dragReturnController.removeListener(_onDragReturnTick);
    _dragReturnController.dispose();
    _dragOffset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      // An accepted Flutter drag ends even for PointerCancelEvent.
      onPointerCancel: (_) => _onCancel(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: _onStart,
        onHorizontalDragUpdate: _onUpdate,
        onHorizontalDragEnd: _onEnd,
        onHorizontalDragCancel: _onCancel,
        child: AnimatedBuilder(
          animation: Listenable.merge([_enterController, _dragOffset]),
          child: widget.child,
          builder: (context, child) {
            final enterVal = _enterController.value;
            final dragPx = _dragOffset.value;
            final isIdle = enterVal >= 1.0 && dragPx.abs() < 0.01;

            var enterFrac = 0.0;
            var enterOpacity = 1.0;
            if (enterVal < 1.0) {
              final t = Curves.easeOutCubic.transform(enterVal);
              enterFrac = _enterSign * 0.07 * (1.0 - t);
              enterOpacity = Curves.easeOutCubic.transform(
                (enterVal / 0.85).clamp(0.0, 1.0),
              );
            }

            var dragOpacity = 1.0;
            if (dragPx.abs() >= 0.01) {
              final dragFrac = (dragPx.abs() / _maxDragOffset).clamp(0.0, 1.0);
              dragOpacity = 1.0 - dragFrac * 0.12;
            }

            // Keep wrapper depth constant so child StatefulWidgets preserve State.
            return ClipRect(
              clipBehavior: isIdle ? Clip.none : Clip.hardEdge,
              child: FractionalTranslation(
                translation: Offset(enterFrac, 0),
                child: Transform.translate(
                  offset: Offset(dragPx, 0),
                  child: Opacity(
                    opacity: (enterOpacity * dragOpacity).clamp(0.0, 1.0),
                    child: child,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
