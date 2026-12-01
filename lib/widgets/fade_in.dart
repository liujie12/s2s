/// 内容淡入（motion/fade）：首次挂载时从 0 到 1，只动 opacity。
///
/// 用在两处：列表骨架 → 内容的接管（U-09），以及分页追加的新卡片。
/// 两者不叠加：首屏由骨架接管，追加项各自挂一次本组件。
library;

import 'package:flutter/widgets.dart';

import '../app_motion.dart';

/// 首次挂载时淡入一次。
class FadeIn extends StatefulWidget {
  /// 构造淡入容器。
  ///
  /// 参数：[child] 需要淡入的内容。
  const FadeIn({super.key, required this.child});

  /// 需要淡入的内容。
  final Widget child;

  @override
  State<FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<FadeIn> with SingleTickerProviderStateMixin {
  /// 淡入控制器。
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.fadeDuration,
  );

  /// 是否已按当前上下文决定过播放方式（只决定一次）。
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // MediaQuery 只能在依赖阶段读，故不在 initState 里判断。
    if (AppMotion.shouldAnimate(context)) {
      _controller.forward(from: 0);
    } else {
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(opacity: _controller, child: widget.child);
  }
}
