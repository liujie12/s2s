/// showAppSheet（I4 弹层原语）单测：打开、遮罩关闭、值回传、减弱动态直落终态。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhaoyazhao/widgets/app_sheet.dart';

void main() {
  /// 挂载一个只有「打开弹层」按钮的宿主页。
  ///
  /// 参数：[tester] 测试器，[disableAnimations] 是否模拟系统「减弱动态」，
  /// [onResult] 接收弹层回传值。
  /// 返回：无。
  Future<void> pumpHost(
    WidgetTester tester, {
    bool disableAnimations = false,
    ValueChanged<int?>? onResult,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: disableAnimations),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  final int? value = await showAppSheet<int>(
                    context: context,
                    builder: (sheetContext) => SizedBox(
                      height: 200,
                      child: Column(
                        children: [
                          const Text('弹层内容'),
                          TextButton(
                            onPressed: () => Navigator.of(sheetContext).pop(7),
                            child: const Text('选择'),
                          ),
                        ],
                      ),
                    ),
                  );
                  onResult?.call(value);
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('打开后内容可见，点遮罩关闭', (tester) async {
    await pumpHost(tester);
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('弹层内容'), findsOneWidget);

    // 点弹层之外的左上角：命中透明 barrier，弹层关闭。
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(find.text('弹层内容'), findsNothing);
  });

  testWidgets('Navigator.pop 的值原样回传', (tester) async {
    int? result;
    await pumpHost(tester, onResult: (value) => result = value);
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();
    expect(result, 7);
  });

  testWidgets('减弱动态：0ms 直接落终态', (tester) async {
    await pumpHost(tester, disableAnimations: true);
    await tester.tap(find.text('打开'));
    // 不等待动画时长，两帧内就应看到终态。
    await tester.pump();
    await tester.pump();
    expect(find.text('弹层内容'), findsOneWidget);
  });
}
