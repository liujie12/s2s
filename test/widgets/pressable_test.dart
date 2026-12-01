/// Pressable（U-04）单测：按下缩放 0.97、覆盖层出现、减弱动态只留覆盖层。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhaoyazhao/widgets/pressable.dart';

void main() {
  /// 挂载一个带按压目标的页面。
  ///
  /// 参数：[tester] 测试器，[child] 目标组件，[disableAnimations] 是否模拟
  /// 系统「减弱动态」，[onTap] 点击回调。
  /// 返回：无。
  Future<void> pumpPressable(
    WidgetTester tester, {
    required Widget child,
    bool disableAnimations = false,
    VoidCallback? onTap,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, appChild) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: disableAnimations),
          child: appChild!,
        ),
        home: Scaffold(
          body: Center(
            child: Pressable(
              onTap: onTap,
              child: SizedBox(width: 120, height: 120, child: child),
            ),
          ),
        ),
      ),
    );
  }

  /// 读取当前 AnimatedScale 的目标缩放值。
  ///
  /// 参数：[tester] 测试器。
  /// 返回：目标缩放值。
  double scaleOf(WidgetTester tester) {
    return tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;
  }

  testWidgets('按下缩放到 0.97，松开回到 1，并触发点击', (tester) async {
    int taps = 0;
    await pumpPressable(
      tester,
      onTap: () => taps++,
      child: const SizedBox.expand(),
    );

    final TestGesture gesture = await tester.startGesture(
      tester.getCenter(find.byType(Pressable)),
    );
    await tester.pump();
    expect(scaleOf(tester), Pressable.pressedScale);
    expect(find.byType(AnimatedOpacity), findsOneWidget);
    expect(
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
      1,
    );

    await gesture.up();
    await tester.pumpAndSettle();
    expect(scaleOf(tester), 1);
    expect(taps, 1);
  });

  testWidgets('减弱动态：不缩放，但覆盖层仍有反馈', (tester) async {
    await pumpPressable(
      tester,
      disableAnimations: true,
      child: const SizedBox.expand(),
    );

    final TestGesture gesture = await tester.startGesture(
      tester.getCenter(find.byType(Pressable)),
    );
    await tester.pump();
    expect(scaleOf(tester), 1);
    expect(
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
      1,
    );
    await gesture.up();
  });
}
