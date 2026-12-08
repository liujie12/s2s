/// 城市选择弹层搜索测试（PRD §6.4.4「手动选择城市」）。
///
/// 锁定两个用户可见行为：弹层展示后端返回的全部城市；输入关键词后按名称过滤，
/// 无匹配时给出明确空态。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhaoyazhao/features/city/city.dart';
import 'package:zhaoyazhao/features/city/city_provider.dart';
import 'package:zhaoyazhao/features/city/city_selector_sheet.dart';

void main() {
  testWidgets('城市弹层支持按名称搜索并展示空态', (tester) async {
    const cities = [
      CityItem(adcode: '330100', name: '杭州', lat: 30.2741, lng: 120.1551),
      CityItem(adcode: '130600', name: '保定', lat: 38.8671, lng: 115.4845),
      CityItem(adcode: '460200', name: '三亚', lat: 18.2528, lng: 109.5119),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [citiesProvider.overrideWith((ref) async => cities)],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showCitySelectorSheet(context),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('手动选择城市'), findsOneWidget);
    expect(find.text('杭州'), findsOneWidget);
    expect(find.text('保定'), findsOneWidget);
    expect(find.text('三亚'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '保');
    await tester.pump();

    expect(find.text('保定'), findsOneWidget);
    expect(find.text('杭州'), findsNothing);
    expect(find.text('三亚'), findsNothing);

    await tester.enterText(find.byType(TextField), '保定市');
    await tester.pump();

    expect(find.text('保定'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '不存在');
    await tester.pump();

    expect(find.text('没有找到「不存在」相关的城市'), findsOneWidget);
  });
}
