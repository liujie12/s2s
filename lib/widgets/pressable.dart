/// 全 App 唯一的按压反馈实现（U-04 / U-10）。
///
/// 只动 `transform` 与 `opacity`：按下缩放至 0.97、叠一层 4% 环境冷灰；
/// 系统「减弱动态」或全局开关关闭时不做缩放，仅保留覆盖层（信息仍可读）。
library;

import 'package:flutter/widgets.dart';

import '../app_motion.dart';
import '../design_tokens.dart';

/// 可按压容器。
///
/// 用法两类：
/// - 自带点击：传 [onTap]，组件负责手势与语义；
/// - 只包反馈：不传 [onTap]，把子按钮（如 FilledButton）包进来，只借用
///   缩放与覆盖层，点击仍由子按钮处理（[Listener] 不参与手势竞技场）。
class Pressable extends StatefulWidget {
  /// 构造可按压容器。
  ///
  /// 参数：
  /// - [child] 内容；
  /// - [onTap] 点击回调；为空时只做按压反馈，不接管点击；
  /// - [borderRadius] 覆盖层的圆角（卡片传圆角，导航项可不传）；
  /// - [semanticLabel] 读屏名称，仅自带点击时生效；
  /// - [overlayAlpha] 覆盖层不透明度，默认 4%（与 I2 卡片一致）。
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.borderRadius,
    this.semanticLabel,
    this.overlayAlpha = _kPressOverlayAlpha,
  });

  /// 内容。
  final Widget child;

  /// 点击回调；为空时不接管点击。
  final VoidCallback? onTap;

  /// 覆盖层圆角。
  final BorderRadius? borderRadius;

  /// 读屏名称。
  final String? semanticLabel;

  /// 覆盖层不透明度。
  final double overlayAlpha;

  /// 按下缩放比例（PRD §1.4.8：0.97）。
  static const double pressedScale = 0.97;

  @override
  State<Pressable> createState() => _PressableState();
}

/// 按压覆盖层默认不透明度（I2 卡片定稿值）。
const double _kPressOverlayAlpha = 0.04;

class _PressableState extends State<Pressable> {
  /// 当前是否处于按下态。
  bool _pressed = false;

  /// 切换按下态；值未变化时跳过重建。
  ///
  /// 参数：[pressed] 新的按下态。
  /// 返回：无。
  void _setPressed(bool pressed) {
    if (_pressed == pressed) return;
    setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    final bool animate = AppMotion.shouldAnimate(context);
    final Duration duration = animate ? AppMotion.pressDuration : Duration.zero;

    Widget content = Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        // 覆盖层始终在树上，只改不透明度：避免按下/松开时节点增删导致闪一下。
        Positioned.fill(
          child: IgnorePointer(
            child: ClipRRect(
              borderRadius: widget.borderRadius ?? BorderRadius.zero,
              child: AnimatedOpacity(
                opacity: _pressed ? 1 : 0,
                duration: duration,
                curve: AppMotion.easeOut,
                child: ColoredBox(
                  color: Color(
                    AppColors.textPrimary,
                  ).withValues(alpha: widget.overlayAlpha),
                ),
              ),
            ),
          ),
        ),
      ],
    );

    content = AnimatedScale(
      scale: _pressed && animate ? Pressable.pressedScale : 1,
      duration: duration,
      curve: AppMotion.easeOut,
      child: content,
    );

    Widget result = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: content,
    );

    final VoidCallback? onTap = widget.onTap;
    if (onTap != null) {
      result = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Semantics(
          button: true,
          label: widget.semanticLabel,
          child: result,
        ),
      );
    }
    return result;
  }
}
