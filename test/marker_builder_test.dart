/// marker_builder 的阈值与尺寸判定测试（PRD §6.15 / §6.4.2）。
///
/// 为什么这层要单独测：`clusterByGrid` 只管「哪些点在同一格」，它不知道阈值。
/// 「几条才算聚合」是产品规格，改动频率远高于算法，且改错的表现很隐蔽 ——
/// 工作类阈值若误写成 4，城区地图看起来仍然正常，只是比该聚的时候少聚了一档。
///
/// 运行：flutter test test/marker_builder_test.dart
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:zhaoyazhao/domain/listing_category.dart';
import 'package:zhaoyazhao/features/map/clustering/grid_cluster.dart';
import 'package:zhaoyazhao/features/map/clustering/marker_builder.dart';
import 'package:zhaoyazhao/nfr_constants.dart';

/// 造 [count] 个落在同一网格内的点。
///
/// 坐标全部落在 0..10 之间，配合 gridSize=100 保证同格。
List<ClusterPoint> _samePointsInOneCell(int count, ListingCategory category) {
  return List.generate(
    count,
    (i) => ClusterPoint(
      id: '${category.name}-$i',
      // 刻意让每个点 x 不同：验证拆回单点时用的是原坐标而非簇中心。
      x: i.toDouble(),
      y: 0,
      // 大类直接持枚举、叶子 ID 单独给（详细设计 §10.4.1）。
      // 本用例只关心阈值判定，叶子 ID 取 0 表示「本地构造、无真实叶子」。
      leafCategoryId: 0,
      topCategory: category,
    ),
  );
}

List<MapMarker> _build(List<ClusterPoint> points) {
  final clusters = clusterByGrid(points, gridSize: 100);
  return buildMarkers(
    points,
    clusters,
    // 大类可空时取最保守的阈值 3（口径与 map_screen 一致）。
    thresholdOf: (topCategory) =>
        topCategory?.clusterThreshold ?? ListingCategory.work.clusterThreshold,
  );
}

void main() {
  group('buildMarkers 阈值判定', () {
    test('工作类阈值 3：2 条不聚，散成 2 个单点', () {
      final markers = _build(_samePointsInOneCell(2, ListingCategory.work));
      expect(markers.length, 2);
      expect(markers.every((m) => m is SinglePointMarker), isTrue);
    });

    test('工作类阈值 3：恰好 3 条即聚 —— 「3 条聚」是达到即聚，不是超过才聚', () {
      final markers = _build(_samePointsInOneCell(3, ListingCategory.work));
      expect(markers.length, 1);
      expect(markers.single, isA<ClusterMarker>());
      expect((markers.single as ClusterMarker).count, 3);
    });

    test('房屋类阈值 5：4 条不聚 —— 同样条数在工作类已聚，验证阈值确实按分类取', () {
      final markers = _build(_samePointsInOneCell(4, ListingCategory.house));
      expect(markers.length, 4);
      expect(markers.every((m) => m is SinglePointMarker), isTrue);
    });

    test('服务类阈值 8：7 条不聚、8 条聚', () {
      expect(
        _build(_samePointsInOneCell(7, ListingCategory.service)).length,
        7,
      );
      final clustered = _build(
        _samePointsInOneCell(8, ListingCategory.service),
      );
      expect(clustered.length, 1);
      expect(clustered.single, isA<ClusterMarker>());
    });
  });

  group('未达阈值拆回单点', () {
    test('单点回到各自原坐标，不是簇中心 —— 否则同格的点会重叠、点不到第二个', () {
      final points = _samePointsInOneCell(2, ListingCategory.work);
      final markers = _build(points).cast<SinglePointMarker>();

      final xs = markers.map((m) => m.x).toList()..sort();
      expect(xs, [0.0, 1.0]);
      // 簇中心是 0.5，若实现取了中心，两个点会都是 0.5。
      expect(xs.toSet().length, 2);
    });

    test('listingId 与原始点一一对应，不丢不重', () {
      final points = _samePointsInOneCell(2, ListingCategory.work);
      final ids = _build(
        points,
      ).cast<SinglePointMarker>().map((m) => m.listingId);
      expect(ids.toSet(), points.map((p) => p.id).toSet());
    });

    test('单点透传叶子类目 ID —— 渲染层靠它取二级字形', () {
      final points = [
        const ClusterPoint(
          id: '10101-0',
          x: 0,
          y: 0,
          leafCategoryId: 10101,
          topCategory: ListingCategory.work,
        ),
      ];
      final marker = _build(points).single as SinglePointMarker;
      expect(marker.leafCategoryId, 10101);
    });
  });

  group('聚合 Marker 尺寸三档（PRD §6.4.2）', () {
    ClusterMarker clusterOf(int count) {
      // 用服务类（阈值 8）造大簇，避免小数量在工作类就散开。
      final markers = _build(
        _samePointsInOneCell(count, ListingCategory.service),
      );
      return markers.single as ClusterMarker;
    }

    test('2–9 条 = 28px，比单点 34px 小', () {
      expect(clusterOf(9).diameter, 28);
      expect(clusterOf(9).diameter, lessThan(kSinglePointMarkerDiameter));
    });

    test('10–99 条 = 34px，与单点等大', () {
      expect(clusterOf(10).diameter, 34);
      expect(clusterOf(99).diameter, 34);
      expect(clusterOf(99).diameter, kSinglePointMarkerDiameter);
    });

    test('100+ 条 = 40px，比选中态 42px 小一档', () {
      // 2026-11-30 档位整体下调后，大簇不再与选中态同大：
      // 选中态要压过一切簇，否则「选中的那一条」在密集处找不出来。
      expect(clusterOf(100).diameter, 40);
      expect(clusterOf(100).diameter, lessThan(kSelectedMarkerDiameter));
    });
  });

  test('分类不同的点即使同格也不互聚 —— 混聚会让聚合圈无法配色', () {
    final points = [
      ..._samePointsInOneCell(3, ListingCategory.work),
      ..._samePointsInOneCell(3, ListingCategory.house),
    ];
    final markers = _build(points);

    // 工作 3 条达阈值聚成 1 个；房屋 3 条未达阈值 5，散成 3 个单点。
    expect(markers.whereType<ClusterMarker>().length, 1);
    expect(markers.whereType<SinglePointMarker>().length, 3);
  });

  test('空输入返回空列表', () {
    expect(_build(const []), isEmpty);
  });

  test('中景档按二级分桶：簇携带二级 ID，名称可挂到簇上', () {
    // 同格、同二级、不同三级 → 聚成一簇（R3「每簇类目同质」）。
    // x 间隔 40 > 叠点容差 18，确保走网格聚合而不是叠点分组。
    final points = [
      const ClusterPoint(
        id: 'a',
        x: 0,
        y: 0,
        leafCategoryId: 20101,
        topCategory: ListingCategory.house,
        midCategoryId: 201,
      ),
      const ClusterPoint(
        id: 'b',
        x: 40,
        y: 0,
        leafCategoryId: 20103,
        topCategory: ListingCategory.house,
        midCategoryId: 201,
      ),
    ];
    final markers = buildMarkersWithOverlap(
      points,
      thresholdOf: (_) => NfrPerf.labelMidTierClusterMinPoints,
      gridSize: 100,
      stackTolerance: NfrOverlap.stackTolerancePx,
      completenessOf: (_) => 0,
      bucketByMidCategory: true,
    );

    expect(markers, hasLength(1));
    final cluster = markers.single as ClusterMarker;
    expect(cluster.count, 2);
    expect(cluster.midCategoryId, 201);
  });

  test('先叠点后网格：同坐标同二级的两条记录成叠点堆，不被网格拆散', () {
    final points = [
      const ClusterPoint(
        id: 'a',
        x: 10,
        y: 10,
        leafCategoryId: 20101,
        topCategory: ListingCategory.house,
        midCategoryId: 201,
      ),
      const ClusterPoint(
        id: 'b',
        x: 10,
        y: 10,
        leafCategoryId: 20101,
        topCategory: ListingCategory.house,
        midCategoryId: 201,
      ),
    ];
    final markers = buildMarkersWithOverlap(
      points,
      thresholdOf: (_) => NfrPerf.labelMidTierClusterMinPoints,
      gridSize: 100,
      stackTolerance: NfrOverlap.stackTolerancePx,
      completenessOf: (_) => 0,
      bucketByMidCategory: true,
    );

    // 叠点堆优先于网格聚合（否则重合的两条里只有最上面那条点得到）。
    expect(markers, hasLength(1));
    expect(markers.single, isA<StackMarker>());
    expect((markers.single as StackMarker).count, 2);
  });
}
