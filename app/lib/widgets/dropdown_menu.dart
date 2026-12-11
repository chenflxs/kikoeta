import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SemanticsRole;
import 'package:flutter/services.dart';

import '../theme.dart';

const Duration kDropdownOpenDuration = Duration(milliseconds: 180);
const Duration kDropdownCloseDuration = Duration(milliseconds: 130);
const Curve kDropdownOpenCurve = Curves.easeOutCubic;
const Curve kDropdownCloseCurve = Curves.easeInCubic;
const double kDropdownClosedScale = 0.96;
const double kDropdownSlideDistance = 6.0;
const double kDropdownCloseSlideDistance = 4.0;

Palette _paletteOf(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;

/// Smoothly rotates a downward chevron 180° while its menu is open.
class DropdownChevron extends StatelessWidget {
  final bool isOpen;
  final IconData icon;
  final double size;
  final Color? color;

  const DropdownChevron({
    super.key,
    required this.isOpen,
    this.icon = Icons.keyboard_arrow_down_rounded,
    this.size = 16,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return AnimatedRotation(
      turns: isOpen ? 0.5 : 0.0,
      duration: disableAnimations ? Duration.zero : kDropdownOpenDuration,
      curve: kDropdownOpenCurve,
      child: Icon(icon, size: size, color: color),
    );
  }
}

/// Shared GPU-composited enter/exit motion for dropdown surfaces.
class _DropdownMotion extends StatefulWidget {
  final Animation<double> animation;
  final bool openUpward;
  final Alignment scaleAlignment;
  final Widget child;

  const _DropdownMotion({
    required this.animation,
    required this.openUpward,
    required this.scaleAlignment,
    required this.child,
  });

  @override
  State<_DropdownMotion> createState() => _DropdownMotionState();
}

class _DropdownMotionState extends State<_DropdownMotion> {
  late CurvedAnimation _curved = _createCurve();

  CurvedAnimation _createCurve() => CurvedAnimation(
    parent: widget.animation,
    curve: kDropdownOpenCurve,
    reverseCurve: kDropdownCloseCurve.flipped,
  );

  @override
  void didUpdateWidget(_DropdownMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      _curved.dispose();
      _curved = _createCurve();
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sign = widget.openUpward ? 1.0 : -1.0;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _curved,
        child: widget.child,
        builder: (context, child) {
          final t = _curved.value.clamp(0.0, 1.0);
          if (t == 0.0) return const SizedBox.shrink();
          final closing = widget.animation.status == AnimationStatus.reverse;
          final slide =
              (1.0 - t) *
              (closing ? kDropdownCloseSlideDistance : kDropdownSlideDistance) *
              sign;
          return IgnorePointer(
            ignoring: closing,
            child: Opacity(
              opacity: t,
              child: Transform.translate(
                offset: Offset(0, slide),
                child: Transform.scale(
                  scale: ui.lerpDouble(kDropdownClosedScale, 1.0, t)!,
                  alignment: widget.scaleAlignment,
                  child: child,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Unified animated replacement for [PopupMenuButton].
class AppPopupMenuButton<T> extends StatefulWidget {
  final List<PopupMenuEntry<T>> Function(BuildContext context) itemBuilder;
  final void Function(T value)? onSelected;
  final VoidCallback? onCanceled;
  final VoidCallback? onOpened;
  final T? initialValue;
  final String? tooltip;
  final bool enabled;
  final Offset offset;
  final BorderRadius? borderRadius;
  final ShapeBorder? shape;
  final Color? color;
  final double? elevation;
  final BoxConstraints? constraints;
  final Widget? icon;
  final double? iconSize;
  final EdgeInsetsGeometry padding;
  final ButtonStyle? style;
  final Widget? child;
  final Widget Function(BuildContext context, bool isOpen)? childBuilder;

  const AppPopupMenuButton({
    super.key,
    required this.itemBuilder,
    this.onSelected,
    this.onCanceled,
    this.onOpened,
    this.initialValue,
    this.tooltip,
    this.enabled = true,
    this.offset = Offset.zero,
    this.borderRadius,
    this.shape,
    this.color,
    this.elevation,
    this.constraints,
    this.icon,
    this.iconSize,
    this.padding = const EdgeInsets.all(8.0),
    this.style,
    this.child,
    this.childBuilder,
  }) : assert(
         child == null || childBuilder == null,
         'Cannot provide both child and childBuilder.',
       );

  @override
  State<AppPopupMenuButton<T>> createState() => _AppPopupMenuButtonState<T>();
}

class _AppPopupMenuButtonState<T> extends State<AppPopupMenuButton<T>> {
  bool _isOpen = false;

  Future<void> _showMenu() async {
    if (!widget.enabled || _isOpen) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final overlay =
        Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?;
    final triggerRect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    final items = widget.itemBuilder(context);
    if (items.isEmpty) return;

    setState(() => _isOpen = true);
    widget.onOpened?.call();

    final selected = await Navigator.of(context).push<T>(
      _AppDropdownMenuRoute<T>(
        triggerRect: triggerRect,
        offset: widget.offset,
        items: items,
        color: widget.color,
        shape: widget.shape,
        elevation: widget.elevation,
        constraints: widget.constraints,
        capturedThemes: InheritedTheme.capture(
          from: context,
          to: Navigator.of(context).context,
        ),
        disableAnimations: MediaQuery.disableAnimationsOf(context),
      ),
    );

    if (!mounted) return;
    setState(() => _isOpen = false);
    if (selected != null) {
      widget.onSelected?.call(selected);
    } else {
      widget.onCanceled?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.child == null && widget.childBuilder == null) {
      return IconButton(
        icon: widget.icon ?? Icon(Icons.adaptive.more),
        iconSize: widget.iconSize,
        padding: widget.padding,
        style: widget.style,
        tooltip: widget.tooltip,
        onPressed: widget.enabled ? _showMenu : null,
      );
    }

    final body = widget.childBuilder != null
        ? widget.childBuilder!(context, _isOpen)
        : widget.child!;
    final button = InkWell(
      onTap: widget.enabled ? _showMenu : null,
      borderRadius: widget.borderRadius,
      canRequestFocus: widget.enabled,
      child: body,
    );
    return widget.tooltip != null
        ? Tooltip(message: widget.tooltip!, child: button)
        : button;
  }
}

class _AppDropdownMenuRoute<T> extends PopupRoute<T> {
  final Rect triggerRect;
  final Offset offset;
  final List<PopupMenuEntry<T>> items;
  final Color? color;
  final ShapeBorder? shape;
  final double? elevation;
  final BoxConstraints? constraints;
  final CapturedThemes capturedThemes;
  final bool disableAnimations;

  _AppDropdownMenuRoute({
    required this.triggerRect,
    required this.offset,
    required this.items,
    required this.capturedThemes,
    required this.disableAnimations,
    this.color,
    this.shape,
    this.elevation,
    this.constraints,
  });

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => 'Dismiss';
  @override
  Duration get transitionDuration =>
      disableAnimations ? Duration.zero : kDropdownOpenDuration;
  @override
  Duration get reverseTransitionDuration =>
      disableAnimations ? Duration.zero : kDropdownCloseDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final p = _paletteOf(context);
    final theme = Theme.of(context);
    final popupTheme = PopupMenuTheme.of(context);
    final mq = MediaQuery.of(context);
    const edge = 8.0;
    const gap = 6.0;

    final spaceBelow =
        (mq.size.height - mq.padding.bottom - edge - (triggerRect.bottom + gap + offset.dy))
            .clamp(0.0, mq.size.height);
    final spaceAbove =
        (triggerRect.top - gap - offset.dy - (mq.padding.top + edge))
            .clamp(0.0, mq.size.height);
    final openUpward = spaceBelow < 220 && spaceAbove > spaceBelow;
    final alignRight = triggerRect.center.dx > mq.size.width * 0.55;

    var resolvedShape =
        shape ??
        popupTheme.shape ??
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
    if (resolvedShape is RoundedRectangleBorder &&
        resolvedShape.side == BorderSide.none) {
      resolvedShape = resolvedShape.copyWith(
        side: BorderSide(color: p.border.withValues(alpha: 0.85)),
      );
    }

    final menu = _DropdownMotion(
      animation: animation,
      openUpward: openUpward,
      scaleAlignment: openUpward
          ? (alignRight ? Alignment.bottomRight : Alignment.bottomLeft)
          : (alignRight ? Alignment.topRight : Alignment.topLeft),
      child: Material(
        type: MaterialType.card,
        color: color ?? popupTheme.color ?? p.surface,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.black.withValues(alpha: 0.24),
        elevation: elevation ?? popupTheme.elevation ?? 12.0,
        shape: resolvedShape,
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints:
              constraints ?? const BoxConstraints(minWidth: 120, maxWidth: 320),
          child: IntrinsicWidth(
            child: Semantics(
              role: SemanticsRole.menu,
              scopesRoute: true,
              namesRoute: true,
              explicitChildNodes: true,
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: DefaultTextStyle.merge(
                  style:
                      popupTheme.textStyle ??
                      theme.textTheme.bodyMedium?.copyWith(
                        fontFamily: kAppFontFamily,
                        color: p.text,
                        fontSize: 13,
                      ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: items,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeBottom: true,
      removeLeft: true,
      removeRight: true,
      child: Builder(
        builder: (_) => capturedThemes.wrap(
          CustomSingleChildLayout(
            delegate: _DropdownLayoutDelegate(
              triggerRect: triggerRect,
              offset: offset,
              screenPadding: mq.padding,
              openUpward: openUpward,
              maxAvailableHeight:
                  (openUpward ? spaceAbove : spaceBelow).clamp(80.0, mq.size.height),
            ),
            child: menu,
          ),
        ),
      ),
    );
  }
}

class _DropdownLayoutDelegate extends SingleChildLayoutDelegate {
  final Rect triggerRect;
  final Offset offset;
  final EdgeInsets screenPadding;
  final bool openUpward;
  final double maxAvailableHeight;

  const _DropdownLayoutDelegate({
    required this.triggerRect,
    required this.offset,
    required this.screenPadding,
    required this.openUpward,
    required this.maxAvailableHeight,
  });

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxW =
        (constraints.maxWidth - screenPadding.horizontal - 16).clamp(120.0, constraints.maxWidth);
    return BoxConstraints(maxWidth: maxW, maxHeight: maxAvailableHeight);
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const edge = 8.0;
    const gap = 6.0;
    final minLeft = screenPadding.left + edge;
    final maxRight = size.width - screenPadding.right - edge;
    final minTop = screenPadding.top + edge;
    final maxBottom = size.height - screenPadding.bottom - edge;

    var left = triggerRect.left + offset.dx;
    if (left + childSize.width > maxRight) {
      left = triggerRect.right + offset.dx - childSize.width;
    }
    left = left.clamp(minLeft, (maxRight - childSize.width).clamp(minLeft, maxRight));

    var top = openUpward
        ? triggerRect.top - gap - offset.dy - childSize.height
        : triggerRect.bottom + gap + offset.dy;
    top = top.clamp(minTop, (maxBottom - childSize.height).clamp(minTop, maxBottom));
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(_DropdownLayoutDelegate old) =>
      triggerRect != old.triggerRect ||
      offset != old.offset ||
      screenPadding != old.screenPadding ||
      openUpward != old.openUpward ||
      maxAvailableHeight != old.maxAvailableHeight;
}

/// Animated combo-box menu anchor that keeps its trigger interactive.
class AppComboMenuAnchor extends StatefulWidget {
  final List<String> options;
  final String? selectedValue;
  final ValueChanged<String> onSelected;
  final double menuWidth;
  final double maxHeight;
  final Widget Function(BuildContext context, VoidCallback toggleMenu, bool isOpen)
  builder;

  const AppComboMenuAnchor({
    super.key,
    required this.options,
    required this.onSelected,
    required this.builder,
    this.selectedValue,
    this.menuWidth = 280,
    this.maxHeight = 280,
  });

  @override
  State<AppComboMenuAnchor> createState() => _AppComboMenuAnchorState();
}

class _AppComboMenuAnchorState extends State<AppComboMenuAnchor>
    with SingleTickerProviderStateMixin {
  final OverlayPortalController _overlay = OverlayPortalController();
  final LayerLink _link = LayerLink();
  final Object _tapGroupId = Object();
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: kDropdownOpenDuration,
    reverseDuration: kDropdownCloseDuration,
  )..addStatusListener((status) {
      if (status == AnimationStatus.dismissed && !_isOpen && _overlay.isShowing) {
        _overlay.hide();
      }
    });

  bool _isOpen = false;
  bool _openUpward = false;
  double _computedMaxHeight = 280;
  bool _keyAttached = false;

  bool _onKey(KeyEvent e) {
    if (_isOpen && e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
      close();
      return true;
    }
    return false;
  }

  void _setKeyAttached(bool attach) {
    if (_keyAttached == attach) return;
    _keyAttached = attach;
    if (attach) {
      HardwareKeyboard.instance.addHandler(_onKey);
    } else {
      HardwareKeyboard.instance.removeHandler(_onKey);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final off = MediaQuery.disableAnimationsOf(context);
    _anim.duration = off ? Duration.zero : kDropdownOpenDuration;
    _anim.reverseDuration = off ? Duration.zero : kDropdownCloseDuration;
  }

  @override
  void didUpdateWidget(AppComboMenuAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isOpen && widget.options.isEmpty) close();
  }

  @override
  void dispose() {
    _setKeyAttached(false);
    _anim.dispose();
    super.dispose();
  }

  void open() {
    if (widget.options.isEmpty) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      final mq = MediaQuery.of(context);
      final top = box.localToGlobal(Offset.zero).dy;
      final below = (mq.size.height - mq.viewInsets.bottom - mq.padding.bottom - 14 - (top + box.size.height)).clamp(0.0, mq.size.height);
      final above = (top - mq.padding.top - 14).clamp(0.0, mq.size.height);
      _openUpward = below < 180 && above > below;
      _computedMaxHeight = (_openUpward ? above : below).clamp(100.0, widget.maxHeight);
    }
    _setKeyAttached(true);
    if (!_overlay.isShowing) _overlay.show();
    if (!_isOpen) setState(() => _isOpen = true);
    _anim.forward();
  }

  void close() {
    _setKeyAttached(false);
    if (!_isOpen && !_overlay.isShowing) return;
    if (_isOpen) setState(() => _isOpen = false);
    if (_anim.value == 0.0) {
      if (_overlay.isShowing) _overlay.hide();
    } else {
      _anim.reverse();
    }
  }

  void toggle() => _isOpen ? close() : open();

  @override
  Widget build(BuildContext context) {
    final p = _paletteOf(context);
    return TapRegion(
      groupId: _tapGroupId,
      onTapOutside: (_) {
        if (_isOpen) close();
      },
      child: CompositedTransformTarget(
        link: _link,
        child: OverlayPortal(
          controller: _overlay,
          overlayChildBuilder: (_) => Positioned.fill(
            child: Align(
              alignment: Alignment.topLeft,
              child: CompositedTransformFollower(
                link: _link,
                showWhenUnlinked: false,
                targetAnchor: _openUpward ? Alignment.topLeft : Alignment.bottomLeft,
                followerAnchor: _openUpward ? Alignment.bottomLeft : Alignment.topLeft,
                offset: Offset(0, _openUpward ? -6 : 6),
                child: TapRegion(
                  groupId: _tapGroupId,
                  child: _DropdownMotion(
                    animation: _anim,
                    openUpward: _openUpward,
                    scaleAlignment: _openUpward ? Alignment.bottomLeft : Alignment.topLeft,
                    child: Material(
                      type: MaterialType.card,
                      color: p.surface,
                      surfaceTintColor: Colors.transparent,
                      shadowColor: Colors.black.withValues(alpha: 0.24),
                      elevation: 12,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: p.border),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: widget.menuWidth,
                          maxWidth: widget.menuWidth + 80,
                          maxHeight: _computedMaxHeight,
                        ),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(6),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final option in widget.options)
                                _buildOptionTile(p, option),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          child: widget.builder(context, toggle, _isOpen),
        ),
      ),
    );
  }

  Widget _buildOptionTile(Palette p, String option) {
    final selected = widget.selectedValue?.trim() == option;
    return InkWell(
      onTap: () {
        widget.onSelected(option);
        close();
      },
      borderRadius: BorderRadius.circular(8),
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? p.accent.withValues(alpha: 0.10) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                option,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: kAppFontFamily,
                  fontSize: 13,
                  color: selected ? p.accent : p.text,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            if (selected)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Icon(Icons.check_rounded, size: 16, color: p.accent),
              ),
          ],
        ),
      ),
    );
  }
}

/// Animated form select field reusing [AppPopupMenuButton] with matching width.
class AppSelectField<T> extends StatelessWidget {
  final T value;
  final List<T> values;
  final String Function(T value) labelOf;
  final ValueChanged<T> onChanged;
  final String? labelText;

  const AppSelectField({
    super.key,
    required this.value,
    required this.values,
    required this.labelOf,
    required this.onChanged,
    this.labelText,
  });

  @override
  Widget build(BuildContext context) {
    final p = _paletteOf(context);
    return LayoutBuilder(
      builder: (_, constraints) => AppPopupMenuButton<T>(
        borderRadius: BorderRadius.circular(11),
        color: p.surface,
        elevation: 12,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        constraints: BoxConstraints.tightFor(width: constraints.maxWidth),
        onSelected: onChanged,
        itemBuilder: (_) => [
          for (final item in values)
            PopupMenuItem<T>(
              value: item,
              height: 44,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      labelOf(item),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: kAppFontFamily,
                        fontSize: 13.5,
                        color: item == value ? p.accent : p.text,
                        fontWeight: item == value ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                  if (item == value)
                    Icon(Icons.check_rounded, size: 17, color: p.accent),
                ],
              ),
            ),
        ],
        childBuilder: (_, isOpen) => InputDecorator(
          isFocused: isOpen,
          decoration: InputDecoration(
            labelText: labelText,
            filled: true,
            fillColor: p.surface2,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(11)),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide: BorderSide(color: p.line),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide: BorderSide(color: p.accent),
            ),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  labelOf(value),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: kAppFontFamily, fontSize: 13.5, color: p.text),
                ),
              ),
              const SizedBox(width: 8),
              DropdownChevron(isOpen: isOpen, size: 18, color: p.muted),
            ],
          ),
        ),
      ),
    );
  }
}
