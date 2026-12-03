/// I6 地图叠层动效测试（U-11 / U-12 / U-13）。
///
/// 只锁能稳定观测的契约：
/// ① 进场分批按距离由近到远、且单批数量受 [NfrPerf.enterStaggerBatchMax] 限制；
/// ② 图层过渡在 `motion/layer` 时长内先淡出再淡入，快速切换不排队；
/// ③ 减弱动态开启时图层切换与选中回弹都不播放。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhaoyazhao/app_motion.dart';
import 'package:zhaoyazhao/domain/listing_category.dart';
import 'package:zhaoyazhao/features/map/clustering/marker_builder.dart';
import 'package:zhaoyazhao/features/map/marker_layer.dart';
import 'package:zhaoyazhao/nfr_constants.dart';

/// 测试用单点 Marker。
///
/// 参数：[id] 信息 ID；[x]/[y] 屏幕坐标。
/// 返回：无分类的 [SinglePointMarker]。
SinglePointMarker _marker(String id, double x, double y) =>
    SinglePointMarker(x: x, y: y, topCategory: null, listingId: id);

/// 铺一个 390×844 的宿主，可切换「减弱动态」。
///
/// 参数：[markers] 当前点集；[selected] 选中 ID；[reduceMotion] 是否模拟系统
/// 「减弱动态」。
/// 返回：可直接 pump 的 Widget。
Widget _host(
  List<MapMarker> markers, {
  String? selected,
  bool reduceMotion = false,
}) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(
        size: const Size(390, 844),
        disableAnimations: reduceMotion,
      ),
      child: MarkerLayer(
        markers: markers,
        supplyDemandById: const <String, SupplyDemand>{
          '1': SupplyDemand.supply,
          '2': SupplyDemand.supply,
          '3': SupplyDemand.supply,
        },
        selectedListingId: selected,
      ),
    ),
  );
}

/// 读取 MarkerLayer 内绘制层的不透明度。
///
/// 参数：[tester] 测试器。
/// 返回：当前 [Opacity] 的取值。
double _layerOpacity(WidgetTester tester) {
  final Opacity opacity = tester.widget<Opacity>(
    find
        .descendant(
          of: find.byType(MarkerLayer),
          matching: find.byType(Opacity),
        )
        .first,
  );
  return opacity.opacity;
}

void main() {
  group('computeMarkerEntryBatches', () {
    test('按距离由近到远切批，且单批不超过上限', () {
      final List<MapMarker> markers = <MapMarker>[
        _marker('a', 100, 0),
        _marker('b', 10, 0),
        _marker('c', 50, 0),
        _marker('d', 30, 0),
        _marker('e', 70, 0),
      ];

      final List<int> batches = computeMarkerEntryBatches(
        markers,
        Offset.zero,
        batchMax: 2,
      );

      // 距离排序 b10 < d30 < c50 < e70 < a100，按原顺序回填批索引。
      expect(batches, <int>[2, 0, 1, 0, 1]);
      expect(
        batches.reduce((int a, int b) => a > b ? a : b),
        2,
        reason: '5 条、单批 2 条应恰好切成 3 批',
      );
    });

    test('单批上限非正时退化为一条一批', () {
      final List<MapMarker> markers = <MapMarker>[
        _marker('near', 10, 0),
        _marker('mid', 20, 0),
        _marker('far', 30, 0),
      ];

      expect(
        computeMarkerEntryBatches(markers, Offset.zero, batchMax: 0),
        <int>[0, 1, 2],
      );
    });

    test('默认单批上限取 NfrPerf.enterStaggerBatchMax', () {
      final List<MapMarker> markers = List<MapMarker>.generate(
        NfrPerf.enterStaggerBatchMax + 1,
        (int i) => _marker('$i', i.toDouble(), 0),
      );

      final List<int> batches = computeMarkerEntryBatches(markers, Offset.zero);

      expect(batches.last, 1, reason: '第 201 条应落到第二批');
      expect(batches.reduce((int a, int b) => a > b ? a : b), 1);
    });
  });

  testWidgets('U-12 图层过渡：200ms 内整层先淡出再淡入', (WidgetTester tester) async {
    AppMotion.layerEnabled = true;
    addTearDown(() => AppMotion.layerEnabled = false);

    await tester.pumpWidget(_host(<MapMarker>[_marker('1', 100, 100)]));
    await tester.pumpAndSettle();
    expect(_layerOpacity(tester), 1);

    await tester.pumpWidget(_host(<MapMarker>[_marker('2', 200, 200)]));
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      _layerOpacity(tester),
      closeTo(0.5, 0.12),
      reason: '200ms 过渡的前半段应把旧点集整体淡出',
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      _layerOpacity(tester),
      closeTo(0, 0.08),
      reason: '中点应完全透明，随后才换新点集淡入',
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(_layerOpacity(tester), 1);
  });

  testWidgets('U-12 快速切换：取消旧过渡并从当前不透明度淡入最新点集', (WidgetTester tester) async {
    AppMotion.layerEnabled = true;
    addTearDown(() => AppMotion.layerEnabled = false);

    await tester.pumpWidget(_host(<MapMarker>[_marker('1', 100, 100)]));
    await tester.pumpAndSettle();

    await tester.pumpWidget(_host(<MapMarker>[_marker('2', 200, 200)]));
    await tester.pump(const Duration(milliseconds: 50));
    final double beforeSwitch = _layerOpacity(tester);

    // 过渡中又来了新选择：不得排队播旧目标，应从当前不透明度直接淡入最新点集。
    await tester.pumpWidget(_host(<MapMarker>[_marker('3', 300, 300)]));
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      _layerOpacity(tester),
      greaterThan(beforeSwitch),
      reason: '快速切换后应接续淡入，而不是重新从 1 淡出',
    );

    await tester.pumpAndSettle();
    expect(_layerOpacity(tester), 1);
  });

  testWidgets('减弱动态：图层切换与选中回弹都不播放', (WidgetTester tester) async {
    AppMotion.layerEnabled = true;
    addTearDown(() => AppMotion.layerEnabled = false);

    await tester.pumpWidget(
      _host(<MapMarker>[_marker('1', 100, 100)], reduceMotion: true),
    );
    await tester.pumpWidget(
      _host(
        <MapMarker>[_marker('2', 200, 200)],
        selected: '2',
        reduceMotion: true,
      ),
    );
    await tester.pump();

    expect(_layerOpacity(tester), 1, reason: '减弱动态下图层应直接换点集');
    expect(
      tester.binding.transientCallbackCount,
      0,
      reason: '减弱动态下不应有存活的动画 ticker',
    );
  });
}
