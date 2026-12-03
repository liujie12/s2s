/// 动效的唯一实现入口。
///
/// 分工：`design_tokens.dart` 只导出时长（ms）与 PRD 原词（ease-out / spring），
/// 刻意不 import Flutter；本文件负责把原词映射成 Flutter 的 [Curve]，并统一
/// 处理「全局开关 / 系统减弱动态」与 `layer` 默认关。
///
/// 为什么不在 Token 产物里直接写 Curve：`spring` 的落参属于实现侧决定，写回
/// Token 真源就等于替设计师选参（条目 [51] 红线）；本文件是这一决定的唯一落点。
library;

import 'package:flutter/widgets.dart';

import 'design_tokens.dart';

/// 动效规格与全局开关（六档见设计稿 I4-2026-11-30）。
class AppMotion {
  const AppMotion._();

  /// 全局动效开关（回滚边界）。
  ///
  /// 置 false 等价于系统「减弱动态」：所有档 0ms、直接落终态。
  static bool enabled = true;

  /// `layer` 档是否开闸。
  ///
  /// 默认关：图层切换属 5 万点场景，必须先过 `NfrPerf.layerSwitchP95Ms` 压测，
  /// 由 I6 在压测通过后改为 true；本迭代只落 Token 与开关。
  static bool layerEnabled = false;

  /// 当前上下文是否应播放动效。
  ///
  /// 参数：[context] 任意可读 MediaQuery 的上下文。
  /// 返回：全局开关与系统「减弱动态」都允许时为 true。
  static bool shouldAnimate(BuildContext context) {
    if (!enabled) return false;
    return !MediaQuery.disableAnimationsOf(context);
  }

  /// 把 Token 时长换算成 Duration；不播放动效时归零。
  ///
  /// 参数：[context] 上下文，[milliseconds] Token 时长（ms）。
  /// 返回：可播放时为该时长，否则 [Duration.zero]。
  static Duration durationOf(BuildContext context, int milliseconds) {
    return shouldAnimate(context)
        ? Duration(milliseconds: milliseconds)
        : Duration.zero;
  }

  /// `ease-out` 的具名曲线映射。
  static const Curve easeOut = Curves.easeOut;

  /// `spring` 的落参：带回弹的 cubic（约 3% 过冲）。
  ///
  /// 为什么不是能力库的 `pop`（`.34,1.4,.64,1`）：那个过冲约 9%，落在整屏高
  /// 的弹层上会明显「窜一下」；弹层只需要轻微弹性。也不用
  /// [SpringSimulation]：弹层路由与隐式动画只接受 [Curve]，无法接进现有路由。
  static const Curve spring = Cubic(0.2, 1.12, 0.32, 1);

  /// 把 PRD 原词映射成曲线。
  ///
  /// 参数：[ease] `AppMotionEase` 中的原词。
  /// 返回：`spring` 回弹曲线，其余按 ease-out 处理。
  static Curve curveOf(String ease) {
    return ease == AppMotionEase.sheet ? spring : easeOut;
  }

  /// 页面转场时长（Token 名：motion/page）。
  static const Duration pageDuration = Duration(
    milliseconds: AppMotionDuration.page,
  );

  /// 弹层时长（Token 名：motion/sheet）。
  static const Duration sheetDuration = Duration(
    milliseconds: AppMotionDuration.sheet,
  );

  /// 按压时长（Token 名：motion/press）。
  static const Duration pressDuration = Duration(
    milliseconds: AppMotionDuration.press,
  );

  /// 内容淡入时长（Token 名：motion/fade）。
  static const Duration fadeDuration = Duration(
    milliseconds: AppMotionDuration.fade,
  );

  /// 图层切换总时长（Token 名：motion/layer）。
  ///
  /// 只用于 U-12 的新旧点集整体淡出 / 淡入；默认关，压测通过后才启用。
  static const Duration layerDuration = Duration(
    milliseconds: AppMotionDuration.layer,
  );
}

/// 页面转场：前进右侧滑入 / 返回左侧滑出，只动 transform。
///
/// 时长由 [PageTransitionsBuilder.transitionDuration] 提供，MaterialPageRoute
/// 会用它建 AnimationController，因此不需要逐条路由改 `pageBuilder`。
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  /// 构造转场。
  const AppPageTransitionsBuilder();

  @override
  Duration get transitionDuration => AppMotion.pageDuration;

  @override
  Duration get reverseTransitionDuration => AppMotion.pageDuration;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // 减弱动态：不播放位移，直接显示终态。
    if (!AppMotion.shouldAnimate(context)) return child;

    // 新页从右滑入；被覆盖的旧页向左让位 1/4 屏 —— 返回时旧页从左回到原位。
    final Animation<Offset> incoming = Tween<Offset>(
      begin: const Offset(1, 0),
      end: Offset.zero,
    ).chain(CurveTween(curve: AppMotion.easeOut)).animate(animation);
    final Animation<Offset> outgoing = Tween<Offset>(
      begin: Offset.zero,
      end: const Offset(-0.25, 0),
    ).chain(CurveTween(curve: AppMotion.easeOut)).animate(secondaryAnimation);

    return SlideTransition(
      position: incoming,
      child: SlideTransition(position: outgoing, child: child),
    );
  }
}
