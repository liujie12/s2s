/// I4 动效映射层单测。
///
/// 守三条：时长只来自 Token、PRD 原词只映射成固定曲线、减弱动态与全局开关
/// 能真正关掉动效；layer 默认关（压测开闸前不得悄悄打开）。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhaoyazhao/app_motion.dart';
import 'package:zhaoyazhao/design_tokens.dart';

void main() {
  group('时长与缓动映射', () {
    test('六档时长直接取 Token（不写字面量）', () {
      expect(AppMotion.pageDuration.inMilliseconds, AppMotionDuration.page);
      expect(AppMotion.sheetDuration.inMilliseconds, AppMotionDuration.sheet);
      expect(AppMotion.pressDuration.inMilliseconds, AppMotionDuration.press);
      expect(AppMotion.fadeDuration.inMilliseconds, AppMotionDuration.fade);
      expect(AppMotionDuration.mask, 180);
      expect(AppMotionDuration.layer, 200);
    });

    test('spring 原词映射到回弹曲线，其余落 ease-out', () {
      expect(AppMotion.curveOf(AppMotionEase.sheet), AppMotion.spring);
      expect(AppMotion.curveOf(AppMotionEase.page), AppMotion.easeOut);
      expect(AppMotion.curveOf(AppMotionEase.press), AppMotion.easeOut);
    });

    test('转场时长与 motion/page 一致（260ms）', () {
      expect(
        const AppPageTransitionsBuilder().transitionDuration.inMilliseconds,
        AppMotionDuration.page,
      );
      expect(
        const AppPageTransitionsBuilder()
            .reverseTransitionDuration
            .inMilliseconds,
        AppMotionDuration.page,
      );
    });

    test('layer 默认关，开闸必须显式改开关', () {
      expect(AppMotion.layerEnabled, isFalse);
    });
  });

  group('全局开关与系统减弱动态', () {
    tearDown(() => AppMotion.enabled = true);

    testWidgets('默认播放', (tester) async {
      late bool animate;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              animate = AppMotion.shouldAnimate(context);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(animate, isTrue);
    });

    testWidgets('全局开关关闭后不播放', (tester) async {
      AppMotion.enabled = false;
      late bool animate;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              animate = AppMotion.shouldAnimate(context);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(animate, isFalse);
    });

    testWidgets('系统「减弱动态」开启后不播放且时长归零', (tester) async {
      late bool animate;
      late Duration duration;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Builder(
            builder: (context) {
              animate = AppMotion.shouldAnimate(context);
              duration = AppMotion.durationOf(context, AppMotionDuration.page);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(animate, isFalse);
      expect(duration, Duration.zero);
    });
  });
}
