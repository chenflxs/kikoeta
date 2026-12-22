import 'package:flutter/material.dart';

import 'app_motion.dart';

/// 当前路由短距离滑动并淡入淡出，下层页面保持静止，不做整页缩放。
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder();

  static final _fade = CurveTween(curve: AppMotion.symmetricCurve);
  static final _slide = Tween<Offset>(
    begin: const Offset(.10, 0),
    end: Offset.zero,
  ).chain(CurveTween(curve: AppMotion.symmetricCurve));

  @override
  Duration get transitionDuration => AppMotion.routeEnter;

  @override
  Duration get reverseTransitionDuration => AppMotion.routeExit;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (AppMotion.isReduced(context)) return child;
    return FadeTransition(
      opacity: animation.drive(_fade),
      child: SlideTransition(position: animation.drive(_slide), child: child),
    );
  }
}
