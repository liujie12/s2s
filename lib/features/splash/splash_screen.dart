/// 冷启动品牌启动页（PRD §10.1 `splash-screen` / §1.4.1.2）。
///
/// 视觉：整屏品牌底色 + 双环圆盘足迹符号 + 字标「找丫找」。
/// 动效：PRD §1.4.1.2 只允许「整体缩放与不透明度渐变」，故符号以
/// scale 0.92→1.0 配合 opacity 0→1 入场，字标随后单独淡入，不做环线扩散、
/// 不做位移。
///
/// 分流：最短展示 [kSplashMinVisibleMs] 与「隐私同意态读盘完成」取较长者，
/// 再按同意态跳首页或隐私协议门。读盘异常时最多再等 [kSplashConsentWaitMaxMs]，
/// 超时按未同意处理（协议门内仍可同意，不会把用户锁死）。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app_motion.dart';
import '../../core/ui/brand_mark.dart';
import '../../design_tokens.dart';
import '../../router/app_router.dart';
import '../privacy/privacy_consent.dart';

/// 符号入场时长（毫秒）。
const int kSplashSymbolEnterMs = 420;

/// 字标淡入起始时间（毫秒，自启动页出现算起）。
const int kSplashWordmarkDelayMs = 200;

/// 字标淡入时长（毫秒）。
const int kSplashWordmarkEnterMs = 280;

/// 宣传语第一行淡入起始时间（毫秒，自启动页出现算起）。
const int kSplashSloganDelayMs = 380;

/// 宣传语第一行淡入时长（毫秒）。
const int kSplashSloganEnterMs = 240;

/// 宣传语第二行淡入起始时间（毫秒），比第一行晚 120ms 形成节奏。
const int kSplashSloganPunchDelayMs = 500;

/// 宣传语第二行淡入时长（毫秒）。
const int kSplashSloganPunchEnterMs = 240;

/// 宣传语第一行（铺垫）。
const String kSplashSloganLead = '附近谁有谁要';

/// 宣传语第二行（落点）。
const String kSplashSloganPunch = '一眼看清';

/// 启动页最短展示时长（毫秒）。
///
/// 入场在 620ms 内完成（符号 → 字标 → 宣传语），其后保持终态到本时长：
/// 保证宣传语有约 780ms 的完整可读窗口，而不是刚淡入就跳页。
const int kSplashMinVisibleMs = 1400;

/// 同意态读盘的最长追加等待（毫秒），超时按未同意处理。
const int kSplashConsentWaitMaxMs = 2000;

/// 等待首帧光栅化的最长兜底（毫秒），超时后照常起表。
const int kSplashFirstFrameWaitMaxMs = 2000;

/// 品牌符号边长（dp），取 splash.svg 的 132.6px 口径。
const double kSplashSymbolSize = 132.6;

/// 启动页。
class SplashScreen extends ConsumerStatefulWidget {
  /// 构造启动页。
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen>
    with SingleTickerProviderStateMixin {
  /// 单控制器驱动两段动画：符号 0→420ms，字标 200→480ms。
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: kSplashMinVisibleMs),
  );

  /// 符号不透明度：0→[kSplashSymbolEnterMs] 线性区间叠加 ease-out。
  late final Animation<double> _symbolOpacity = CurvedAnimation(
    parent: _controller,
    curve: const Interval(
      0,
      kSplashSymbolEnterMs / kSplashMinVisibleMs,
      curve: AppMotion.easeOut,
    ),
  );

  /// 符号缩放：与不透明度同区间，0.92→1.0。
  late final Animation<double> _symbolScale = Tween<double>(
    begin: 0.92,
    end: 1,
  ).animate(_symbolOpacity);

  /// 字标不透明度：200→480ms 淡入。
  late final Animation<double> _wordmarkOpacity = CurvedAnimation(
    parent: _controller,
    curve: const Interval(
      kSplashWordmarkDelayMs / kSplashMinVisibleMs,
      (kSplashWordmarkDelayMs + kSplashWordmarkEnterMs) / kSplashMinVisibleMs,
      curve: AppMotion.easeOut,
    ),
  );

  /// 宣传语第一行不透明度：380→620ms 淡入。
  late final Animation<double> _sloganLeadOpacity = CurvedAnimation(
    parent: _controller,
    curve: const Interval(
      kSplashSloganDelayMs / kSplashMinVisibleMs,
      (kSplashSloganDelayMs + kSplashSloganEnterMs) / kSplashMinVisibleMs,
      curve: AppMotion.easeOut,
    ),
  );

  /// 宣传语第二行不透明度：500→740ms 淡入（比第一行晚 120ms）。
  late final Animation<double> _sloganPunchOpacity = CurvedAnimation(
    parent: _controller,
    curve: const Interval(
      kSplashSloganPunchDelayMs / kSplashMinVisibleMs,
      (kSplashSloganPunchDelayMs + kSplashSloganPunchEnterMs) /
          kSplashMinVisibleMs,
      curve: AppMotion.easeOut,
    ),
  );

  /// 是否已启动分流流程（didChangeDependencies 可能多次触发）。
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _bootstrap();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 等待首帧真正光栅化（上屏）。
  ///
  /// **为什么必须等**：release 冷启动的首个 Flutter 帧可能因引擎/光栅化预热
  /// 比 build 晚数百毫秒。若在 build 阶段就起表，动画时钟会被这段耗时吃掉，
  /// 真机表现为「几乎没看清符号就跳页」（2026-12-10 release 实测命中）。
  ///
  /// 测试环境没有引擎帧时序回调，[WidgetsBinding.waitUntilFirstFrameRasterized]
  /// 不会完成，故退化为等当前帧结束。
  ///
  /// 参数：无。
  /// 返回：首帧可见（或兜底超时）后的 Future。
  Future<void> _waitForFirstFrame() async {
    final binding = WidgetsBinding.instance;
    if (binding.firstFrameRasterized) return;
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      await binding.endOfFrame;
      return;
    }
    await binding.waitUntilFirstFrameRasterized.timeout(
      const Duration(milliseconds: kSplashFirstFrameWaitMaxMs),
      onTimeout: () {},
    );
  }

  /// 播放入场动效、等待同意态读盘，然后按同意态分流。
  ///
  /// 参数：无。
  /// 返回：分流完成后的 Future（页面已卸载时静默结束）。
  Future<void> _bootstrap() async {
    // 先等首帧上屏，再起表：否则启动耗时会把 700ms 展示窗口吃掉。
    await _waitForFirstFrame();
    if (!mounted) return;

    // MediaQuery 只能在依赖阶段读，故在 didChangeDependencies 之后判断。
    if (AppMotion.shouldAnimate(context)) {
      _controller.forward(from: 0);
    } else {
      // 减弱动态：直接落终态，但仍保留最短展示用于读盘。
      _controller.value = 1;
    }

    final consentReady = Completer<void>();
    if (ref.read(privacyConsentProvider) != PrivacyConsentStatus.unknown) {
      consentReady.complete();
    }
    final ProviderSubscription<PrivacyConsentStatus> subscription = ref
        .listenManual<PrivacyConsentStatus>(privacyConsentProvider, (
          previous,
          next,
        ) {
          if (next != PrivacyConsentStatus.unknown &&
              !consentReady.isCompleted) {
            consentReady.complete();
          }
        });

    try {
      // 两个条件取较长者：最短展示 + 读盘完成；读盘异常时最多再等一段。
      await Future.wait<void>([
        Future<void>.delayed(const Duration(milliseconds: kSplashMinVisibleMs)),
        consentReady.future.timeout(
          const Duration(milliseconds: kSplashConsentWaitMaxMs),
          onTimeout: () {},
        ),
      ]);
    } finally {
      subscription.close();
    }

    if (!mounted) return;
    final agreed =
        ref.read(privacyConsentProvider) == PrivacyConsentStatus.agreed;
    context.go(agreed ? AppRoutes.home : AppRoutes.privacyGate);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(AppColors.primary),
      body: Semantics(
        label: '找丫找，$kSplashSloganLead，$kSplashSloganPunch',
        container: true,
        // 用整屏标签替代子节点语义，避免读屏把字标再念一遍。
        excludeSemantics: true,
        child: Center(
          child: SizedBox(
            width: double.infinity,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FadeTransition(
                  opacity: _symbolOpacity,
                  child: ScaleTransition(
                    scale: _symbolScale,
                    child: const SizedBox(
                      width: kSplashSymbolSize,
                      height: kSplashSymbolSize,
                      child: CustomPaint(
                        painter: BrandMarkPainter(
                          ringColor: Color(AppColors.surface),
                          discColor: Color(AppColors.surface),
                          footprintColor: Color(AppColors.primary),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                FadeTransition(
                  opacity: _wordmarkOpacity,
                  child: Text(
                    '找丫找',
                    style: TextStyle(
                      fontSize: AppTypeScale.h1.size,
                      height: AppTypeScale.h1.lineHeight,
                      fontWeight: FontWeight.w700,
                      color: const Color(AppColors.surface),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                // 宣传语锁定式 C：左侧 2px 引导线 + 左对齐双行，锚定屏幕内容边距。
                // 第一行 15sp / Regular 作铺垫，第二行 17sp / SemiBold 落点，
                // 两行各自淡入（第二行晚 120ms），字号只取七档内档位。
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xxl,
                    ),
                    child: IntrinsicHeight(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FadeTransition(
                            opacity: _sloganLeadOpacity,
                            child: const SizedBox(
                              width: 2,
                              child: ColoredBox(
                                color: Color(AppColors.surface),
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FadeTransition(
                                opacity: _sloganLeadOpacity,
                                child: Text(
                                  kSplashSloganLead,
                                  style: TextStyle(
                                    fontSize: AppTypeScale.h3.size,
                                    height: AppTypeScale.h3.lineHeight,
                                    fontWeight: FontWeight.w400,
                                    color: const Color(AppColors.surface),
                                  ),
                                ),
                              ),
                              // 两行之间留 8dp，避免文案挤在一起。
                              const SizedBox(height: AppSpacing.sm),
                              FadeTransition(
                                opacity: _sloganPunchOpacity,
                                child: Text(
                                  kSplashSloganPunch,
                                  style: TextStyle(
                                    fontSize: AppTypeScale.h2.size,
                                    height: AppTypeScale.h2.lineHeight,
                                    fontWeight: FontWeight.w600,
                                    color: const Color(AppColors.surface),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
