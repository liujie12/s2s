/// 位置选择页测试（计划 U9；R2 / R10）。
///
/// 覆盖：POI 搜索返回三字段载荷且不含坐标、当前位置成功、逆地理为空不发送、
/// 定位权限拒绝留在本页提示。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhaoyazhao/features/location/high_accuracy_locator.dart';
import 'package:zhaoyazhao/features/location/location_center.dart';
import 'package:zhaoyazhao/features/location/location_permission.dart';
import 'package:zhaoyazhao/features/location/poi_search.dart';
import 'package:zhaoyazhao/features/location/route_services.dart';
import 'package:zhaoyazhao/features/message/location_picker_screen.dart';
import 'package:zhaoyazhao/features/message/message_dto.dart';

/// 假定位器。
class _FakeLocator extends HighAccuracyLocator {
  /// 构造假定位器。
  const _FakeLocator(this.fix);

  final LocationFix? fix;

  @override
  Future<LocationFix?> locate({
    Duration timeout = const Duration(seconds: 1),
  }) async {
    return fix;
  }
}

/// 假权限状态机。
class _FakePermission extends LocationPermissionNotifier {
  /// 构造假权限。
  _FakePermission(this.phase);

  final LocationPermissionPhase phase;

  @override
  LocationPermissionPhase build() => phase;

  @override
  Future<void> requestPermission() async {}
}

/// 打开位置选择弹层并等待返回。
///
/// 参数：[tester] 测试器；[overrides] 覆盖项；[onResult] 接收返回载荷。
/// 返回：[Future<void>]。
Future<void> _openPicker(
  WidgetTester tester, {
  required List<Override> overrides,
  required void Function(LocationPayload?) onResult,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  final result = await showLocationPickerSheet(context);
                  onResult(result);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('POI 搜索选中后返回名称/地址/POI ID', (tester) async {
    LocationPayload? result;
    await _openPicker(
      tester,
      overrides: [
        poiSearchFnProvider.overrideWithValue(
          ({required keywords, lng, lat, onDegraded}) async => const [
            PoiSuggestion(
              id: 'B123',
              name: '西门',
              address: '某路 1 号',
              lng: 120.1,
              lat: 30.2,
            ),
          ],
        ),
      ],
      onResult: (value) => result = value,
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('location-search-field')),
      '西门',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('poi-B123')));
    await tester.pumpAndSettle();

    expect(result?.name, '西门');
    expect(result?.address, '某路 1 号');
    expect(result?.poiId, 'B123');
  });

  testWidgets('当前位置成功：名称「我的位置」，地址为逆地理结果', (tester) async {
    LocationPayload? result;
    await _openPicker(
      tester,
      overrides: [
        locationPermissionProvider.overrideWith(
          () => _FakePermission(LocationPermissionPhase.granted),
        ),
        highAccuracyLocatorProvider.overrideWithValue(
          const _FakeLocator(LocationFix(lat: 30.2, lng: 120.1, accuracy: 5)),
        ),
        reverseGeocodeFnProvider.overrideWithValue(
          ({required lat, required lng, onDegraded}) async => '杭州市西湖区',
        ),
      ],
      onResult: (value) => result = value,
    );

    await tester.tap(find.byKey(const ValueKey<String>('location-current')));
    await tester.pumpAndSettle();

    expect(result?.name, '我的位置');
    expect(result?.address, '杭州市西湖区');
    expect(result?.poiId, isNull);
  });

  testWidgets('逆地理为空：不发送并提示改用搜索', (tester) async {
    LocationPayload? result;
    await _openPicker(
      tester,
      overrides: [
        locationPermissionProvider.overrideWith(
          () => _FakePermission(LocationPermissionPhase.granted),
        ),
        highAccuracyLocatorProvider.overrideWithValue(
          const _FakeLocator(LocationFix(lat: 30.2, lng: 120.1, accuracy: 5)),
        ),
        reverseGeocodeFnProvider.overrideWithValue(
          ({required lat, required lng, onDegraded}) async => '',
        ),
      ],
      onResult: (value) => result = value,
    );

    await tester.tap(find.byKey(const ValueKey<String>('location-current')));
    await tester.pumpAndSettle();

    expect(result, isNull);
    expect(
      find.byKey(const ValueKey<String>('location-error')),
      findsOneWidget,
    );
    expect(find.textContaining('请搜索地点'), findsOneWidget);
  });

  testWidgets('定位权限被拒：留在本页并提示，不崩溃', (tester) async {
    LocationPayload? result;
    await _openPicker(
      tester,
      overrides: [
        locationPermissionProvider.overrideWith(
          () => _FakePermission(LocationPermissionPhase.neverGranted),
        ),
      ],
      onResult: (value) => result = value,
    );

    await tester.tap(find.byKey(const ValueKey<String>('location-current')));
    await tester.pumpAndSettle();

    expect(result, isNull);
    expect(find.textContaining('未获得定位权限'), findsOneWidget);
  });

  testWidgets('重新定位：只刷新当前定位文案，不关闭弹层', (tester) async {
    LocationPayload? result;
    await _openPicker(
      tester,
      overrides: <Override>[
        locationPermissionProvider.overrideWith(
          () => _FakePermission(LocationPermissionPhase.granted),
        ),
        highAccuracyLocatorProvider.overrideWithValue(
          const _FakeLocator(LocationFix(lat: 30.2, lng: 120.1, accuracy: 5)),
        ),
        reverseGeocodeFnProvider.overrideWithValue(
          ({required lat, required lng, onDegraded}) async => '杭州市西湖区',
        ),
      ],
      onResult: (value) => result = value,
    );

    expect(find.text('尚未获取当前位置'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('location-relocate')));
    await tester.pumpAndSettle();

    expect(find.text('杭州市西湖区'), findsOneWidget);
    expect(result, isNull);
  });

  testWidgets('与发现页同款：标题「选择位置」+ 地图选点入口', (tester) async {
    await _openPicker(
      tester,
      overrides: <Override>[],
      onResult: (_) {},
    );

    expect(find.text('选择位置'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('location-map-pick')),
      findsOneWidget,
    );
  });
}
