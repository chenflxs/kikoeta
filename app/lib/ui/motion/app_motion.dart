import 'package:flutter/widgets.dart';

/// 全站统一的动效时长、曲线与无障碍降级入口（Windows / Android 共用）。
///
/// 业务防抖、轮询间隔、网络重试退避和 Toast 展示时长不属于动效规范，不纳入此类。
class AppMotion {
  AppMotion._();

  // 语义时长档位
  static const Duration micro = Duration(milliseconds: 150);
  static const Duration short = Duration(milliseconds: 180);
  static const Duration medium = Duration(milliseconds: 220);
  static const Duration tab = Duration(milliseconds: 240);
  static const Duration routeEnter = Duration(milliseconds: 280);
  static const Duration routeExit = Duration(milliseconds: 220);
  static const Duration emphasized = Duration(milliseconds: 320);
  static const Duration themeReveal = Duration(milliseconds: 450);
  static const Duration pulse = Duration(milliseconds: 900);

  // 统一曲线
  static const Curve standardCurve = Curves.easeOutCubic;
  static const Curve exitCurve = Curves.easeInCubic;
  static const Curve symmetricCurve = Curves.easeInOutCubic;

  /// 系统是否开启「减少动态效果」。
  static bool isReduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// 开启减少动态效果时返回 [Duration.zero]，否则返回 [base]。
  static Duration duration(BuildContext context, Duration base) =>
      isReduced(context) ? Duration.zero : base;
}
