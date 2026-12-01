/// 本 App 的弹层开屏原语（I4）。
///
/// 为什么不用 `showModalBottomSheet`：它的遮罩与面板共用同一条路由动画，
/// 无法做到「sheet 240ms + mask 180ms 同时起步」。这里用
/// [showGeneralDialog] 自绘两层：遮罩只动 opacity、面板只动 transform。
///
/// 保留的行为：点遮罩关闭、返回键关闭、`Navigator.pop(value)` 回传、
/// 键盘弹出时由调用方用 `viewInsets` 抬升（与旧实现一致）。
library;

import 'package:flutter/material.dart';

import '../app_motion.dart';
import '../design_tokens.dart';

/// 默认遮罩不透明度（PRD §1.4.8：不透明度 0 → 40%）。
const double _kMaskOpacity = 0.4;

/// 弹出一个带统一动效的底部弹层。
///
/// 参数：
/// - [context] 上下文；
/// - [builder] 弹层内容构造器；
/// - [backgroundColor] 面板底色，默认透明（由内容自带容器）；
/// - [shape] 面板外形，默认直角；
/// - [barrierColor] 遮罩色，默认主色 40%；传透明则不画遮罩；
/// - [barrierDismissible] 点遮罩是否关闭，默认 true。
///
/// 返回：与 `Navigator.pop` 的值一致；关闭时为 null。
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color backgroundColor = Colors.transparent,
  ShapeBorder? shape,
  Color? barrierColor,
  bool barrierDismissible = true,
}) {
  final bool animate = AppMotion.shouldAnimate(context);
  // 默认遮罩 40%（PRD §1.4.8）：用 Token 主色派生，不写字面色值。
  final Color maskColor =
      barrierColor ??
      Color(AppColors.textPrimary).withValues(alpha: _kMaskOpacity);

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    // 真实遮罩由 transitionBuilder 自绘（透明 barrier 只负责命中与语义）。
    barrierColor: Colors.transparent,
    transitionDuration: animate ? AppMotion.sheetDuration : Duration.zero,
    pageBuilder: (dialogContext, _, _) => _AppSheetPage(
      backgroundColor: backgroundColor,
      shape: shape,
      child: Builder(builder: builder),
    ),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      if (!animate) return child;

      // mask 在 180/240 处完成；sheet 用 spring 走满 240ms —— 两者同时起步。
      final double maskEnd = AppMotionDuration.mask / AppMotionDuration.sheet;
      final Animation<double> mask = CurvedAnimation(
        parent: animation,
        curve: Interval(0, maskEnd, curve: AppMotion.easeOut),
        reverseCurve: Interval(0, maskEnd, curve: AppMotion.easeOut),
      );
      final Animation<Offset> slide = Tween<Offset>(
        begin: const Offset(0, 1),
        end: Offset.zero,
      ).chain(CurveTween(curve: AppMotion.spring)).animate(animation);

      return Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: FadeTransition(
                opacity: mask,
                child: ColoredBox(color: maskColor),
              ),
            ),
          ),
          SlideTransition(position: slide, child: child),
        ],
      );
    },
  );
}

/// 弹层页：底部对齐，内容自定高度。
class _AppSheetPage extends StatelessWidget {
  /// 构造弹层页。
  ///
  /// 参数：
  /// - [child] 弹层内容；
  /// - [backgroundColor] 面板底色；
  /// - [shape] 面板外形。
  const _AppSheetPage({
    required this.child,
    required this.backgroundColor,
    required this.shape,
  });

  /// 弹层内容。
  final Widget child;

  /// 面板底色。
  final Color backgroundColor;

  /// 面板外形。
  final ShapeBorder? shape;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height,
        ),
        child: Material(
          color: backgroundColor,
          shape: shape,
          clipBehavior: shape == null ? Clip.none : Clip.antiAlias,
          child: child,
        ),
      ),
    );
  }
}
