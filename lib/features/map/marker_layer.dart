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

import '../../app_motion.dart';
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
      final double visualRadius =
          _radiusOf(m, selectedListingId) +
          (_stackGhostReach(m) * _kStackGhostStepPx);
      // 视觉直径 34 已低于 44 的触控下限（2026-11-30 I4-1 整体下调一档），
      // 故命中半径取「视觉半径」与 [kMarkerMinTouchDiameter]/2 的较大者：
      // 只扩大热区、不放大图形，密集处点叠影/边缘也不会「点了没反应」。
      final double radius = math.max(visualRadius, kMarkerMinTouchDiameter / 2);
      final double dx = position.dx - m.x;
      final double dy = position.dy - m.y;
      if (dx * dx + dy * dy <= radius * radius) return m;
    }
    return null;
  }

  @override
  State<MarkerLayer> createState() => _MarkerLayerState();
}

/// 计算首屏进场的分批索引。
///
/// 规则：按与 [center] 的距离由近到远排序，每 [batchMax] 条切一批；同一批共享
/// 延迟，批间隔由调用方取 `motion/press`。先排序再切批，既满足「近处先出现」，
/// 又用单批上限避免一批过大仍然像整屏同时闪现。
///
/// 参数：[markers] 待分批的 Marker；[center] 分批中心（通常为屏幕中心）；
/// [batchMax] 单批上限，默认取 [NfrPerf.enterStaggerBatchMax]。
/// 返回：与 [markers] 等长的批索引列表，近处为 0。
@visibleForTesting
List<int> computeMarkerEntryBatches(
  List<MapMarker> markers,
  Offset center, {
  int batchMax = NfrPerf.enterStaggerBatchMax,
}) {
  final int maxPerBatch = batchMax <= 0 ? 1 : batchMax;
  final List<int> order = List<int>.generate(markers.length, (int i) => i);
  order.sort((int a, int b) {
    final double da =
        (Offset(markers[a].x, markers[a].y) - center).distanceSquared;
    final double db =
        (Offset(markers[b].x, markers[b].y) - center).distanceSquared;
    return da.compareTo(db);
  });
  final List<int> batches = List<int>.filled(markers.length, 0);
  for (int k = 0; k < order.length; k++) {
    batches[order[k]] = k ~/ maxPerBatch;
  }
  return batches;
}

/// [MarkerLayer] 的状态：指针账本 + 三个动效控制器。
///
/// 三个控制器互不替代：
/// - [_selectionController]：U-11 选中回弹（0.97 → 1.02 → 1，两段 `motion/press`）；
/// - [_layerController]：U-12 新旧点集整层淡出 / 淡入（`motion/layer`，默认关）；
/// - [_entryController]：U-13 首屏按距离分批上浮（仅首帧）。
class _MarkerLayerState extends State<MarkerLayer>
    with TickerProviderStateMixin {
  /// 本次手势的按下位置；多指期间为 null（见 [Listener.onPointerDown]）。
  Offset? _downPosition;

  /// 当前按在屏上的手指数。
  ///
  /// >1 一律不判点击：捏合缩放期间位移必然超过阈值，本就不会命中；
  /// 但第二根手指抬起时若按单指判点击，会在地图缩放收尾处误报一次选中。
  int _activePointers = 0;

  /// 选中回弹控制器（0..1 映射为 0.97 → 1.02 → 1）。
  late final AnimationController _selectionController;

  /// 图层过渡控制器（0..0.5 旧点集淡出，0.5..1 新点集淡入）。
  late final AnimationController _layerController;

  /// 首屏进场控制器（0..1 覆盖全部批次）。
  late final AnimationController _entryController;

  /// 图层过渡中的旧点集；null 表示不在过渡中。
  List<MapMarker>? _outgoingMarkers;

  /// 图层过渡中的新点集。
  List<MapMarker>? _incomingMarkers;

  /// 快速连续切换时只做「从当前不透明度淡入最新点集」，不排队播过期点集。
  bool _layerFadeInOnly = false;

  /// 快速连续切换时接续的起始不透明度。
  double _layerFadeInStart = 0;

  /// 首屏进场绑定的点集；用引用相等判断，筛选后的新点集不会重播。
  List<MapMarker>? _entryMarkers;

  /// 与点集等长的批索引；空表示当前没有进场动画。
  List<int> _entryBatchByMarker = const <int>[];

  /// 进场动画总时长（ms）：单批 fade + (批数 - 1) × 批间隔。
  int _entryTotalMs = 0;

  /// 是否已播过首屏进场，保证「仅首帧」。
  bool _entryPlayed = false;

  @override
  void initState() {
    super.initState();
    _selectionController = AnimationController(
      vsync: this,
      duration: AppMotion.pressDuration * 2,
      value: 1,
    );
    _layerController = AnimationController(
      vsync: this,
      duration: AppMotion.layerDuration,
    );
    _entryController = AnimationController(
      vsync: this,
      duration: AppMotion.fadeDuration,
    );
    _warmCategoryIcons();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 首次挂载时点集已在入参里（地图首帧）也能播进场。
    _maybeStartEntry();
  }

  @override
  void didUpdateWidget(MarkerLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.markers, widget.markers)) {
      _warmCategoryIcons();
      _cancelEntry();
      _handleLayerChange(oldWidget.markers);
      _maybeStartEntry();
    }
    if (oldWidget.selectedListingId != widget.selectedListingId) {
      if (widget.selectedListingId == null) {
        _selectionController.value = 1;
      } else {
        _playSelectionBounce();
      }
    }
  }

  @override
  void dispose() {
    _selectionController.dispose();
    _layerController.dispose();
    _entryController.dispose();
    super.dispose();
  }

  /// 选中态缩放比例：前半段 0.97 → 1.02（spring），后半段 1.02 → 1（ease-out）。
  ///
  /// 返回：当前帧应乘在选中 Pin 直径上的比例；未播放时为 1。
  double get _selectionScale {
    if (!_selectionController.isAnimating) return 1;
    final double t = _selectionController.value;
    if (t < 0.5) {
      final double p = AppMotion.spring.transform((t * 2).clamp(0.0, 1.0));
      return kSelectedMarkerPressScale +
          (kSelectedMarkerOvershootScale - kSelectedMarkerPressScale) * p;
    }
    final double p = Curves.easeOut.transform(((t - 0.5) * 2).clamp(0.0, 1.0));
    return kSelectedMarkerOvershootScale +
        (1 - kSelectedMarkerOvershootScale) * p;
  }

  /// 图层整体不透明度：前半段 1 → 0，后半段 0 → 1；快速切换时从当前值续淡。
  ///
  /// 返回：0..1 的不透明度；未过渡时为 1。
  double get _layerOpacity {
    if (!_layerController.isAnimating) return 1;
    final double t = _layerController.value;
    if (_layerFadeInOnly) {
      return (_layerFadeInStart + (1 - _layerFadeInStart) * t).clamp(0.0, 1.0);
    }
    return t < 0.5 ? 1 - t * 2 : (t - 0.5) * 2;
  }

  /// 当前帧要画的点集：过渡前半段画旧点集、后半段画新点集。
  ///
  /// 返回：本帧的 Marker 列表。
  List<MapMarker> get _shownMarkers {
    if (!_layerController.isAnimating || _layerFadeInOnly) {
      return widget.markers;
    }
    return _layerController.value < 0.5
        ? (_outgoingMarkers ?? widget.markers)
        : (_incomingMarkers ?? widget.markers);
  }

  /// 播放选中回弹；减弱动态或全局关闭时直接落终态。
  void _playSelectionBounce() {
    if (!AppMotion.shouldAnimate(context)) {
      _selectionController.value = 1;
      return;
    }
    _selectionController.forward(from: 0);
  }

  /// 处理图层切换：默认关或减弱动态时立即换点集；否则整层淡出再淡入。
  ///
  /// 过渡中又收到新选择时，按 U-12 取消旧过渡：从当前不透明度直接切到最新点集，
  /// 不排队播放过期点集。
  ///
  /// 参数：[previous] 本次更新前的点集。
  void _handleLayerChange(List<MapMarker> previous) {
    if (!AppMotion.layerEnabled || !AppMotion.shouldAnimate(context)) {
      _layerController.stop();
      _outgoingMarkers = null;
      _incomingMarkers = null;
      _layerFadeInOnly = false;
      _layerController.value = 1;
      return;
    }
    if (_layerController.isAnimating) {
      final double current = _layerOpacity;
      _layerController.stop();
      _layerFadeInOnly = true;
      _layerFadeInStart = current;
      _outgoingMarkers = null;
      _incomingMarkers = widget.markers;
      _layerController.duration = AppMotion.layerDuration ~/ 2;
      _layerController.forward(from: 0);
      return;
    }
    _layerFadeInOnly = false;
    _outgoingMarkers = previous;
    _incomingMarkers = widget.markers;
    _layerController.duration = AppMotion.layerDuration;
    _layerController.forward(from: 0);
  }

  /// 首屏进场：仅在第一次拿到非空点集时播一次。
  ///
  /// 批次按与屏幕中心的距离由近到远切分，单批上限取
  /// [NfrPerf.enterStaggerBatchMax]，批间隔复用 `motion/press`。
  void _maybeStartEntry() {
    if (_entryPlayed || widget.markers.isEmpty || !mounted) return;
    if (!AppMotion.shouldAnimate(context)) {
      _entryPlayed = true;
      return;
    }
    final Size size = MediaQuery.sizeOf(context);
    final List<int> batches = computeMarkerEntryBatches(
      widget.markers,
      Offset(size.width / 2, size.height / 2),
    );
    final int batchCount = batches.isEmpty ? 1 : batches.reduce(math.max) + 1;
    final int totalMs =
        AppMotionDuration.fade + (batchCount - 1) * AppMotionDuration.press;
    _entryMarkers = widget.markers;
    _entryBatchByMarker = batches;
    _entryTotalMs = totalMs;
    _entryController.duration = Duration(milliseconds: totalMs);
    _entryController.forward(from: 0);
    _entryPlayed = true;
  }

  /// 取消未播完的首屏进场（点集被替换时调用），不重播。
  void _cancelEntry() {
    if (!_entryController.isAnimating) return;
    _entryController.stop();
    _entryMarkers = null;
    _entryBatchByMarker = const <int>[];
    _entryTotalMs = 0;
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
            AnimatedBuilder(
              animation: Listenable.merge(<Listenable>[
                _selectionController,
                _layerController,
                _entryController,
              ]),
              builder: (BuildContext context, Widget? child) {
                final bool entryActive =
                    _entryBatchByMarker.isNotEmpty &&
                    identical(widget.markers, _entryMarkers) &&
                    _entryController.isAnimating;
                // Opacity 只包绘制层：语义节点不参与淡出，避免读屏焦点随动画跳动。
                return Opacity(
                  opacity: _layerOpacity,
                  child: CustomPaint(
                    painter: _MarkerPainter(
                      markers: _shownMarkers,
                      labels: widget.labels,
                      supplyDemandById: widget.supplyDemandById,
                      selectedListingId: widget.selectedListingId,
                      selectionScale: _selectionScale,
                      entryElapsedMs: entryActive
                          ? _entryController.value * _entryTotalMs
                          : _entryTotalMs.toDouble(),
                      entryTotalMs: _entryTotalMs,
                      entryBatchByMarker: entryActive
                          ? _entryBatchByMarker
                          : null,
                    ),
                    // 铺满父级：CustomPaint 无 child 时默认尺寸为零，画不出任何东西。
                    size: Size.infinite,
                  ),
                );
              },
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
    this.selectionScale = 1,
    this.entryElapsedMs = 0,
    this.entryTotalMs = 0,
    this.entryBatchByMarker,
    // 类目矢量图是异步解析的：就绪后自增版本号，直接驱动本层重绘，
    // 不必让外层 setState 重建整棵 Marker 树。
  }) : super(repaint: CategoryIconPictures.revision);

  final List<MapMarker> markers;
  final List<MarkerLabelPlacement> labels;
  final Map<String, SupplyDemand> supplyDemandById;
  final String? selectedListingId;

  /// 选中 Pin 的缩放比例（回弹用）；非选中帧为 1。
  final double selectionScale;

  /// 首屏进场已播放的毫秒数。
  final double entryElapsedMs;

  /// 首屏进场总时长（ms）；0 表示不启用分批。
  final int entryTotalMs;

  /// 与 [markers] 等长的批索引；null 表示当前不启用分批。
  final List<int>? entryBatchByMarker;

  @override
  void paint(Canvas canvas, Size size) {
    final List<int>? batches = entryBatchByMarker;
    final bool staggering =
        batches != null &&
        entryTotalMs > 0 &&
        entryElapsedMs < entryTotalMs &&
        batches.length == markers.length;
    if (staggering) {
      _paintStagger(canvas, size, batches);
    } else {
      _paintSteady(canvas);
    }
    // 标签最后画：它带实底胶囊，必须压住底图 POI 名称与任何 Pin（R6）。
    if (staggering) {
      final double labelAlpha = Curves.easeOut.transform(
        (entryElapsedMs / entryTotalMs).clamp(0.0, 1.0),
      );
      if (labelAlpha > 0 && labels.isNotEmpty) {
        canvas.saveLayer(
          Offset.zero & size,
          // 只借 alpha 合成整层；RGB 取 Token 深色，避免新增颜色字面量。
          Paint()
            ..color = Color(
              AppColors.textPrimary,
            ).withValues(alpha: labelAlpha),
        );
        for (final label in labels) {
          _paintLabel(canvas, label);
        }
        canvas.restore();
      }
    } else {
      for (final label in labels) {
        _paintLabel(canvas, label);
      }
    }
  }

  /// 稳态绘制：先聚合、再单点、最后叠点。
  ///
  /// 参数：[canvas] 画布。
  /// 返回：无。
  void _paintSteady(Canvas canvas) {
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
  }

  /// 首屏分批绘制：每批一个 saveLayer（统一不透明度）+ 上浮位移。
  ///
  /// 为什么按批 saveLayer 而不是逐 Marker 调色：逐 Marker 改 alpha 会让
  /// `CategoryIconPictures` 与 `_cachedPainter` 的 (id,color) 缓存按帧膨胀；
  /// 按批合成只需「3 个 z 序 × 批数」个图层，且稳态不付这个成本。
  ///
  /// 参数：[canvas] 画布；[size] 画布尺寸；[batches] 与 [markers] 等长的批索引。
  /// 返回：无。
  void _paintStagger(Canvas canvas, Size size, List<int> batches) {
    final int batchCount = batches.reduce(math.max) + 1;
    for (int pass = 0; pass < 3; pass++) {
      for (int batch = 0; batch < batchCount; batch++) {
        final ({double alpha, double dy}) entry = _entryForBatch(batch);
        if (entry.alpha <= 0) continue;
        canvas.saveLayer(
          Offset.zero & size,
          // 只借 alpha 合成整批；RGB 取 Token 深色，避免新增颜色字面量。
          Paint()
            ..color = Color(
              AppColors.textPrimary,
            ).withValues(alpha: entry.alpha),
        );
        if (entry.dy != 0) canvas.translate(0, entry.dy);
        for (int i = 0; i < markers.length; i++) {
          if (batches[i] != batch) continue;
          final MapMarker marker = markers[i];
          if (pass == 0 && marker is ClusterMarker) {
            _paintCluster(canvas, marker);
          } else if (pass == 1 && marker is SinglePointMarker) {
            _paintSinglePoint(canvas, marker);
          } else if (pass == 2 && marker is StackMarker) {
            _paintStack(canvas, marker);
          }
        }
        canvas.restore();
      }
    }
  }

  /// 某一批在进场过程中的不透明度与上浮位移。
  ///
  /// 参数：[batch] 批索引（0 为最近一批）。
  /// 返回：`alpha` 为 0..1，`dy` 为起始下移量（绘制时 translate，归零即落位）。
  ({double alpha, double dy}) _entryForBatch(int batch) {
    final double delay = batch * AppMotionDuration.press.toDouble();
    final double local = ((entryElapsedMs - delay) / AppMotionDuration.fade)
        .clamp(0.0, 1.0);
    final double eased = Curves.easeOut.transform(local);
    return (alpha: eased, dy: (1 - eased) * kMarkerEntryRisePx);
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
    // 选中回弹只缩放视觉直径；命中半径仍按 42 / 44 计算，不随动画变小。
    final double diameter =
        (isSelected ? kSelectedMarkerDiameter : kSinglePointMarkerDiameter) *
        (isSelected ? selectionScale : 1);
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
    // 选中回弹只缩放视觉直径；命中半径仍按 42 / 44 计算，不随动画变小。
    final double diameter =
        (isSelected ? kSelectedMarkerDiameter : kSinglePointMarkerDiameter) *
        (isSelected ? selectionScale : 1);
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
  /// - [isSelected] 是否选中（画 halo + 阴影）。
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
      // 选中 halo（U-11）：约 64 外径的分类色光环。单靠放大 8px 在密集区域
      // 仍可能被同色邻居吞掉，halo 把选中项从整片 Pin 里拔出来。
      // 半径随回弹比例缩放，保证 halo 与 Pin 一起呼吸。
      final double haloRadius =
          radius * (kSelectedMarkerHaloDiameter / kSelectedMarkerDiameter);
      canvas.drawCircle(
        center,
        haloRadius,
        Paint()..color = color.withValues(alpha: 0.12),
      );
      canvas.drawCircle(
        center,
        haloRadius,
        Paint()
          ..color = color.withValues(alpha: 0.34)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      // 选中态阴影：进一步压出层次，避免 halo 边缘与底图路网糊在一起。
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
      canvas.drawCircle(
        center,
        radius,
        Paint()..color = Color(AppColors.surface),
      );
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
      _paintIcon(
        canvas,
        center,
        icon: icon,
        size: glyphSize,
        color: glyphColor,
      );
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
  void _paintCountBadge(
    Canvas canvas,
    Offset center,
    double radius,
    int count,
  ) {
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
    final RRect rrect = RRect.fromRectAndRadius(
      rect,
      const Radius.circular(9.5),
    );
    canvas.drawRRect(
      rrect,
      Paint()..color = const Color(AppColors.textPrimary),
    );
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
      oldDelegate.selectedListingId != selectedListingId ||
      oldDelegate.selectionScale != selectionScale ||
      oldDelegate.entryElapsedMs != entryElapsedMs ||
      oldDelegate.entryTotalMs != entryTotalMs ||
      !identical(oldDelegate.entryBatchByMarker, entryBatchByMarker);
}
