/// FadeIn（motion/fade）单测：180ms 淡入、减弱动态直接落终态。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhaoyazhao/design_tokens.dart';
import 'package:zhaoyazhao/widgets/fade_in.dart';

void main() {
  /// 挂载一个淡入容器。
  ///
  /// 参数：[tester] 测试器，[disableAnimations] 是否模拟系统「减弱动态」。
  /// 返回：无。
  Future<void> pumpFade(
    WidgetTester tester, {
    bool disableAnimations = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: disableAnimations),
          child: child!,
        ),
        home: const Scaffold(
          body: Center(child: FadeIn(child: Text('内容'))),
        ),
      ),
    );
  }

  /// 读取 FadeIn 内部的当前不透明度。
  ///
  /// 参数：[tester] 测试器。
  /// 返回：0–1 的不透明度。
  double opacityOf(WidgetTester tester) {
    return tester
        .widget<FadeTransition>(
          find
              .descendant(
                of: find.byType(FadeIn),
                matching: find.byType(FadeTransition),
              )
              .first,
        )
        .opacity
        .value;
  }

  testWidgets('首次挂载从 0 淡入到 1，时长取 motion/fade', (tester) async {
    await pumpFade(tester);
    expect(opacityOf(tester), 0);

    await tester.pump(Duration(milliseconds: AppMotionDuration.fade ~/ 2));
    expect(opacityOf(tester), inExclusiveRange(0, 1));

    await tester.pumpAndSettle();
    expect(opacityOf(tester), 1);
  });

  testWidgets('减弱动态：首帧即为终态', (tester) async {
    await pumpFade(tester, disableAnimations: true);
    expect(opacityOf(tester), 1);
  });
}
