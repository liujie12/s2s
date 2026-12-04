/// 位置气泡打开地图测试（计划 U9；R2）。
///
/// 覆盖：有 POI ID 时走高德 App scheme；无 POI ID 时走网页搜索。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhaoyazhao/features/message/message_dto.dart';
import 'package:zhaoyazhao/features/message/widgets/location_message_bubble.dart';

/// 挂载位置气泡。
///
/// 参数：[tester] 测试器；[location] 位置载荷；[launch] 外部打开替身。
/// 返回：[Future<void>]。
Future<void> _pumpBubble(
  WidgetTester tester, {
  required LocationPayload location,
  required ExternalLaunch launch,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [externalLaunchProvider.overrideWithValue(launch)],
      child: MaterialApp(
        home: Scaffold(
          body: LocationMessageBubble(location: location, mine: true),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('有 POI ID 时优先打开高德 App scheme', (tester) async {
    final uris = <Uri>[];
    await _pumpBubble(
      tester,
      location: const LocationPayload(
        name: '西门',
        address: '某路 1 号',
        poiId: 'B123',
      ),
      launch: (uri) async {
        uris.add(uri);
        return true;
      },
    );

    await tester.tap(find.text('西门'));
    await tester.pumpAndSettle();

    expect(uris, hasLength(1));
    expect(uris.single.scheme, 'amapuri');
  });

  testWidgets('无 POI ID 时打开高德网页搜索', (tester) async {
    final uris = <Uri>[];
    await _pumpBubble(
      tester,
      location: const LocationPayload(name: '西门', address: '某路 1 号'),
      launch: (uri) async {
        uris.add(uri);
        return true;
      },
    );

    await tester.tap(find.text('西门'));
    await tester.pumpAndSettle();

    expect(uris, hasLength(1));
    expect(uris.single.scheme, 'https');
    expect(uris.single.host, 'uri.amap.com');
    expect(uris.single.queryParameters['keyword'], '西门');
  });
}
