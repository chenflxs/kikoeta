import 'package:flutter/material.dart';

import '../motion/app_motion.dart';

/// Keeps navigation pages mounted while animating transitions with the same
/// horizontal shared-axis slide (`±7%` enter, `∓3%` exit) and dual-layer
/// cross-fade used by [SubpageSwipe], so switching tabs feels cohesive.
class NavigationPageStack extends StatefulWidget {
  const NavigationPageStack({
    super.key,
    required this.index,
    required this.children,
  });

  final int index;
  final List<Widget> children;

  @override
  State<NavigationPageStack> createState() => _NavigationPageStackState();
}

class _NavigationPageStackState extends State<NavigationPageStack>
    with SingleTickerProviderStateMixin {
  static const double _outgoingSlideFrac = 0.03;
  static const double _incomingSlideFrac = 0.07;

  late final _controller = AnimationController(
    vsync: this,
    duration: AppMotion.tab,
    value: 1,
  );
  int? _previousIndex;
  double _enterSign = 1.0;
  bool _disableAnimations = false;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener(_onAnimationStatus);
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _previousIndex != null) {
      setState(() => _previousIndex = null);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = AppMotion.isReduced(context);
    if (_disableAnimations) {
      _previousIndex = null;
      _controller.value = 1;
    }
  }

  @override
  void didUpdateWidget(covariant NavigationPageStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_previousIndex != null && _previousIndex! >= widget.children.length) {
      _previousIndex = null;
    }
    if (oldWidget.index != widget.index) {
      if (_disableAnimations) {
        _previousIndex = null;
        _controller.value = 1;
      } else {
        final isForward = widget.index > oldWidget.index;
        final isLtr =
            (Directionality.maybeOf(context) ?? TextDirection.ltr) ==
            TextDirection.ltr;
        _enterSign = (isForward == isLtr) ? 1.0 : -1.0;
        _previousIndex =
            oldWidget.index >= 0 && oldWidget.index < widget.children.length
            ? oldWidget.index
            : null;
        _controller.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onAnimationStatus);
    _controller.dispose();
    super.dispose();
  }

  Widget _buildTransitionLayer({
    required Widget child,
    required bool isCurrent,
    required bool isPrevious,
  }) {
    return AnimatedBuilder(
      animation: _controller,
      child: child,
      builder: (context, stableChild) {
        final v = _controller.value;
        var dx = 0.0;
        var opacity = 1.0;

        if (isPrevious) {
          final outT = AppMotion.symmetricCurve.transform(
            (v / 0.55).clamp(0.0, 1.0),
          );
          dx = -_enterSign * _outgoingSlideFrac * AppMotion.standardCurve.transform(v);
          // Keep opacity at 0.0 through v == 1.0 until _onAnimationStatus
          // clears _previousIndex and moves the outgoing slot offstage.
          opacity = 1.0 - outT;
        } else if (isCurrent && _previousIndex != null) {
          final inT = AppMotion.standardCurve.transform(
            ((v - 0.12) / 0.88).clamp(0.0, 1.0),
          );
          dx = _enterSign * _incomingSlideFrac * (1.0 - inT);
          opacity = inT;
        } else if (!isCurrent) {
          opacity = 0.0;
        }

        // Keep the ancestor wrapper structure constant between idle and active
        // states so child StatefulWidgets never unmount when animation begins;
        // at offset=0 / opacity=1.0 Flutter skips transforms and saveLayer.
        return FractionalTranslation(
          translation: Offset(dx, 0),
          child: Opacity(opacity: opacity, child: stableChild),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasPrevious = _previousIndex != null;

    return ClipRect(
      clipBehavior: hasPrevious ? Clip.hardEdge : Clip.none,
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (var i = 0; i < widget.children.length; i++)
            () {
              final isCurrent = i == widget.index;
              final isPrevious = hasPrevious && i == _previousIndex;
              final isVisible = isCurrent || isPrevious;

              // Keep slot index stable so page State & scroll controllers survive;
              // only visible slots stay onstage and only the active tab receives input.
              return Offstage(
                offstage: !isVisible,
                child: TickerMode(
                  enabled: isVisible,
                  child: IgnorePointer(
                    ignoring: !isCurrent,
                    child: _buildTransitionLayer(
                      child: widget.children[i],
                      isCurrent: isCurrent,
                      isPrevious: isPrevious,
                    ),
                  ),
                ),
              );
            }(),
        ],
      ),
    );
  }
}
