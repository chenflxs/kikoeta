import 'package:flutter/material.dart';

/// Keeps navigation pages mounted while animating transitions with a subtle
/// vertical lift and dual-layer cross-fade so the outgoing page never flashes
/// away in a single frame.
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
  static const double _outgoingLiftPx = -6.0;
  static const double _incomingLiftPx = 16.0;

  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );
  int? _previousIndex;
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
    _disableAnimations = MediaQuery.disableAnimationsOf(context);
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
        var dy = 0.0;
        var opacity = 1.0;

        if (isPrevious) {
          final outT = Curves.easeInOutCubic.transform(
            (v / 0.55).clamp(0.0, 1.0),
          );
          dy = _outgoingLiftPx * Curves.easeOutCubic.transform(v);
          // Keep opacity at 0.0 through v == 1.0 until _onAnimationStatus
          // clears _previousIndex and moves the outgoing slot offstage.
          opacity = 1.0 - outT;
        } else if (isCurrent && _previousIndex != null) {
          final inT = Curves.easeOutCubic.transform(
            ((v - 0.12) / 0.88).clamp(0.0, 1.0),
          );
          dy = _incomingLiftPx * (1.0 - inT);
          opacity = inT;
        } else if (!isCurrent) {
          opacity = 0.0;
        }

        // Keep the ancestor wrapper structure constant between idle and active
        // states so child StatefulWidgets never unmount when animation begins;
        // at offset=0 / opacity=1.0 Flutter skips transforms and saveLayer.
        return Transform.translate(
          offset: Offset(0, dy),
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
