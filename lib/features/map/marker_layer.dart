/// Marker 渲染层（PRD §6.4.2）。
///
/// 用 `CustomPaint` 一次性画全部 Marker，而不是每个 Marker 一个 Widget：
/// 5 万点档位下 Widget 方案会创建 5 万个 RenderObject，仅布局阶段就远超预算。
/// POC-A 已证明聚合算法只占 300ms 预算的 1.6%，瓶颈在渲染侧（说明文档条目 [63]），
/// 故渲染层从一开始就按「一层画布」设计，不留「先用 Widget 跑通再优化」的债。
///
/// 点击命中不走 Widget 树，由 [MarkerLayer.hitTestMarker] 在 Marker 列表上反查。
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../design_tokens.dart';
import '../../domain/listing_category.dart';
import '../../domain/listing_category_style.dart';
import '../../nfr_constants.dart';
import '../../widgets/category_glyph.dart';
import 'clustering/marker_builder.dart';
import 'marker_label_layout.dart';

/// Marker 图层。
///
/// **本层不吃指针事件**（2026-10-07 真机缺陷修复）。它盖在底图之上且铺满全屏，
/// 原先用 `GestureDetector(behavior: HitTestBehavior.opaque)` 做命中，后果是
/// `RenderStack` 命中本层后**不再向下查找兄弟节点** —— 底图（高德平台视图、
/// 降级底图画布）从此收不到任何指针，真机上表现为**地图拖不动、缩放不动**，
/// 且两条分支同时失效（真地图分支此前没在真机跑过，所以一直未暴露）。
///
/// 改用 [Listener] + [HitTestBehavior.translucent]：
/// - `translucent`：命中后仍让命中链继续下探，底图照常收到全部指针事件；
/// - [Listener] 不是手势识别器、不进手势竞技场，不与底图的原生相机抢手势；
/// - 绘制层用 [IgnorePointer] 包住：带 painter 的 `CustomPaint` 默认自认命中，
///   不显式排除的话 `translucent` 也救不回来（详见 build 内注释）；
/// - 点击改由「单指 + 位移 ≤ [kTouchSlop]」自行判定，拖动与捏合都不会误报选中。
class MarkerLayer extends StatefulWidget {
  const MarkerLayer({
    super.key,
    required this.markers,
    required this.supplyDemandById,
    this.labels = const <MarkerLabelPlacement>[],
    this.selectedListingId,
    this.onTapMarker,
  });

  /// 待渲染的 Marker（已含聚合判定，见 [buildMarkers]）。
  final List<MapMarker> markers;

  /// 本帧要画的类目名标签（装配期布局结果，见 `marker_label_layout.dart`）。
  ///
  /// 布局**不在本层计算**：它依赖可见区域与相机停稳时机，属装配段职责
  /// （KTD4 / KTD8）；本层只负责画与读屏播报。
  final List<MarkerLabelPlacement> labels;

  /// 信息 ID → 供需 —— 决定画实心圆还是空心圆 + ? 角标。
  ///
  /// 传**已建好的表**而非查询回调：回调很容易被实现成对原始列表的
  /// `firstWhere`，那样每画一个 Marker 就扫一遍全表，5 万点档位下是 O(n²)。
  /// 而这类开销发生在 `paint()` 内，真机上表现为掉帧，极易被误判成
  /// 「CustomPaint 画不动」，把优化引向降 Pin 上限这种错误方向。
  ///
  /// 用 Map 而非让 [MapMarker] 自带该字段：聚合模块无 Flutter 依赖、也不该
  /// 知道供需概念，让 `ClusterPoint` 多背一个字段会把业务语义漏进纯算法层。
  final Map<String, SupplyDemand> supplyDemandById;

  /// 当前选中的信息 ID，选中态放大到 42×42（PRD §6.4.2）。
  final String? selectedListingId;

  /// 点击回调。传入被点中的 Marker。
  final void Function(MapMarker marker)? onTapMarker;

  /// 反查点击落在哪个 Marker 上。
  ///
  /// **倒序遍历**：绘制是正序，后画的压在上面，命中判定必须与视觉一致，
  /// 否则用户点到的是被压在下面那个。
  ///
  /// 放在 Widget 而非 State 上：它只依赖 [markers] 与 [selectedListingId] 两个
  /// 入参，不依赖指针账本，留在 Widget 上可被单测直接调用（无需挂载）。
  ///
  /// 返回命中的 Marker；未命中返回 null。
  MapMarker? hitTestMarker(Offset position) {
    for (int i = markers.length - 1; i >= 0; i--) {
      final m = markers[i];
      // 叠点堆外圈还露着叠影，命中半径要按「最远一层叠影」算，否则点叠影
      // 那一侧会被判成未命中，用户感觉「明明点在图上却没反应」。
      final double visualRadius = _radiusOf(m, selectedListingId) +
          (_stackGhostReach(m) * _kStackGhostStepPx);
      // 视觉直径 34 已低于 44 的触控下限（2026-11-30 I4-1 整体下调一档），
      // 故命中半径取「视觉半径」与 [kMarkerMinTouchDiameter]/2 的较大者：
      // 只扩大热区、不放大图形，密集处点叠影/边缘也不会「点了没反应」。
      final double radius = math.max(
        visualRadius,
        kMarkerMinTouchDiameter / 2,
      );
      final double dx = position.dx - m.x;
      final double dy = position.dy - m.y;
      if (dx * dx + dy * dy <= radius * radius) return m;
    }
    return null;
  }

  @override
  State<MarkerLayer> createState() => _MarkerLayerState();
}

/// [MarkerLayer] 的状态：只持有「判定点击」所需的指针账本，不参与绘制。
class _MarkerLayerState extends State<MarkerLayer> {
  /// 本次手势的按下位置；多指期间为 null（见 [Listener.onPointerDown]）。
  Offset? _downPosition;

  /// 当前按在屏上的手指数。
  ///
  /// >1 一律不判点击：捏合缩放期间位移必然超过阈值，本就不会命中；
  /// 但第二根手指抬起时若按单指判点击，会在地图缩放收尾处误报一次选中。
  int _activePointers = 0;

  @override
  void initState() {
    super.initState();
    _warmCategoryIcons();
  }

  @override
  void didUpdateWidget(MarkerLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.markers, widget.markers)) _warmCategoryIcons();
  }

  /// 预热本帧 Marker 会用到的类目矢量图（白色＝资源态、分类色＝需求态）。
  ///
  /// 为什么在 State 里预热而不是在 paint 里同步解析：SVG 解析只有异步 API，
  /// 放进 paint 会变成「每个 Marker 每帧解析一次」；预热后按 (id, 颜色) 复用，
  /// 解析完成由 [CategoryIconPictures.revision] 直接驱动本层重绘。
  void _warmCategoryIcons() {
    final Set<int?> ids = <int?>{};
    final Set<Color> colors = <Color>{
      Color(AppColors.surface),
      neutralCategoryColor,
    };
    for (final MapMarker marker in widget.markers) {
      ids.add(
        midCategoryIconIdFor(
          // 聚合簇只有配色与数字，不带二级信息（见 MapMarker 文档）。
          leafCategoryId: switch (marker) {
            SinglePointMarker() => marker.leafCategoryId,
            StackMarker() => marker.leafCategoryId,
            ClusterMarker() => null,
          },
          topCategory: marker.topCategory,
        ),
      );
      colors.add(marker.topCategory?.color ?? neutralCategoryColor);
    }
    CategoryIconPictures.warmUp(ids, colors);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      // translucent：本层命中后仍让 RenderStack 继续向下查找兄弟节点，
      // 底图才能照常收到指针事件。改成 opaque 会立刻复现「地图拖不动」。
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (_activePointers == 0) _downPosition = event.localPosition;
        _activePointers++;
      },
      onPointerUp: (event) {
        _activePointers = _activePointers > 0 ? _activePointers - 1 : 0;
        final Offset? down = _downPosition;
        _downPosition = null;
        // 还有手指按着 → 这是多点手势的其中一根抬起，不是点击。
        if (_activePointers > 0 || down == null) return;
        // 位移超过触控抖动阈值 → 是拖动（或缩放收尾的残余位移），不是点击。
        if ((event.localPosition - down).distance > kTouchSlop) return;
        final hit = widget.hitTestMarker(event.localPosition);
        if (hit != null) widget.onTapMarker?.call(hit);
      },
      onPointerCancel: (event) {
        _activePointers = _activePointers > 0 ? _activePointers - 1 : 0;
        if (_activePointers == 0) _downPosition = null;
      },
      // IgnorePointer 不是多余的：`CustomPaint` **一旦带 painter 自己就是命中目标**
      // （`CustomPainter.hitTest` 默认返回 null，而 `RenderCustomPaint` 把 null 当命中，
      // 即 `?? true`）。少了这层，Listener 的 hitTestChildren 会返回 true，
      // Listener 随之返回 true，`RenderStack` 照样停止下探 —— 只换成 translucent
      // 是修不好的（2026-10-07 实测：带 painter 的 CustomPaint 使底层指针计数归零）。
      child: IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              painter: _MarkerPainter(
                markers: widget.markers,
                labels: widget.labels,
                supplyDemandById: widget.supplyDemandById,
                selectedListingId: widget.selectedListingId,
              ),
              // 铺满父级：CustomPaint 无 child 时默认尺寸为零，画不出任何东西。
              size: Size.infinite,
            ),
            // 读屏语义节点：画布上的文字对无障碍不可见，逐个标签补一个语义节点，
            // 播报「类目名」。图层整体在 IgnorePointer 内，不影响命中与手势。
            for (final label in widget.labels)
              Positioned.fromRect(
                rect: label.rect,
                child: Semantics(
                  label: label.text,
                  container: true,
                  child: const SizedBox.expand(),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Marker 的绘制半径。
double _radiusOf(MapMarker marker, String? selectedListingId) {
  return switch (marker) {
    ClusterMarker() => marker.diameter / 2,
    StackMarker() => _stackDiameter(marker, selectedListingId) / 2,
    SinglePointMarker() =>
      (marker.listingId == selectedListingId
              ? kSelectedMarkerDiameter
              : kSinglePointMarkerDiameter) /
          2,
  };
}

/// 叠点堆每多一层叠影的偏移量（逻辑像素）。
const double _kStackGhostStepPx = 4;

/// 叠点堆实际画出的叠影层数（不含主层）。
///
/// 层数由 `NfrOverlap.stackGhostMax` 封顶：再多的成员只体现在数量角标上。
///
/// 参数：[marker] 待画的叠点堆。
/// 返回：叠影层数（0–[NfrOverlap.stackGhostMax]）。
int _stackGhostReach(MapMarker marker) {
  if (marker is! StackMarker) return 0;
  final int available = marker.accentCategories.length - 1;
  if (available <= 0) return 0;
  return math.min(NfrOverlap.stackGhostMax, available);
}

/// 叠点堆的 Pin 直径（选中时与单点一致放大到 42）。
///
/// 参数：[marker] 叠点堆；[selectedListingId] 当前选中的信息 ID。
/// 返回：直径（逻辑像素）。
double _stackDiameter(StackMarker marker, String? selectedListingId) {
  final bool selected =
      selectedListingId != null && marker.contains(selectedListingId);
  return selected ? kSelectedMarkerDiameter : kSinglePointMarkerDiameter;
}

/// 已完成整形的文本缓存。
///
/// **为什么必须缓存**：`TextPainter.layout()` 做的是完整的文字整形（字体查找、
///字形映射、度量），成本远高于 `paint()`。原实现每个 Marker 每帧新建一个
/// TextPainter，5 万点即每帧 5 万次整形 —— 实测单帧 2.48 秒，且每点耗时
/// 从 1 万点的 25.7µs 反弹到 5 万点的 49.7µs（超线性，来自大量短命对象的
/// GC 压力）。而实际组合极少：字形 25 个二级 + 中性（未登记时退回一级的 5 个），
/// 每种 × 2 配色 × 2 尺寸，上界仍只有几十个；聚合数字再多也只是几十个取值。
///
/// **为什么是顶层而非 painter 字段**：`_MarkerPainter` 每帧都是新实例，
/// 挂在实例上等于没缓存。
///
/// **为什么有容量上限**：聚合数字的取值不封闭（1–999+），无上限则缓存会随
/// 用户浏览不断增长。超限直接清空而非 LRU：命中率在稳态下本就接近 1，
/// 维护 LRU 的成本高于偶尔重建一次。
final Map<_TextKey, TextPainter> _textCache = {};

const int _kTextCacheCapacity = 512;

/// 字体族要进键：图标走 MaterialIcons，数字走默认族，同一码位在两族下是
/// 完全不同的字形，漏掉它会让图标画成方框。
typedef _TextKey = ({
  String text,
  int color,
  double size,
  int weight,
  String? family,
});

TextPainter _cachedPainter({
  required String text,
  required Color color,
  required double fontSize,
  required FontWeight fontWeight,
  String? fontFamily,
  String? fontPackage,
}) {
  final key = (
    text: text,
    // 用 toARGB32 而非 Color 本身作键的一部分：Color 的 == 可用，但把值摊平
    // 成 int 能让 record 的哈希更廉价，而这里每帧要查几万次。
    color: color.toARGB32(),
    size: fontSize,
    // 用 value（100–900 的字重数值）而非已废弃的 index。
    weight: fontWeight.value,
    family: fontFamily,
  );
  final cached = _textCache[key];
  if (cached != null) return cached;

  if (_textCache.length >= _kTextCacheCapacity) _textCache.clear();

  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        fontSize: fontSize,
        fontWeight: fontWeight,
        fontFamily: fontFamily,
        package: fontPackage,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  _textCache[key] = painter;
  return painter;
}

/// 测量类目名标签的单行文字尺寸。
///
/// 复用 [_cachedPainter]：标签字号与字重固定，同一批类目名的测量结果在整段
/// 相机停留期间完全可复用，新建 `TextPainter` 只是白付一次文字整形成本。
///
/// 参数：[text] 标签文案。
/// 返回：单行文字尺寸（逻辑像素）。
Size measureMarkerLabelText(String text) {
  final painter = _cachedPainter(
    text: text,
    color: Color(AppColors.textPrimary),
    fontSize: markerLabelFontSize(),
    fontWeight: FontWeight.w500,
  );
  return Size(painter.width, painter.height);
}

class _MarkerPainter extends CustomPainter {
  _MarkerPainter({
    required this.markers,
    required this.labels,
    required this.supplyDemandById,
    required this.selectedListingId,
    // 类目矢量图是异步解析的：就绪后自增版本号，直接驱动本层重绘，
    // 不必让外层 setState 重建整棵 Marker 树。
  }) : super(repaint: CategoryIconPictures.revision);

  final List<MapMarker> markers;
  final List<MarkerLabelPlacement> labels;
  final Map<String, SupplyDemand> supplyDemandById;
  final String? selectedListingId;

  @override
  void paint(Canvas canvas, Size size) {
    // 先画聚合圆再画单点：PRD §6.4.2 要求「用 zIndex 让聚合圆压在单点之下」。
    // 单层画布没有 zIndex，绘制顺序即层级。
    for (final m in markers) {
      if (m is ClusterMarker) _paintCluster(canvas, m);
    }
    for (final m in markers) {
      if (m is SinglePointMarker) _paintSinglePoint(canvas, m);
    }
    // 叠点堆最后画（压在最上层）：它代表「重合的几条」，被单点盖住就等于
    // 又回到「点不到」的老问题；命中判定是倒序遍历，顺序与之一致。
    for (final m in markers) {
      if (m is StackMarker) _paintStack(canvas, m);
    }
    // 标签最后画：它带实底胶囊，必须压住底图 POI 名称与任何 Pin（R6）。
    for (final label in labels) {
      _paintLabel(canvas, label);
    }
  }

  /// 画一枚类目名标签：实底胶囊 → 色点 → 文字。
  ///
  /// 顺序有意如此：先铺底再画内容，底色才能压住底图文字；色点先于文字，
  /// 避免圆形盖住首字。
  ///
  /// 参数：[canvas] 画布；[label] 已定位的标签。
  void _paintLabel(Canvas canvas, MarkerLabelPlacement label) {
    final RRect rrect = RRect.fromRectAndRadius(
      label.rect,
      Radius.circular(markerLabelCornerRadius()),
    );
    canvas.drawRRect(
      rrect,
      Paint()..color = Color(AppColors.surface).withValues(alpha: 0.94),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = Color(AppColors.border)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    canvas.drawCircle(
      label.dotCenter,
      markerLabelDotRadius(),
      Paint()..color = label.dotColor,
    );
    final painter = _cachedPainter(
      text: label.text,
      color: Color(AppColors.textPrimary),
      fontSize: markerLabelFontSize(),
      fontWeight: FontWeight.w500,
    );
    painter.paint(
      canvas,
      Offset(
        label.rect.left + markerLabelTextInset(),
        label.rect.center.dy - painter.height / 2,
      ),
    );
  }

  /// 聚合 Marker：实心分类色圆 + 白色描边 + 轻投影（2026-11-01 定稿方案 A）。
  ///
  /// **为什么从「白底空心」改为「实心彩底」**：
  /// - 白底圆在米色地图上对比只有约 1.1:1，远景下整簇像"没加载出来的占位"；
  /// - 单点 Marker 是实心彩底 + 白图标，聚合若用空心白底就成了两套图形语言；
  /// - 2px 白描边把相邻两个簇自然分开，解决重叠时"双层灰圈"互相压边的问题。
  ///
  /// **底色取 deepColor**：白字落在原色上只有 2.54–4.23:1（design_tokens.dart:74），
  /// 换 deepColor 后五类均达到 4.5:1。投影只露出一道下缘，用来把簇从路网里抬起来。
  void _paintCluster(Canvas canvas, ClusterMarker marker) {
    // 大类可空：远景簇由服务端预聚合，`clusters[]` 不带类目（toCluster 恒回 null），
    // 此时用**品牌主色**而不是中性灰 —— 灰色实心圆看起来像"坏掉的占位"，
    // 而远景簇的语义本来就是「这一片有供需信息」，用主色表达这个语义最准确。
    final category = marker.topCategory;
    final Color fillColor = category?.deepColor ?? Color(AppColors.primary);
    final Offset center = Offset(marker.x, marker.y);
    final double radius = marker.diameter / 2;

    final Path shadowPath = Path()
      ..addOval(Rect.fromCircle(center: center, radius: radius));
    canvas.drawShadow(shadowPath, const Color(0x40000000), 3, false);

    canvas.drawCircle(center, radius, Paint()..color = fillColor);
    canvas.drawCircle(
      center,
      radius - 1,
      Paint()
        ..color = const Color(AppColors.surface)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    _paintCenteredText(
      canvas,
      center,
      text: marker.count > 999 ? '999+' : '${marker.count}',
      color: const Color(AppColors.surface),
      // 只有最大档加粗放大；阈值随 2026-11-30 档位下调由 48 改为 40。
      // 大档字号由 16 收到 15：圆缩到 40 后内径约 37px，「999+」在 16 号下
      // 已顶到白环，15 号留出余量。
      fontSize: marker.diameter >= 40 ? 15 : 13,
      fontWeight: FontWeight.w700,
    );
  }

  /// 单点 Marker：资源＝分类色实心 + 白图标；需求＝白底 + 分类色描边 + 分类色图标 + ? 角标。
  void _paintSinglePoint(Canvas canvas, SinglePointMarker marker) {
    final category = marker.topCategory;
    // 同 _paintCluster：查不到大类时降级为中性配色，Pin 仍然画出来。
    final Color pinColor = category?.color ?? neutralCategoryColor;
    // 圆心字形按「叶子 → 二级 → 一级」取（I1 定稿后叶子也有独立字形）：
    // 一级只有 5 个字形，同族 3–5 个二级共用一个时，密集处读不出「这一片在租什么」。
    // 三级都查不到才用中性图标 —— 顺序不能反过来，否则一级字形会盖住二级。
    final IconData pinIcon = category == null
        ? neutralCategoryIcon
        : l2CategoryIcon(marker.leafCategoryId) ?? category.icon;
    final int? pinIconId = midCategoryIconIdFor(
      leafCategoryId: marker.leafCategoryId,
      topCategory: category,
    );
    final isSelected = marker.listingId == selectedListingId;
    final double diameter = isSelected
        ? kSelectedMarkerDiameter
        : kSinglePointMarkerDiameter;
    final center = Offset(marker.x, marker.y);
    // 查不到按资源处理：Marker 的 listingId 来自同一批 listings，缺失说明
    // 两个入参不配套，是编码错误而非数据情况，故用 assert 暴露而不静默兜底。
    assert(
      supplyDemandById.containsKey(marker.listingId),
      '${marker.listingId} 不在 supplyDemandById 内，markers 与该表不是同一批数据',
    );
    final isSupply = supplyDemandById[marker.listingId] != SupplyDemand.demand;

    _paintPinBody(
      canvas,
      center,
      diameter: diameter,
      color: pinColor,
      iconId: pinIconId,
      icon: pinIcon,
      isSupply: isSupply,
      isSelected: isSelected,
    );

    if (!isSupply) _paintDemandBadge(canvas, center, diameter / 2, pinColor);
  }

  /// 叠点堆：主层 Pin + 后方向右下的若干层「其它条分类色」叠影 + 数量角标。
  ///
  /// 叠影用组内其它条的分类色而非统一灰度：一眼能读出「这里不止一类」，
  /// 且与主层（完整度最高的那条）形成对照。
  void _paintStack(Canvas canvas, StackMarker marker) {
    final String? selectedId = selectedListingId;
    final bool isSelected = selectedId != null && marker.contains(selectedId);
    final double diameter = isSelected
        ? kSelectedMarkerDiameter
        : kSinglePointMarkerDiameter;
    final double radius = diameter / 2;
    final center = Offset(marker.x, marker.y);

    // 从最远一层往近处画，近的压住远的。
    for (int i = _stackGhostReach(marker); i >= 1; i--) {
      final Color ghostColor =
          marker.accentCategories[i]?.color ?? neutralCategoryColor;
      final Offset ghostCenter = center.translate(
        _kStackGhostStepPx * i,
        _kStackGhostStepPx * i,
      );
      canvas.drawCircle(
        ghostCenter,
        radius,
        Paint()..color = Color(AppColors.surface).withValues(alpha: 0.78),
      );
      canvas.drawCircle(
        ghostCenter,
        radius - 1,
        Paint()
          ..color = ghostColor.withValues(alpha: i == 1 ? 0.52 : 0.28)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }

    final category = marker.topCategory;
    final Color pinColor = category?.color ?? neutralCategoryColor;
    final IconData pinIcon = category == null
        ? neutralCategoryIcon
        : l2CategoryIcon(marker.leafCategoryId) ?? category.icon;
    final int? pinIconId = midCategoryIconIdFor(
      leafCategoryId: marker.leafCategoryId,
      topCategory: category,
    );
    assert(
      supplyDemandById.containsKey(marker.representativeId),
      '${marker.representativeId} 不在 supplyDemandById 内，markers 与该表不是同一批数据',
    );
    final bool isSupply =
        supplyDemandById[marker.representativeId] != SupplyDemand.demand;

    _paintPinBody(
      canvas,
      center,
      diameter: diameter,
      color: pinColor,
      iconId: pinIconId,
      icon: pinIcon,
      isSupply: isSupply,
      isSelected: isSelected,
    );
    // 数量角标**替代**需求态的 ? 角标：同一位置只能挂一个角标，而条数比供需
    // 更紧急；供需态仍由 Pin 本体的实心/空心表达，逐条供需在清单行内标明。
    _paintCountBadge(canvas, center, radius, marker.count);
  }

  /// 画一枚 Pin 的本体（实心/空心 + 圆心字形 + 选中阴影），供需角标由调用方补。
  ///
  /// 抽出来是因为单点与叠点堆的主层规则完全一致 —— 两处各写一份的话，
  /// 改一次配色或选中阴影就得改两个地方，而漏改的那处只在真机上看得出。
  ///
  /// 参数：
  /// - [canvas] 画布；
  /// - [center] Pin 圆心；
  /// - [diameter] 直径（34 或选中 42）；
  /// - [color] 分类色（查不到时中性色）；
  /// - [iconId] 类目图标资产 id（I1 定稿字形）；
  /// - [icon] 资产未就绪 / 未登记时的 Material 兜底字形；
  /// - [isSupply] 资源＝实心 / 需求＝空心；
  /// - [isSelected] 是否选中（画阴影）。
  void _paintPinBody(
    Canvas canvas,
    Offset center, {
    required double diameter,
    required Color color,
    required int? iconId,
    required IconData icon,
    required bool isSupply,
    required bool isSelected,
  }) {
    final double radius = diameter / 2;
    if (isSelected) {
      // 选中态阴影：单靠放大 8px 在密集区域看不出来，须有阴影把它从同色邻居中拔出。
      canvas.drawCircle(
        center.translate(0, 2),
        radius,
        Paint()
          ..color = const Color(0x33000000)
          ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 4),
      );
    }

    if (isSupply) {
      canvas.drawCircle(center, radius, Paint()..color = color);
    } else {
      canvas.drawCircle(center, radius, Paint()..color = Color(AppColors.surface));
      canvas.drawCircle(
        center,
        radius - 1,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }

    // 高德式 2px 白环（I1 §五）：贴在盘外缘，保证 Pin 与底图路网、相邻 Pin 分离。
    canvas.drawCircle(
      center,
      radius + 1,
      Paint()
        ..color = const Color(AppColors.surface)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    // 字形占盘 60%（设计 §五 54–58%，取 34→20 / 42→25 的可整除档）。
    final double glyphSize = diameter * 0.6;
    final Color glyphColor = isSupply ? Color(AppColors.surface) : color;
    // 矢量图未就绪时不画空白：退回 Material 兜底，避免首帧出现「无字形的圆」。
    if (!CategoryIconPictures.paint(
      canvas,
      iconId,
      center,
      glyphSize,
      glyphColor,
    )) {
      _paintIcon(canvas, center, icon: icon, size: glyphSize, color: glyphColor);
    }
  }

  /// 需求态 ? 角标（右上，不占圆心 —— 圆心已被分类图标占用，PRD §6.4.2）。
  ///
  /// 参数：[canvas] 画布；[center] Pin 圆心；[radius] Pin 半径；[color] 分类色。
  void _paintDemandBadge(
    Canvas canvas,
    Offset center,
    double radius,
    Color color,
  ) {
    final badgeCenter = center.translate(radius * 0.7, -radius * 0.7);
    canvas.drawCircle(badgeCenter, 8, Paint()..color = color);
    canvas.drawCircle(
      badgeCenter,
      8,
      Paint()
        ..color = Color(AppColors.surface)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    _paintCenteredText(
      canvas,
      badgeCenter,
      text: '?',
      color: Color(AppColors.surface),
      fontSize: 11,
      fontWeight: FontWeight.w700,
    );
  }

  /// 叠点堆的数量角标（右上，深色胶囊 + 白字）。
  ///
  /// 用深色而非分类色：分类色在中低对比度下与 Pin 本体糊成一团，数量就失去了
  /// 「这里不止一条」的提示作用（分类色白字本就不达 4.5:1，见 design_tokens）。
  ///
  /// 参数：
  /// - [canvas] 画布；
  /// - [center] Pin 圆心；
  /// - [radius] Pin 半径（角标贴在圆外 0.72R 处）；
  /// - [count] 组内条数，超过 `NfrOverlap.badgeMaxCount` 显示「N+」。
  void _paintCountBadge(Canvas canvas, Offset center, double radius, int count) {
    final String text = count > NfrOverlap.badgeMaxCount
        ? '${NfrOverlap.badgeMaxCount}+'
        : '$count';
    final TextPainter painter = _cachedPainter(
      text: text,
      color: Color(AppColors.surface),
      fontSize: 11,
      fontWeight: FontWeight.w700,
    );
    // 固定高度、宽度随字数走：一位数时是圆角方，两位数自动变宽，不挤字。
    final double width = math.max(19.0, painter.width + 10);
    const double height = 19;
    final Rect rect = Rect.fromCenter(
      center: center.translate(radius * 0.72, -radius * 0.72),
      width: width,
      height: height,
    );
    final RRect rrect = RRect.fromRectAndRadius(rect, const Radius.circular(9.5));
    canvas.drawRRect(rrect, Paint()..color = const Color(AppColors.textPrimary));
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = Color(AppColors.surface)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    painter.paint(
      canvas,
      rect.center - Offset(painter.width / 2, painter.height / 2),
    );
  }

  /// 把 [IconData] 当字形画出来。
  ///
  /// 图标字体在 Flutter 里就是一个字符，用 TextPainter 画比引入 SVG 解析轻得多。
  void _paintIcon(
    Canvas canvas,
    Offset center, {
    required IconData icon,
    required double size,
    required Color color,
  }) {
    final painter = _cachedPainter(
      text: String.fromCharCode(icon.codePoint),
      color: color,
      fontSize: size,
      fontWeight: FontWeight.normal,
      fontFamily: icon.fontFamily,
      fontPackage: icon.fontPackage,
    );
    painter.paint(
      canvas,
      center - Offset(painter.width / 2, painter.height / 2),
    );
  }

  void _paintCenteredText(
    Canvas canvas,
    Offset center, {
    required String text,
    required Color color,
    required double fontSize,
    required FontWeight fontWeight,
  }) {
    final painter = _cachedPainter(
      text: text,
      color: color,
      fontSize: fontSize,
      fontWeight: fontWeight,
    );
    painter.paint(
      canvas,
      center - Offset(painter.width / 2, painter.height / 2),
    );
  }

  @override
  bool shouldRepaint(_MarkerPainter oldDelegate) =>
      // 列表按引用比较：Marker 列表每次重算都是新实例，逐项深比 5 万条
      // 反而比重绘更贵。标签布局同理由引用比较 —— 布局只在装配段重算。
      !identical(oldDelegate.markers, markers) ||
      !identical(oldDelegate.labels, labels) ||
      oldDelegate.selectedListingId != selectedListingId;
}
