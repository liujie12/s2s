/// 丫圈首页 · 地图页（PRD §6.4.1 / §6.4.2）。
///
/// **地图渲染的两条分支**：
/// - 已同意隐私协议**且**构建期注入了高德 Key → 走高德 `AMapWidget`；
/// - 否则 → 走 [FallbackMapCanvas] 降级底图（PRD:1207）。
///
/// 降级不是「先凑合」—— 它是 PRD 要求的正式兜底路径，三种情况都会走到：
/// 未同意协议、未注入 Key、以及将来地图加载失败。真地图接入后两条分支并存，
/// 不会有任何一条被删掉。
///
/// **Pin 的归属**：两条分支都由 [MarkerLayer] 在 Dart 侧叠加绘制，不用高德的
/// Marker —— 理由见 `_buildAmap` 的注释（投影自持，说明文档 §2119）。
///
/// **布局遵循 §6.4.1 收起口径**：默认只有右上角三点入口 + 左上角摘要胶囊
/// （约 44px 竖向占用），筛选面板由它们唤起，选完即收。
library;

import 'dart:math' as math;

import 'package:amap_map/amap_map.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:x_amap_base/x_amap_base.dart';

import '../../core/cache/grid_id.dart';
import '../../core/network/api_error_code.dart';
import '../../core/network/api_exception.dart';
import '../../core/text/distance_label.dart';
import '../../design_tokens.dart';
import '../../domain/category_tree.dart';
import '../../domain/listing.dart';
import '../../domain/listing_category.dart';
// 色与图标已迁至 style 扩展（详细设计 §10.4.1）。
import '../../domain/listing_category_style.dart';
import '../../domain/listing_detail.dart';
import '../../nfr_constants.dart';
import '../../router/app_router.dart';
import '../../widgets/category_glyph.dart';
import '../city/city_selector_sheet.dart';
import '../detail/post_detail_provider.dart';
import '../discovery/condition_band.dart';
import '../discovery/discovery_filter.dart';
import '../discovery/discovery_providers.dart';
import '../discovery/discovery_query.dart';
import '../discovery/effective_filter_provider.dart';
import '../discovery/filter_panel.dart';
import '../discovery/map_dto.dart';
import '../discovery/search_conditions.dart';
import '../discovery/voice_search_sheet.dart';
import '../location/location_center.dart';
import '../location/location_guide.dart';
import '../location/location_permission.dart';
import '../perf/layer_switch_recorder.dart';
import '../perf/perf_panel.dart';
import '../privacy/privacy_consent.dart';
import '../publish/ai_entry_sheet.dart';
import 'amap_init_guard.dart';
import 'clustering/grid_cluster.dart';
import 'clustering/marker_builder.dart';
import 'fallback_map_canvas.dart';
import 'map_projection.dart';
import 'marker_disclosure.dart';
import 'marker_label_layout.dart';
import 'marker_layer.dart';
import 'overlap_list_sheet.dart';

/// 聚合网格边长（逻辑像素）。
///
/// 值转引 [NfrPerf.clusterGridSizePx]（`lib/nfr_constants.dart` 为 NFR 数字唯一真源）。
/// 该值原先只存在于本文件、PRD 无对应条目；2026-09-02 缺陷评审已补入 PRD §6.15，
/// 理由同下：60px 略大于单点 Marker 直径 34px —— 小于直径会让「聚不起来的两个点」
/// 在视觉上依然重叠，聚合等于没做；过大则相隔很远的点也被聚成一簇，
/// 用户点开发现它们分散在屏幕各处。
const double _kClusterGridSize = NfrPerf.clusterGridSizePx;

/// 初始缩放：一像素代表多少米。
///
/// 12 m/px 在 390 宽的屏上横向约覆盖 4.7km，与默认 5km 范围档基本吻合 ——
/// 默认视野与默认筛选范围对不上，用户会看到「明明筛了 5km 却只显示一小块」。
const double _kInitialMetersPerPixel = 12;

/// 缩放下限：一像素代表多少米（放到最近）。
///
/// 与 [`_kMaxMetersPerPixel`] 成对使用，且**两条分支必须用同一对值**：
/// 降级底图靠 Dart 自己 clamp，真地图靠 `MinMaxZoomPreference` 换算成 zoom 交给
/// 原生相机。只夹一边会让 Pin 与底图在边界处错位（状态说 1 m/px、底图却更近）。
const double _kMinMetersPerPixel = 1;

/// 缩放上限：一像素代表多少米（放到最远）。理由同上。
const double _kMaxMetersPerPixel = 200;

/// 赤道处每度纬度对应的米数（全城档「缩小视野」把 pin 外接框换算成米制尺寸用）。
///
/// 与 `map_projection.dart` 内部同值，此处为独立常量：投影层把它当实现细节私有，
/// 地图页不 import 其私有符号，故各自声明（地理常数，非阈值/TTL 类红线口径）。
const double _kMetersPerDegreeLat = 111320;

/// 触发投影比例重校的纬度变化（度）。
///
/// 高德实际比例与公式的系数随纬度近似按 1/cos² 变化，跨城市或长距离拖动后
/// 需要重校；0.05° ≈ 5.5km，日常城区内拖动不会触发。
const double _kRecalibrateLatDelta = 0.05;

/// 「回到当前位置」按钮的显隐阈值：相机中心偏离定位点超过**视口短边**的这个比例才出现。
///
/// 相机就在当前位置时按钮没有意义（点了也不动），还会让人以为定位没生效
/// （2026-10-27 用户反馈）。0.2 沿用 2026-10-18 的旧口径：小幅度拖动不算
/// 「离开」，避免按钮随每次手势闪烁。
const double _kRecenterShowDistanceRatio = 0.2;

class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key});

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> {
  /// 视口中心（GCJ-02）。拖动地图改的是它，不是 Marker 坐标。
  double _centerLat = kDefaultCenterLat;
  double _centerLng = kDefaultCenterLng;

  double _metersPerPixel = _kInitialMetersPerPixel;

  /// 请求视口 —— 与上面三个**渲染视口**字段刻意分开。
  ///
  /// `PinsQuery` 的 family 键含 `lng/lat/zoom`，而渲染视口在拖动中**每帧**都变。
  /// 若请求直接读渲染视口，一次拖动会发出上百个请求（每个都带 3s 读超时）：
  /// Marker 永远停在「正在加载」，且请求洪水会触发服务端限流 → 表现为「加载
  /// 很慢」并最终「加载失败」。
  ///
  /// 渲染视口**不能**改成只更新一次：Pin 是 Flutter 覆盖层、投影自持
  /// （见 [_buildAmap] 注释），不逐帧重投影拖动时会明显拖影。
  /// 故两个诉求各留一条路：渲染每帧更新，请求只在手势结束那一刻同步。
  double _fetchLat = kDefaultCenterLat;
  double _fetchLng = kDefaultCenterLng;
  double _fetchMetersPerPixel = _kInitialMetersPerPixel;

  /// 缩放手势开始时的基准，用于把相对缩放比换算成绝对值。
  double _scaleStartMetersPerPixel = _kInitialMetersPerPixel;

  /// 当前选中的帖子**本地标识**（`String`，与 Marker 层同口径）。
  ///
  /// 类型刻意跟 [SinglePointMarker.listingId] 保持一致而不用 `int`：选中态是由
  /// 点击 Marker 产生的，而 Marker 的 id 来自 `ClusterPoint.id`（聚合层只用
  /// 基础类型，详细设计 §10.4.3）。若这里改 `int`，每次点击都要解析一次字符串，
  /// 且解析失败时没有合理的退路。跨到域模型时用 `Listing.id.toString()` 对齐。
  String? _selectedListingId;

  /// 高德地图控制器。仅真地图分支有值（`onMapCreated` 回调里赋值），
  /// 用于程序化改视角（点聚合圈放大、回到当前位置）。
  AMapController? _amapController;

  /// 是否已取得过有效定位（首屏骨架屏判定）。
  bool _located = false;

  /// 连续取点失败次数（§6.8「≥ [NfrLocation.locateFailThreshold] 次 → C 态降级」）。
  int _locateFailCount = 0;

  /// AI FAB 的左上角位置（相对地图 Stack）。null = 默认右下角。
  ///
  /// 只由「遮挡物（筛选面板 / 详情卡）自动抬升 / 收起还原」写入，**不接受用户拖动**
  /// （2026-11-02 真机反馈：拖到顶部后停在状态栏下且不会自动归位，遂取消拖动）。
  Offset? _aiFabPosition;

  /// FAB 与地图 Stack 的 key：避让时用两者换算当前位置。
  final GlobalKey _aiFabKey = GlobalKey();
  final GlobalKey _mapStackKey = GlobalKey();

  /// 底部遮挡物 key：筛选面板 / 详情信息卡。
  ///
  /// 两者弹出时测量其顶边，用于把 FAB 自动抬到遮挡物上方。
  final GlobalKey _filterPanelKey = GlobalKey();
  final GlobalKey _listingCardKey = GlobalKey();

  /// 是否已排过「FAB 避让底部遮挡物」的帧后校正（防重复调度）。
  bool _fabAvoidScheduled = false;

  @override
  void initState() {
    super.initState();
    // 视口中心从共享参考中心初始化（默认杭州；定位成功/手动选城市会改写）。
    final center = ref.read(locationCenterProvider);
    _centerLat = center.lat;
    _centerLng = center.lng;
    // 请求视口同源初始化：若只同步渲染视口，首帧会按「字段默认值（杭州）」发一次
    // 请求，而参考中心若已被手动选城市改过，这次请求就是白发的。
    _fetchLat = center.lat;
    _fetchLng = center.lng;
    // ⚠ 参考中心的监听【不能】注册在这里：Riverpod 的 ref.listen 在 initState 中
    // 不生效（debug 下断言报错，release 下断言被剥离 → 静默失效）。注册点见 build()。
    // 2026-10-08 实测教训：[132] 首版写在此处，表现为「取点成功（171 个定位点）但
    // 相机永不移动、蓝点落在视口外」。
  }

  @override
  Widget build(BuildContext context) {
    // 参考中心变化（定位成功取点 / 手动选城市）→ 同步视口 + 推给原生相机。
    // 必须注册在 build（initState 中 ref.listen 无效，见 initState 处注释）。
    // 用户拖动只改本地 _centerLat/_centerLng、不改 Provider，故不构成回环。
    ref.listen(locationCenterProvider, (previous, next) {
      if (next.lat == _centerLat && next.lng == _centerLng) return;
      setState(() {
        _centerLat = next.lat;
        _centerLng = next.lng;
      });
      _pushCameraToAmap();
      // 同时同步请求视口：不能只依赖 onCameraMoveEnd —— 定位居中是最核心的
      // 路径，若插件在该次程序化移动后不回调，请求会停在默认中心。
      // 与后续 onCameraMoveEnd 重复同步无副作用：`PinsQuery` 值相等 → 同键 → 不发请求。
      _syncFetchViewport();
    });
    // 生效条件里的地点锚点变化 → 把相机移过去（文本回显由条件带自己读门面）。
    // 与 locationCenter 监听分开：搜索锚点是**一次性**的，不能写回共享参考中心，
    // 否则撤销搜索后地图仍停在被搜索出来的地名上。
    ref.listen(
      effectiveFilterProvider.select(
        (e) => (e.anchorLat, e.anchorLng, e.radiusMeters),
      ),
      (previous, next) {
        final double? lat = next.$1;
        final double? lng = next.$2;
        if (lat == null || lng == null) return;
        if (lat == _centerLat && lng == _centerLng) return;
        // 地址/小区筛选命中 → 相机直接跳到目标区域（2026-10-25 用户裁定）。
        // 有半径档时顺带把直径装进短边，落到目标区域就能看全筛选范围；
        // 无半径档则保持当前缩放（不擅自改变用户视野尺度）。
        final int? radiusMeters = next.$3;
        setState(() {
          _centerLat = lat;
          _centerLng = lng;
          if (radiusMeters != null) {
            final size = MediaQuery.sizeOf(context);
            final double shortSide = math.min(
              size.width,
              size.height - kToolbarHeight - MediaQuery.paddingOf(context).top,
            );
            if (shortSide > 0) {
              _metersPerPixel = (2 * radiusMeters / shortSide).clamp(
                _kMinMetersPerPixel,
                _kMaxMetersPerPixel,
              );
            }
          }
        });
        _pushCameraToAmap();
        _syncFetchViewport();
      },
    );
    final consent = ref.watch(privacyConsentProvider);
    // 探索数据源：真后端 `/map/pins`（[126] 前端段切入；此前读的是本地 mock 样例，
    // 而详情页读真后端 —— 两者 ID 空间不通，正是「详情看不了」的根因）。
    // 五要素随筛选态与视口变化；`PinsQuery` 实现值相等，故同一组合只发一次。
    // 当前生效条件：唯一来源是投影，页面不再自己逐槽位回落。
    final effective = ref.watch(effectiveFilterProvider);
    // 用户是否逐个点选了叶子：决定中景档是否关闭二级聚合（计划 KD5）。
    final explicitCategory = ref.watch(explicitCategorySelectionProvider);
    final double queryLat = effective.anchorLat ?? _fetchLat;
    final double queryLng = effective.anchorLng ?? _fetchLng;
    final pinsQuery = PinsQuery(
      leafCategoryIds: effective.leafCategoryIds,
      postTypes: postTypesFor(effective.supplyDemand),
      radius: toApiRadius(effective.radius),
      gridId: gridIdOf(queryLng, queryLat),
      // 分类树版本号取本地常量真源（随包发布，与服务端不一致时契约只回 stale 标记、
      // 不报错，故落后是降级而非故障）。
      categoryVersion: categoryTreeVersion,
      // lng/lat/zoom 取**请求视口**而非渲染视口，见 `_fetchLat` 的注释。
      lng: queryLng,
      lat: queryLat,
      zoom: MapProjection.zoomForMetersPerPixel(queryLat, _fetchMetersPerPixel),
      // 契约的价格参数是 double；本地筛选用 int 元。
      priceMin: effective.priceMin?.toDouble(),
      priceMax: effective.priceMax?.toDouble(),
      // 口语地址命中的小区：等值过滤「只看这个小区」，与价格/半径叠加。
      communityId: effective.communityId,
    );
    final pinsAsync = ref.watch(pinsProvider(pinsQuery));

    // 定位引导页（PRD §6.4.4 A/B 态）：隐私已同意、未跳过、且权限为 A/B 时，
    // 全屏引导页取代地图。C 态（已授权但取点失败）不出引导页，走 §6.8 兜底。
    final phase = ref.watch(locationPermissionProvider);
    final guideDismissed = ref.watch(locationGuideDismissedProvider);
    if (consent == PrivacyConsentStatus.agreed &&
        !guideDismissed &&
        (phase == LocationPermissionPhase.neverGranted ||
            phase == LocationPermissionPhase.revoked)) {
      return const LocationGuide();
    }

    final double safeTop = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: Color(AppColors.background),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final projection = MapProjection(
            centerLat: _centerLat,
            centerLng: _centerLng,
            metersPerPixel: _metersPerPixel,
            viewportSize: (
              width: constraints.maxWidth,
              height: constraints.maxHeight,
            ),
          );
          // 数据态：加载中/失败时 pinList/clusterList 为空，底图照常渲染（不阻塞），
          // 状态另行以角标提示（见下方 _PinsStatusChip）。
          final merged = pinsAsync.asData?.value;
          final bool clusterMode = merged?.mode == 'cluster';
          final rawPins = merged?.pins ?? const <MapPinDto>[];
          // 搜索圈内精裁（R10）：服务端按网格档位扩圈，边缘会多出圈外点；
          // 客户端按**真实米数**再过一遍，保证「圈内只显示圈内」。
          final int? searchRadiusMeters = effective.radiusMeters;
          final double circleLat = effective.anchorLat ?? queryLat;
          final double circleLng = effective.anchorLng ?? queryLng;
          final bool cropByCircle =
              searchRadiusMeters != null &&
              effective.radius != SearchRadius.city;
          final pinList = cropByCircle
              ? rawPins
                    .where(
                      (pin) =>
                          _distanceMeters(
                            circleLat,
                            circleLng,
                            pin.lat,
                            pin.lng,
                          ) <=
                          searchRadiusMeters,
                    )
                    .toList()
              : rawPins;
          final clusterList = merged?.clusters ?? const <MapClusterDto>[];
          // pins/簇派生量按**引用**记忆化，避免随每一帧重算（见 [_PinsDerived]）。
          final derived = _derivedFor(pinList, clusterList);
          // Marker 走「拖动中降级渲染」：能复用就只平移，超出余量才精算。
          // 名称披露口径随装配一起算：档位看渲染视野，抑制看生效筛选（R1 / R8）。
          final frame = _markerLayerFrame(
            pinList,
            clusterList,
            clusterMode,
            projection,
            derived,
            explicitLeafSelection: explicitCategory.explicitLeaf,
            suppressLabels: suppressMarkerLabelsFor(
              effective.leafCategoryIds.length,
            ),
          );
          final markers = frame.markers;
          final labels = frame.labels;
          // 图层切换耗时（[140]）：必须在 markers 算好之后调用 —— 渲染段的起点
          // 是「新分类的 Pin 已排好、这一帧即将绘制」。
          _measureLayerSwitchRender(pinsAsync);
          final supplyDemandById = derived.supplyDemandById;
          // G-138-1：有 pin 却全部投影在视口外 → 提示「视野外还有 N 条」。
          // 用「pinList 非空 + 无可见 marker」而非「total > 0」：mode=cluster 时
          // 服务端回 clusters[]、pinList 为空，簇由服务端按当前视野预聚合，本就在
          // 屏内，不存在「屏外有点」的情况，不该弹这条提示。
          final int pinsTotal = pinsAsync.asData?.value.total ?? 0;
          // 判据须带上本帧平移量：Marker 坐标属于「精算视口」（比屏每边大一圈余量），
          // 不补平移会把余量里那些**屏外**的点误判成可见，使该出的角标不出。
          final bool hasVisibleMarker = markers.any(
            (m) =>
                m.x + frame.offset.dx >= 0 &&
                m.x + frame.offset.dx <= constraints.maxWidth &&
                m.y + frame.offset.dy >= 0 &&
                m.y + frame.offset.dy <= constraints.maxHeight,
          );
          final bool allOffScreen =
              pinsAsync.asData != null &&
              pinList.isNotEmpty &&
              !hasVisibleMarker;

          final bool panelExpanded = ref.watch(filterPanelExpandedProvider);
          // 真地图前提：已同意 + 声明已写入 + 构建期注入了 Key（见 amap_init_guard 头注）。
          // 提到 build 层是因为它还决定「是否出定位骨架屏」：降级底图不构建
          // AMapWidget，就没有原生定位回调，骨架屏一旦显示会永远不消失。
          final bool useRealMap =
              AMapInitGuard.canRenderMap(consent) &&
              AMapInitGuard.ensureSdkInitialized(context);
          // 定位按钮只在相机确实离开当前位置时出现：相机就在定位点时它点了也不会动，
          // 反而让人误以为「定位没生效」（2026-10-27 用户反馈）。
          final LocationFix? fix = ref.watch(locationFixProvider);
          final double viewportShortSideMeters =
              math.min(constraints.maxWidth, constraints.maxHeight) *
              _metersPerPixel;
          final bool showRecenter =
              fix != null &&
              _distanceMeters(_centerLat, _centerLng, fix.lat, fix.lng) >
                  viewportShortSideMeters * _kRecenterShowDistanceRatio;
          // 筛选面板展开 / 详情卡弹出时排一次帧后避让，把 FAB 抬到遮挡物上方
          //（入口保持可见）；遮挡物收起后回默认右下角。
          if (panelExpanded ||
              _selectedListingId != null ||
              _aiFabPosition != null) {
            _avoidAiFab();
          }

          return Stack(
            key: _mapStackKey,
            children: [
              _buildMapBody(
                consent,
                useRealMap,
                projection,
                markers,
                labels,
                supplyDemandById,
                frame.offset,
                frame.layerSize,
              ),
              // 定位前骨架屏（PRD §6.7 `:1305`）：已授权但尚未取到点 → 遮罩 + 提示。
              // 必须排在收起遮罩**之前**（即更靠下）：骨架屏底色是 ColoredBox，
              // 命中测试为 opaque，放到遮罩上面会把面板外地图的点击全部吃掉，
              // 表现为「点地图收不起筛选面板」。
              if (useRealMap &&
                  phase == LocationPermissionPhase.granted &&
                  !_located &&
                  _locateFailCount < NfrLocation.locateFailThreshold)
                const Positioned.fill(child: _LocatingSkeleton()),
              // 面板展开时：点击面板外的地图即收起面板。遮罩吃掉这次点击，
              // 避免落到 Pin 上弹详情；条件每次改动已写入 Provider，
              // 收起后面板外自然按最新条件展示结果。
              if (panelExpanded)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () =>
                        ref.read(filterPanelExpandedProvider.notifier).close(),
                  ),
                ),
              // C 态降级提示（PRD §6.8 / §6.4.4 C）：连续取点失败 ≥ 阈值 →
              // 保持默认中心 + 顶部提示 + 手动选城市（不出引导页）。
              if (_locateFailCount >= NfrLocation.locateFailThreshold)
                Positioned(
                  left: AppSpacing.md,
                  right: AppSpacing.md,
                  bottom: AppSpacing.md,
                  child: _LocateFailedBanner(onManualCity: _showManualCity),
                ),
              // 顶部固定搜索栏 + 动态 chip 栏 + 其下的数据态角标。
              Positioned(
                left: AppSpacing.lg,
                right: AppSpacing.lg,
                top: safeTop + AppSpacing.sm,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ConditionBand(
                      onFilter: () =>
                          ref.read(filterPanelExpandedProvider.notifier).open(),
                      // 右侧浮钮列宽 50dp + 右侧留白，chip 行视口扣掉这段，避免被盖住。
                      trailingInset: 72,
                      onVoice: () => showVoiceSearchSheet(
                        context,
                        anchorLat: _centerLat,
                        anchorLng: _centerLng,
                      ),
                      // 坐标必须给：后端据它逆地理解析城市 adcode，再按城市约束小区
                      // 检索。GPS 未就绪时回退到当前视野中心，否则会变成全国检索，
                      // 把「北城新徽苑」匹到香港的同名「新辉苑」（2026-10-25 真机实测）。
                      onSubmit: (text) {
                        final fix = ref.read(locationFixProvider);
                        ref
                            .read(searchConditionsProvider.notifier)
                            .submit(
                              text: text,
                              currentLat: fix?.lat ?? _centerLat,
                              currentLng: fix?.lng ?? _centerLng,
                            );
                      },
                      // 重试是同一次搜索的修正：复用交互标识，日志才能成对检索。
                      onRetry: () => ref
                          .read(searchConditionsProvider.notifier)
                          .submit(
                            text: ref.read(searchConditionsProvider).queryText,
                            retry: true,
                          ),
                    ),
                    // 探索数据态（[126]）：加载中/失败必须可见 —— 否则「附近没有信息」
                    // 与「数据没回来」在用户眼里完全同形，而两者的处置方式相反。
                    if (pinsAsync.isLoading || pinsAsync.hasError) ...[
                      const SizedBox(height: AppSpacing.sm),
                      _PinsStatusChip(
                        text: pinsAsync.hasError ? '加载失败 · 点击重试' : '正在加载附近信息…',
                        onTap: pinsAsync.hasError
                            ? () => ref.invalidate(pinsProvider(pinsQuery))
                            : null,
                      ),
                    ] else if (allOffScreen) ...[
                      const SizedBox(height: AppSpacing.sm),
                      _PinsStatusChip(
                        text: '视野外还有 $pinsTotal 条，缩小地图查看',
                        onTap: () => _zoomOutToShowAll(
                          viewportWidth: constraints.maxWidth,
                          viewportHeight: constraints.maxHeight,
                          pins: pinList,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              // 右侧浮钮列：列表/地图切换 + 定位（仅在相机离开当前位置时出现）。
              Positioned(
                right: AppSpacing.lg,
                top: safeTop + AppSpacing.sm + 48 + AppSpacing.sm,
                child: Column(
                  children: [
                    const _ListViewEntryButton(),
                    if (showRecenter) ...[
                      const SizedBox(height: AppSpacing.sm),
                      _RecenterButton(onTap: _recenterToCurrentLocation),
                    ],
                  ],
                ),
              ),
              // 图例：实心=资源、空心=需求（与 Pin / 卡片圆标同规则）。
              if (pinsAsync.hasValue &&
                  _locateFailCount < NfrLocation.locateFailThreshold &&
                  _selectedListingId == null &&
                  !panelExpanded)
                Positioned(
                  left: AppSpacing.md,
                  bottom: 52,
                  child: const _MapLegend(),
                ),
              // 当前命中数：左下角常驻，信息卡/面板/定位失败态让位。
              if (pinsAsync.hasValue &&
                  _locateFailCount < NfrLocation.locateFailThreshold &&
                  _selectedListingId == null &&
                  !panelExpanded)
                Positioned(
                  left: AppSpacing.md,
                  bottom: AppSpacing.md,
                  child: _PinsCountBadge(count: pinsTotal),
                ),
              if (panelExpanded)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  // 只有地图页把分类切换计为图层切换耗时（[140]）：列表页复用同一
                  // 控件但没有 Pin 渲染终点，量不出这条链路（见 FilterPanel 的注释）。
                  child: FilterPanel(
                    key: _filterPanelKey,
                    measureLayerSwitch: true,
                    // 选好位置后收回面板，让用户立刻看到新圆心与半径圈。
                    onAnchorApplied: () =>
                        ref.read(filterPanelExpandedProvider.notifier).close(),
                  ),
                ),
              if (_selectedListingId != null)
                Positioned(
                  left: AppSpacing.md,
                  right: AppSpacing.md,
                  bottom: AppSpacing.md,
                  // 详情异步到达后卡片高度会变（加载态 → 数据态多一行「查看详情」），
                  // 高度一变就重新测量：否则 FAB 只按加载态高度避让，卡片长高后会再次被压住。
                  child: NotificationListener<SizeChangedLayoutNotification>(
                    onNotification: (_) {
                      _avoidAiFab();
                      return true;
                    },
                    child: SizeChangedLayoutNotifier(
                      child: _ListingInfoCard(
                        key: _listingCardKey,
                        // 选中态存的是 Marker 层的 String 标识（§10.4.3），
                        // 拉详情要 int —— 解析收敛在此一处（与 detail 路由同一口径）。
                        listingId: int.tryParse(_selectedListingId!) ?? -1,
                        // 距离基准＝用户真实位置（2026-10-29 用户反馈：原来按视口中心算，
                        // 拖地图后距离会跟着变，且与「离我多远」无关）。
                        // 未授权定位/暂无定位结果时才退回视口中心，保证卡片仍能用。
                        centerLat: fix?.lat ?? _centerLat,
                        centerLng: fix?.lng ?? _centerLng,
                        onClose: () =>
                            setState(() => _selectedListingId = null),
                      ),
                    ),
                  ),
                ),
              // POC-B 性能面板（PRD §6.10.1）。放右下而非顶部：顶部已被筛选
              // 入口占据，且压测时要频繁点它，靠近拇指自然位置。
              // 筛选面板展开时隐藏：它固定在右下，会盖住面板底部的「查看结果」。
              // release 包不渲染：这是调试观测入口，不应暴露给用户（2026-11-28
              // 真机验收发现正式包右下角出现「P95 xx ms」胶囊）。
              if (!panelExpanded && !kReleaseMode)
                const Positioned(
                  right: AppSpacing.md,
                  bottom: AppSpacing.md,
                  child: PerfPanel(),
                ),
              // 「AI 帮我发」FAB（PRD §6.13 T6-①）：悬浮于首页右下，唤起入口弹层。
              // 筛选面板展开时自动抬到面板上方，关闭后还原（不隐藏，入口始终可见）。
              _buildAiFab(),
            ],
          );
        },
      ),
    );
  }

  /// 构建「AI 帮我发」FAB（位置由自动避让决定，不支持拖动）。
  ///
  /// 默认右下角；筛选面板展开或详情信息卡弹出时由 [_avoidAiFab] 抬到遮挡物上方，
  /// 遮挡物收起后自动回默认位。
  ///
  /// 返回：定位好的 FAB 控件。
  Widget _buildAiFab() {
    final position = _aiFabPosition;
    final fab = AiPublishFab(
      key: _aiFabKey,
      onTap: () => startAiPublish(context, ref),
    );
    if (position == null) {
      return Positioned(
        right: AppSpacing.md,
        bottom: AppSpacing.md + 56,
        child: fab,
      );
    }
    return Positioned(left: position.dx, top: position.dy, child: fab);
  }

  /// 让 FAB 避让底部遮挡物（筛选面板 / 详情信息卡），没有遮挡物时回默认右下角。
  ///
  /// 遮挡物高度随内容变化（标题换行、副标题长短），必须帧后测量其顶边，
  /// 不能写死偏移；两者同时存在时取更靠上（更高）的那个顶边。
  ///
  /// 参数：无。
  /// 返回：void（实际移动在帧后回调里完成）。
  void _avoidAiFab() {
    if (_fabAvoidScheduled) return;
    _fabAvoidScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fabAvoidScheduled = false;
      if (!mounted) return;
      final fabBox = _aiFabKey.currentContext?.findRenderObject() as RenderBox?;
      final stackBox =
          _mapStackKey.currentContext?.findRenderObject() as RenderBox?;
      if (fabBox == null || stackBox == null) return;

      final double? obstacleTop = _bottomObstacleTop(stackBox);
      if (obstacleTop == null) {
        // 遮挡物已收起 → 回默认右下角；已在默认位则不动，避免无谓重建。
        if (_aiFabPosition != null) setState(() => _aiFabPosition = null);
        return;
      }

      final fabTopLeft = fabBox.localToGlobal(Offset.zero, ancestor: stackBox);
      final gap = AppSpacing.md.toDouble();
      // 已经在遮挡物上方（含安全间距）就不动，避免每帧抖动。
      if (fabTopLeft.dy + fabBox.size.height + gap <= obstacleTop) return;
      final nextTop = math.max(0.0, obstacleTop - fabBox.size.height - gap);
      if ((fabTopLeft.dy - nextTop).abs() < 0.5) return;
      setState(() => _aiFabPosition = Offset(fabTopLeft.dx, nextTop));
    });
  }

  /// 量出底部遮挡物的顶边（相对地图 Stack）。
  ///
  /// 参数：
  /// - [stackBox]：地图 Stack 的渲染盒，用于统一坐标系。
  ///
  /// 返回：遮挡物顶边 y（逻辑像素）；当前没有遮挡物时为 null。
  double? _bottomObstacleTop(RenderBox stackBox) {
    double? top;
    for (final key in <GlobalKey>[_filterPanelKey, _listingCardKey]) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      final double y = box.localToGlobal(Offset.zero, ancestor: stackBox).dy;
      if (top == null || y < top) top = y;
    }
    return top;
  }

  /// 地图主体：按合规守卫结果二选一。
  ///
  /// 参数：
  /// - [consent]：隐私协议状态（决定能否初始化高德原生 SDK）；
  /// - [useRealMap]：是否渲染真地图（由 build 层的同一判据给出，避免两处漂移）；
  /// - [projection]：屏幕视口投影（底图用）；
  /// - [markers]：本帧要画的 Marker（坐标属于精算视口，见 [_markerLayerFrame]）；
  /// - [labels]：本帧的类目名标签（装配期布局结果，坐标同 [markers]）；
  /// - [supplyDemandById]：Marker 供需查表；
  /// - [markerOffset]：Marker 坐标 → 屏幕坐标的平移量；
  /// - [markerLayerSize]：Marker 坐标系画布尺寸（= 精算视口尺寸）。
  ///
  /// 不再绘制搜索圈（2026-10-25 用户裁定）：半径只用于**过滤** Pin，
  /// 圈形遮罩会额外压暗地图、干扰看图。
  Widget _buildMapBody(
    PrivacyConsentStatus consent,
    bool useRealMap,
    MapProjection projection,
    List<MapMarker> markers,
    List<MarkerLabelPlacement> labels,
    Map<String, SupplyDemand> supplyDemandById,
    Offset markerOffset,
    Size markerLayerSize,
  ) {
    // 🔴 上架驳回点：构建 AMapWidget 即触发高德原生 SDK 初始化。
    // 未同意隐私协议时走到这一步就是违规，判据见 amap_init_guard.dart 文件头。
    //
    // 这里补写一次同意声明：守卫的 _consentApplied 是进程内静态量，冷启动归零，
    // 而 applyConsent 此前只在协议门点「同意」那一刻被调用 —— 结果「本次会话点过同意」
    // 能渲染真地图，「上次会话已同意、这次冷启动直接进首页」却永远拿不到真地图。
    // applyConsent 自身对非 agreed 直接返回且幂等（_consentApplied 短路），
    // 故在此重复调用无副作用，也不会让未同意的用户碰到 updatePrivacyAgree。
    AMapInitGuard.applyConsent(consent);

    // 真地图需要三件事同时成立：已同意 + 声明已写入 SDK + 构建期注入了 Key，
    // 判据已在 build 层算好（它还要决定是否出定位骨架屏，见 `useRealMap` 的定义）。
    // 缺 Key 时构建 `AMapWidget` 是**白屏**，而白屏与「声明没写」在真机上完全同形
    // （见 amap_init_guard.dart 文件头），退回降级底图能让故障可读。
    return Stack(
      fit: StackFit.expand,
      children: [
        if (useRealMap)
          _buildAmap()
        else
          // 手动手势只挂在降级底图上：降级底图没有原生相机，拖动/缩放得由 Dart
          // 自己换算。真地图由高德原生接管手势，再套这层会让 Flutter 先截获手势，
          // 与原生相机互相打架（表现为拖动一顿一顿、缩放回弹）。
          GestureDetector(
            onScaleStart: (_) => _scaleStartMetersPerPixel = _metersPerPixel,
            onScaleUpdate: (details) => _onScaleUpdate(details, projection),
            // 降级底图没有原生相机，长按取点由本层把像素换算成经纬度。
            onLongPressStart: (details) {
              final point = projection.toLatLng(
                details.localPosition.dx,
                details.localPosition.dy,
              );
              showVoiceSearchSheet(
                context,
                anchorLat: point.lat,
                anchorLng: point.lng,
              );
            },
            // 降级底图没有原生相机，故没有 onCameraMoveEnd；若不同步，这条路
            // 仍会退化成「每帧一个请求」的老问题。
            onScaleEnd: (_) => _syncFetchViewport(),
            child: FallbackMapCanvas(
              projection: projection,
              // 两种降级原因的文案分开：已同意却只看到「示意底图」时，
              // 排查者会去怀疑隐私门，而真实原因是没注入 Key。
              notice: consent == PrivacyConsentStatus.agreed
                  ? '高德地图 Key 未配置，当前为示意底图'
                  : '示意底图 · 位置为相对分布，不代表真实地理位置',
            ),
          ),
        // 拖动中降级渲染（见 [_markerLayerFrame]）：
        // - 精算层坐标原点在「屏左上角 − margin」，故整体按 [markerOffset] 平移；
        // - 尺寸须用 [markerLayerSize]（比屏每边大一圈余量）。若留成 Stack 的紧约束，
        //   会被夹回屏大小，余量里的 Pin 直接被裁掉 —— 表现为拖动时屏边缺 Pin；
        // - 超出屏幕的部分由 Stack 默认的 `Clip.hardEdge` 裁掉，无需另加 ClipRect。
        //
        // `RepaintBoundary` **必须夹在 Transform 之内**：这样拖动中只有 Transform 变化时
        // 子树不重画（一次性探针实测 30 帧只画 1 次、每帧 6.76→0.89ms；
        // 探针已删、结论见说明文档），挪到 Transform 之外这层优化立刻失效。
        Positioned(
          left: 0,
          top: 0,
          width: markerLayerSize.width,
          height: markerLayerSize.height,
          child: Transform.translate(
            offset: markerOffset,
            child: RepaintBoundary(
              child: MarkerLayer(
                markers: markers,
                labels: labels,
                supplyDemandById: supplyDemandById,
                selectedListingId: _selectedListingId,
                onTapMarker: _onTapMarker,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 高德原生地图（Key 已注入且已同意时）。
  ///
  /// **Pin 不交给高德的 Marker**：说明文档 §2119 已定「投影自持、不等异步
  /// `toScreenLocation`」—— 聚合要在每帧布局时同步出坐标，而那个转换走
  /// platform channel，异步返回会让 Pin 晚一帧、拖动时明显拖影。故本方法只管两件事：
  /// ① 把 Dart 侧状态换算成初始相机；② 由 [_onCameraMove] 把相机变化同步回状态，
  /// 供 [MarkerLayer] 复用同一套投影。
  ///
  /// 返回：[Widget] 高德地图控件。
  Widget _buildAmap() {
    // 只有已授权才启用定位（蓝点 + 取点回调）。A/B 态被引导页取代、手动选城市
    // 跳过时权限仍非 granted，此时不启蓝点也不听取点回调，避免无权限时白等。
    final locationGranted =
        ref.watch(locationPermissionProvider) ==
        LocationPermissionPhase.granted;

    return AMapWidget(
      // 只在创建平台视图时生效（插件的 `didUpdateWidget` 只更 options，不重设相机），
      // 故这里传当前状态不会与 onCameraMove 形成「回调 → 重建 → 再设相机」的回环。
      initialCameraPosition: CameraPosition(
        target: LatLng(_centerLat, _centerLng),
        zoom: MapProjection.zoomForMetersPerPixel(_centerLat, _metersPerPixel),
      ),
      // 与降级底图共用同一对缩放上下限，避免两条分支能到的范围不一致。
      minMaxZoomPreference: MinMaxZoomPreference(
        MapProjection.zoomForMetersPerPixel(_centerLat, _kMaxMetersPerPixel),
        MapProjection.zoomForMetersPerPixel(_centerLat, _kMinMetersPerPixel),
      ),
      // 位置蓝点（PRD §6.4.1「位置 Marker 🟢（自己）」）：交给高德原生绘制，
      // 不在 Dart 侧自绘 —— 自绘蓝点要跟相机每帧换算坐标，与 Marker 投影同一套
      // 异步 toScreenLocation 问题。
      myLocationStyleOptions: MyLocationStyleOptions(locationGranted),
      onLocationChanged: locationGranted ? _onLocationChanged : null,
      onMapCreated: (controller) {
        _amapController = controller;
        // 初始相机由原生侧在创建时应用，其 onCameraMove 早于 Dart 订阅，拿不到
        // 真实 zoom；不回读会让投影尺度与底图不一致（见 [_syncCameraFromNative]）。
        _syncCameraFromNative();
      },
      onCameraMove: _onCameraMove,
      // 长按地图任意点 → 以该点为空间锚点唤起语音搜索（R1「按压点即空间锚点」）。
      onLongPress: (latLng) => showVoiceSearchSheet(
        context,
        anchorLat: latLng.latitude,
        anchorLng: latLng.longitude,
      ),
      // 手势结束才同步请求视口 → 一次拖动只发一次请求。
      // 用插件原生回调而非自写 debounce 计时器：不引入「多久算停」的魔法时长。
      onCameraMoveEnd: _onCameraMoveEnd,
      // 自持投影只支持「正北 + 俯视」：Pin 坐标按经纬度线性换算，不含 bearing/tilt。
      // 放开旋转/倾斜手势后，底图会转/倾斜而 Pin 不跟，表现为拖动后点位整体漂移。
      rotateGesturesEnabled: false,
      tiltGesturesEnabled: false,
      // 罗盘默认在左上角，会与筛选摘要胶囊叠在一起，故关掉。
      compassEnabled: false,
      // 比例尺交给高德自己画：降级底图那条自绘比例尺属 FallbackMapCanvas，
      // 这条分支不走那个控件，不显式开启就没有比例尺。
      scaleEnabled: true,
    );
  }

  /// 高德定位取点回调（`onLocationChanged`）。
  ///
  /// 三件事：
  /// 1. 无效定位 → 失败计数 +1，达到 [NfrLocation.locateFailThreshold] 进入 C 态
  ///    （§6.8：保持默认中心 + 顶部提示 + 手动选城市，不出引导页）；
  /// 2. 有效定位 → 写 `location_granted_once` 标记 + 移动共享参考中心
  ///    （经 [locationCenterProvider]，由 build() 中的 ref.listen 同步视口）；
  /// 3. 成功后清空失败计数。
  ///
  /// 有效性由 [isUsableLocationFix] 判定 —— **不用插件 `amap_map` 的
  /// `isLocationValid`**：后者只判「范围内 + accuracy ≥ 0」，会把定位不可用时回传的
  /// `(0, 0)` 当成有效定位（后果详见该函数注释）。
  ///
  /// 参数：
  /// - [location]：高德回传的定位信息。
  void _onLocationChanged(AMapLocation location) {
    if (!isUsableLocationFix(
      lat: location.latLng.latitude,
      lng: location.latLng.longitude,
      accuracy: location.accuracy,
    )) {
      _locateFailCount++;
      if (_locateFailCount >= NfrLocation.locateFailThreshold) {
        setState(() => _located = false);
      }
      return;
    }
    // 记录本次会话「最优定位点」：发布取点用它（首点常是粗定位）。
    // 不写共享中心 —— 那会触发相机跟随，违背「仅首点居中一次」。
    ref
        .read(locationFixProvider.notifier)
        .update(
          lat: location.latLng.latitude,
          lng: location.latLng.longitude,
          accuracy: location.accuracy,
        );
    // 只有首个有效点写入参考中心（口径：2026-10-08 裁定「仅首点居中一次」）。
    // 若每个点都写，参考中心会以 5–8s 的节奏变化，经 build() 中的 ref.listen 把
    // 用户拖动后的视角反复拽回定位点。代价是数据层中心冻结在首点上 —— 可接受，
    // 因为首点已足以判定「用户所在城市/商圈」，后续精度提升对 5km 筛选无实质影响。
    final isFirstFix = !_located;
    setState(() {
      _locateFailCount = 0;
      _located = true;
    });
    ref.read(locationPermissionProvider.notifier).markGrantedOnce();
    if (isFirstFix) {
      ref
          .read(locationCenterProvider.notifier)
          .moveTo(location.latLng.latitude, location.latLng.longitude);
    }
  }

  /// C 态「手动选城市」出口：弹出城市选择，选中后移动参考中心。
  ///
  /// 返回：选择完成（取消则无操作）。
  Future<void> _showManualCity() async {
    final city = await showCitySelectorSheet(context);
    if (city == null) return;
    ref.read(locationCenterProvider.notifier).moveTo(city.lat, city.lng);
  }

  /// 相机变化 → 同步回 Dart 侧状态。
  ///
  /// 不在此处回推相机（那会与回调形成回环）：只有「点聚合圈放大」这类程序化改视角
  /// 的场景需要推，见 [_pushCameraToAmap]。
  ///
  /// 参数：
  /// - [camera]：高德回传的相机位置。
  void _onCameraMove(CameraPosition camera) {
    setState(() {
      _centerLat = camera.target.latitude;
      _centerLng = camera.target.longitude;
      // 上下限交给 `MinMaxZoomPreference`（原生相机越不出那个范围），这里不再夹取：
      // 两侧各夹一次，边界处会出现「状态已到边界、底图还能再走」的错位。
      //
      // 乘 [_amapScaleFactor]：高德实际渲染比例与 Web 墨卡托公式存在恒定偏差
      // （真机实测 1.36–1.39，随纬度约等于 1/cos²），偏差由启动时
      // [_calibrateAmapScale] 用原生投影实测得出，不写死常数。
      _metersPerPixel =
          MapProjection.metersPerPixelForZoom(_centerLat, camera.zoom) *
          _amapScaleFactor;
    });
  }

  /// 高德实际渲染比例 / Web 墨卡托公式比例（启动时实测，见 [_calibrateAmapScale]）。
  ///
  /// 默认 1 表示「未校准」；校准成功后为真机实测值（本机约 1.36–1.39）。
  double _amapScaleFactor = 1;

  /// 上次校准所在的纬度（`null` = 尚未校准）。
  ///
  /// 该系数与纬度相关（约 1/cos²），跨城市/长距离拖动后须重校；
  /// 阈值见 [_kRecalibrateLatDelta] 的注释。
  double? _calibratedLat;

  /// 地图创建后从原生相机回读一次真实视角，并校准投影比例。
  ///
  /// **为什么必须回读**：初始相机由原生侧在创建时应用，那次 `onCameraMove` 早于
  /// Dart 侧订阅，拿不到真实 zoom；不回读会直接用「字段默认值」投影。
  ///
  /// 实现走插件原生的 `map#update`：它应用 options 后返回当前相机，传空 options
  /// 即「只读相机」。插件未暴露读取相机的公开方法，故直接经 controller 的
  /// 通道调用（用后即弃，不依赖返回值之外的任何行为）。
  Future<void> _syncCameraFromNative() async {
    final controller = _amapController;
    if (controller == null) return;
    try {
      // 插件把 channel 标为 @visibleForTesting，但读取相机没有公开替代。
      // ignore: invalid_use_of_visible_for_testing_member
      final raw = await controller.channel.invokeMethod<dynamic>(
        'map#update',
        <String, dynamic>{'options': <String, dynamic>{}},
      );
      final camera = CameraPosition.fromMap(raw);
      if (camera == null || !mounted) return;
      setState(() {
        _centerLat = camera.target.latitude;
        _centerLng = camera.target.longitude;
        _metersPerPixel =
            MapProjection.metersPerPixelForZoom(_centerLat, camera.zoom) *
            _amapScaleFactor;
        // 初始请求尚未发出时一并校正，避免用旧尺度算出与实际视野不符的 zoom。
        _fetchLat = _centerLat;
        _fetchLng = _centerLng;
        _fetchMetersPerPixel = _metersPerPixel;
      });
      await _calibrateAmapScale(camera);
    } catch (_) {
      // 读取失败不阻断首屏：保持现有状态（最坏情况是仍按旧尺度投影）。
    }
  }

  /// 用原生投影实测「米/逻辑像素」，校准 [MapProjection] 与高德底图的尺度差。
  ///
  /// **背景**：高德相机回传的 zoom 与 Web 墨卡托公式换算出的比例尺不一致（真机
  /// 实测恒定偏大 1.36–1.39 倍，量级随纬度约等于 1/cos²）。若直接按公式投影，
  /// 纯拖动时 Pin 的像素位移是底图的 1.36 倍，表现为「越拖越偏」。
  ///
  /// **做法**：取当前中心与正北/正东各约 100 逻辑像素的两个点，调原生
  /// `toScreenCoordinate` 得到真实像素差，反算实际比例与公式比例之比。
  /// 不写死任何魔法常数，换机型/换 SDK 版本自动适配。
  ///
  /// 参数：[camera] 原生相机位置（提供中心与 zoom）。
  Future<void> _calibrateAmapScale(CameraPosition camera) async {
    final controller = _amapController;
    if (controller == null) return;
    final double dpr = MediaQuery.devicePixelRatioOf(context);
    final double lat0 = camera.target.latitude;
    final double lng0 = camera.target.longitude;
    final double formulaMpp = MapProjection.metersPerPixelForZoom(
      lat0,
      camera.zoom,
    );
    if (formulaMpp <= 0) return;
    // 偏移量按「约 100 逻辑像素」取，保证在任意缩放下都落在视野附近且像素差足够大。
    final double dLat = formulaMpp * 100 / _kMetersPerDegreeLat;
    final double dLng = dLat / math.cos(lat0 * math.pi / 180);
    try {
      final p0 = await controller.toScreenCoordinate(LatLng(lat0, lng0));
      final pLat = await controller.toScreenCoordinate(
        LatLng(lat0 + dLat, lng0),
      );
      final pLng = await controller.toScreenCoordinate(
        LatLng(lat0, lng0 + dLng),
      );
      if (!mounted) return;
      final double dy = (pLat.y - p0.y).abs().toDouble();
      final double dx = (pLng.x - p0.x).abs().toDouble();
      if (dy <= 0 || dx <= 0) return;
      // 原生坐标是物理像素，换算成「米/逻辑像素」需乘 dpr。
      final double mppLat = dLat * _kMetersPerDegreeLat / dy * dpr;
      final double mppLng =
          dLng *
          _kMetersPerDegreeLat *
          math.cos(lat0 * math.pi / 180) /
          dx *
          dpr;
      final double actualMpp = (mppLat + mppLng) / 2;
      final double factor = actualMpp / formulaMpp;
      if (!factor.isFinite || factor <= 0) return;
      setState(() {
        _amapScaleFactor = factor;
        _calibratedLat = lat0;
        _metersPerPixel = actualMpp;
        _fetchMetersPerPixel = actualMpp;
      });
    } catch (_) {
      // 校准失败不阻断首屏：保持公式值（最坏情况是拖动仍有偏差）。
    }
  }

  /// 相机静止后同步请求视口，触发一次 `/map/pins`。
  ///
  /// 参数：[camera] 高德回传的静止相机位置。
  void _onCameraMoveEnd(CameraPosition camera) {
    setState(() {
      _fetchLat = camera.target.latitude;
      _fetchLng = camera.target.longitude;
      _fetchMetersPerPixel =
          MapProjection.metersPerPixelForZoom(_fetchLat, camera.zoom) *
          _amapScaleFactor;
    });
    // 纬度变化超过阈值（跨城市/长距离拖动）时重校比例系数：
    // 该系数随纬度约按 1/cos² 变化，旧值会让 Pin 在新纬度上重新出现拖偏。
    final double? calibratedLat = _calibratedLat;
    if (calibratedLat == null ||
        (camera.target.latitude - calibratedLat).abs() >
            _kRecalibrateLatDelta) {
      _calibrateAmapScale(camera);
    }
  }

  /// 把当前渲染视口同步为请求视口（降级底图手势结束、定位居中时调用）。
  void _syncFetchViewport() {
    setState(() {
      _fetchLat = _centerLat;
      _fetchLng = _centerLng;
      _fetchMetersPerPixel = _metersPerPixel;
    });
  }

  /// 把相机移回「我的位置」（「回到当前位置」按钮的点击出口）。
  ///
  /// 取本次会话最优定位点（[locationFixProvider]），而不是共享参考中心 ——
  /// 后者按 2026-10-08 裁定冻结在首个有效点上，首点常是粗定位。
  ///
  /// 保持当前缩放级别：用户只是把视野拖开了，没有表达换缩放的意图，
  /// 顺手改 zoom 会让画面突然跳变。中心变化后同步请求视口，立即按新中心拉 pin。
  ///
  /// 返回：void。无有效定位时静默返回（按钮本身不会在无定位时渲染）。
  void _recenterToCurrentLocation() {
    final fix = ref.read(locationFixProvider);
    if (fix == null) return;
    setState(() {
      _centerLat = fix.lat;
      _centerLng = fix.lng;
      _fetchLat = fix.lat;
      _fetchLng = fix.lng;
      _fetchMetersPerPixel = _metersPerPixel;
    });
    _pushCameraToAmap();
  }

  /// 把 Dart 侧状态推给高德原生相机。
  ///
  /// 只在**程序化改视角**时调用（点聚合圈放大 2 倍、回到当前位置）。不能在 build 里
  /// 无条件推 —— 那会与 [onCameraMove] 形成「推 → 回调 → 重建 → 再推」的回环。
  void _pushCameraToAmap() {
    _amapController?.moveCamera(
      CameraUpdate.newLatLngZoom(
        LatLng(_centerLat, _centerLng),
        // 目标 mpp 是「实际米/逻辑像素」，而 zoom 与 mpp 的公式关系是高德的
        // 相机口径（偏大 [_amapScaleFactor] 倍），故换算前先除掉该系数。
        MapProjection.zoomForMetersPerPixel(
          _centerLat,
          _metersPerPixel / _amapScaleFactor,
        ),
      ),
    );
  }

  /// 缩小视野到覆盖当前半径档（G-138-1 角标的点击出口）。
  ///
  /// 半径档（1/3/5/10 km）把半径圆直径装进视口较短边；全城档无半径概念，
  /// 改为把返回 pin 的外接框装进视口（中心移到外接框中心）。两者都只改
  /// [_metersPerPixel]（及全城档的中心），不触筛选态 —— 缩小视野不等于改筛选。
  ///
  /// 上限用 [_kMaxMetersPerPixel]（与手势缩放同一对边界）。跨过
  /// [NfrPerf.clusterModeSwitchMetersPerPixel] 后服务端改回 `mode=cluster`，
  /// 地图按 `clusters[]` 渲染，因此不再需要为「缩过头会空图」而提前夹断 ——
  /// 10km 档也能把整个半径圆装进视口。
  void _zoomOutToShowAll({
    required double viewportWidth,
    required double viewportHeight,
    required List<MapPinDto> pins,
  }) {
    final SearchRadius radius = ref.read(effectiveFilterProvider).radius;
    double targetLat = _centerLat;
    double targetLng = _centerLng;
    double targetMetersPerPixel;

    if (radius.km != null) {
      // 半径圆直径（2r）装进较短边：短边方向刚好容纳整个圆。
      final double shortSide = math.min(viewportWidth, viewportHeight);
      targetMetersPerPixel = 2 * radius.km! * 1000 / shortSide;
    } else {
      final bbox = _fitPinsBbox(pins, viewportWidth, viewportHeight);
      targetLat = bbox.lat;
      targetLng = bbox.lng;
      targetMetersPerPixel = bbox.metersPerPixel;
    }

    setState(() {
      _centerLat = targetLat;
      _centerLng = targetLng;
      _metersPerPixel = targetMetersPerPixel.clamp(
        _kMinMetersPerPixel,
        _kMaxMetersPerPixel,
      );
      // 同步请求视口：缩小视野后立即按新视野拉一次 pins。
      _fetchLat = _centerLat;
      _fetchLng = _centerLng;
      _fetchMetersPerPixel = _metersPerPixel;
    });
    _pushCameraToAmap();
  }

  /// 计算能装下全部返回 pin 的视口（全城档「缩小视野」用）。
  ///
  /// 返回：(中心纬度, 中心经度, 米/像素)。pin 为空时退化为当前视口（防御分支，
  /// 正常路径由 `allOffScreen` 保证 pin 非空）。
  ({double lat, double lng, double metersPerPixel}) _fitPinsBbox(
    List<MapPinDto> pins,
    double viewportWidth,
    double viewportHeight,
  ) {
    if (pins.isEmpty) {
      return (
        lat: _centerLat,
        lng: _centerLng,
        metersPerPixel: _metersPerPixel,
      );
    }
    double minLat = pins.first.lat;
    double maxLat = pins.first.lat;
    double minLng = pins.first.lng;
    double maxLng = pins.first.lng;
    for (final p in pins) {
      if (p.lat < minLat) minLat = p.lat;
      if (p.lat > maxLat) maxLat = p.lat;
      if (p.lng < minLng) minLng = p.lng;
      if (p.lng > maxLng) maxLng = p.lng;
    }
    final double centerLat = (minLat + maxLat) / 2;
    final double centerLng = (minLng + maxLng) / 2;
    // 纬向跨度（米）与经向跨度（米，乘 cos 纬度）。经向漏乘 cos 会在高纬被高估。
    final double latMeters = (maxLat - minLat) * _kMetersPerDegreeLat;
    final double lngMeters =
        (maxLng - minLng) *
        _kMetersPerDegreeLat *
        math.cos(centerLat * math.pi / 180);
    final double mppByWidth = viewportWidth > 0 ? lngMeters / viewportWidth : 0;
    final double mppByHeight = viewportHeight > 0
        ? latMeters / viewportHeight
        : 0;
    return (
      lat: centerLat,
      lng: centerLng,
      // 取两方向中较严（米/像素更大）的那个，确保外接框整框都装得下。
      metersPerPixel: math.max(mppByWidth, mppByHeight),
    );
  }

  /// 上一帧**精算**出的 Marker 及其配套信息（拖动降级渲染的复用依据）。
  MapProjection? _renderedProjection;
  List<MapMarker>? _renderedMarkers;

  /// 上一帧的标签布局（与 [_renderedMarkers] 同时产出，拖动时整层平移复用）。
  List<MarkerLabelPlacement>? _renderedLabels;
  List<MapPinDto>? _renderedPins;
  List<MapClusterDto>? _renderedClusters;
  bool? _renderedClusterMode;

  /// 上一帧的披露口径：聚合维度 / 是否抑制名称 / 选中 ID。
  ///
  /// 三者任一变化都必须重算 —— 它们分别改变 Marker 集合、标签集合与标签优先级，
  /// 只平移会把已经不该存在的标签留在屏上。
  bool? _renderedBucketByMid;
  bool? _renderedSuppressLabels;
  String? _renderedLabelSelection;

  /// 每边预精算余量（像素）。
  ///
  /// 参数：[screen] 屏幕视口投影。
  /// 返回：横向、纵向各自外扩的像素数。
  Offset _dragMargin(MapProjection screen) => Offset(
    screen.viewportSize.width * NfrPerf.pinDragMarginViewports,
    screen.viewportSize.height * NfrPerf.pinDragMarginViewports,
  );

  /// 精算视口的尺寸 = 屏 + 每边余量。
  ///
  /// 参数：[screen] 屏幕视口投影。
  /// 返回：Marker 坐标系的画布尺寸。
  Size _expandedSize(MapProjection screen) {
    final Offset margin = _dragMargin(screen);
    return Size(
      screen.viewportSize.width + margin.dx * 2,
      screen.viewportSize.height + margin.dy * 2,
    );
  }

  /// 装配本帧的 Marker 层：能复用就只平移，否则精算一次。
  ///
  /// **为什么可以只平移**：`MapProjection.toPixel` 对经纬度是仿射的，纯拖动时
  /// 每个点的像素位移是同一常量（证明见 [MapProjection.panDeltaTo]），故整层
  /// Marker 平移即等价于重算。POC-B 实测 1 万点拖动帧 P95 = 31.2ms，其中单帧
  /// Dart 四段（建点表 / 聚合 / 建Marker / 重建查表）均 O(n) 且占比均衡 ——
  /// 只平移就把这四段整体省掉，这是「1 万/5 万点达标」唯一可行的路线。
  ///
  /// **精算视口为什么外扩 margin**：外扩一圈后，精算一次即可覆盖「再拖动不超过
  /// margin」的整段过程；位移一旦超出 margin，屏边就会出现本该有却缺失的 Pin，
  /// 故那时必须重算。
  ///
  /// 参数：
  /// - [pins]：当前图钉（引用变化即数据变了，必须重算）；
  /// - [clusters]：服务端预聚合簇（cluster 模式下与 pins 二选一）；
  /// - [clusterMode]：当前响应是否为 `mode=cluster`；
  /// - [screen]：屏幕视口投影；
  /// - [derived]：pins/簇派生量（见 [_PinsDerived]）；
  /// - [explicitLeafSelection]：用户是否逐个点选了叶子（中景档关闭二级聚合，KD5）；
  /// - [suppressLabels]：是否抑制 Pin 名称（单一叶子筛选，R8）。
  ///
  /// 返回：[_MarkerFrame]。
  _MarkerFrame _markerLayerFrame(
    List<MapPinDto> pins,
    List<MapClusterDto> clusters,
    bool clusterMode,
    MapProjection screen,
    _PinsDerived derived, {
    required bool explicitLeafSelection,
    required bool suppressLabels,
  }) {
    final Offset margin = _dragMargin(screen);
    final MapProjection? rendered = _renderedProjection;
    final Size expanded = _expandedSize(screen);
    // 档位跟随**渲染**视野而不是请求视口：用户捏合缩放后取数可能还没回来，
    // 但名称该按眼前看到的尺度变化（KD4）。
    final MarkerDisclosureTier tier = markerTierOf(screen.metersPerPixel);
    final bool bucketByMid = midTierAggregationFor(
      tier: tier,
      explicitLeafSelection: explicitLeafSelection,
    );

    // 复用条件：同一批 pins/簇 + 同一模式 + 同一缩放 + 同一视口尺寸 + 位移仍在余量内。
    // 缩放必须排除：像素尺度变了，平移表达不了（[MapProjection.panDeltaTo] 有 assert）。
    // 披露口径（聚合维度 / 抑制 / 选中）任何一项变化都必须重算：前两者改变 Marker 与
    // 标签集合，选中改变标签优先级 —— 只平移会把旧标签原样留在屏上。
    if (rendered != null &&
        identical(_renderedPins, pins) &&
        identical(_renderedClusters, clusters) &&
        _renderedClusterMode == clusterMode &&
        _renderedBucketByMid == bucketByMid &&
        _renderedSuppressLabels == suppressLabels &&
        _renderedLabelSelection == _selectedListingId &&
        rendered.metersPerPixel == screen.metersPerPixel &&
        rendered.viewportSize.width == expanded.width &&
        rendered.viewportSize.height == expanded.height) {
      final delta = rendered.panDeltaTo(screen);
      if (delta.dx.abs() <= margin.dx && delta.dy.abs() <= margin.dy) {
        return (
          markers: _renderedMarkers!,
          labels: _renderedLabels!,
          // 精算层的坐标原点在「屏左上角 − margin」，故先补回 margin，再叠拖动位移。
          offset: Offset(delta.dx - margin.dx, delta.dy - margin.dy),
          layerSize: expanded,
        );
      }
    }

    // 精算：以当前相机为中心、视口外扩 margin，重算一次并记住它。
    final MapProjection expandedProjection = MapProjection(
      centerLat: screen.centerLat,
      centerLng: screen.centerLng,
      metersPerPixel: screen.metersPerPixel,
      viewportSize: (width: expanded.width, height: expanded.height),
    );
    // 图层切换耗时的聚合段（[140] / PRD §6.10）：只属于「新数据首次聚合」。
    // 拖动中每帧都会走到这里（像素尺度变了必须重算），但 recorder 对一个会话
    // 只记第一次，故后续帧的重算不会把聚合段越拉越长。
    final recorder = ref.read(layerSwitchRecorderProvider);
    recorder.beginAgg();
    final List<MapMarker> markers = clusterMode
        ? _buildClusterMarkersFor(clusters, expandedProjection, derived)
        : _buildMarkersFor(
            pins,
            expandedProjection,
            derived,
            bucketByMid: bucketByMid,
          );
    // 标签布局计入装配段（KTD8）：它随 Marker 一起在相机停稳后算一次，
    // 拖动期间整层平移复用，不重排（R10）。
    final List<MarkerLabelPlacement> labels = suppressLabels
        ? const <MarkerLabelPlacement>[]
        : _layoutLabels(
            markers,
            tier,
            derived,
            // 可见区域是精算层里「屏幕所占的那一块」，不是整张画布。
            Rect.fromLTWH(
              margin.dx,
              margin.dy,
              screen.viewportSize.width,
              screen.viewportSize.height,
            ),
          );
    recorder.endAgg();
    _renderedProjection = expandedProjection;
    _renderedMarkers = markers;
    _renderedLabels = labels;
    _renderedPins = pins;
    _renderedClusters = clusters;
    _renderedClusterMode = clusterMode;
    _renderedBucketByMid = bucketByMid;
    _renderedSuppressLabels = suppressLabels;
    _renderedLabelSelection = _selectedListingId;
    return (
      markers: markers,
      labels: labels,
      offset: Offset(-margin.dx, -margin.dy),
      layerSize: expanded,
    );
  }

  /// 把 Marker 转成标签候选并做贪心布局（R5 / R6）。
  ///
  /// 名称在这里解析（KTD3）：渲染层只吃布局结果，不再回查分类树。
  ///
  /// 参数：
  /// - [markers]：本帧全部 Marker（标签不得压住任何一枚 Pin）；
  /// - [tier]：当前档位（决定标三级名 / 二级名 / 不标）；
  /// - [derived]：名称查表（按叶子 / 二级 ID 预查）；
  /// - [visibleRect]：屏幕可见区域（图层坐标系）。
  /// 返回：布局成功的标签列表。
  List<MarkerLabelPlacement> _layoutLabels(
    List<MapMarker> markers,
    MarkerDisclosureTier tier,
    _PinsDerived derived,
    Rect visibleRect,
  ) {
    final List<MarkerLabelCandidate> candidates = [];
    for (final m in markers) {
      final String? text = switch (m) {
        // 近景标三级名；中景标二级名（簇已按二级聚合，名不会说错类目）。
        SinglePointMarker() => switch (tier) {
          MarkerDisclosureTier.detail => derived.leafNameById[m.leafCategoryId],
          MarkerDisclosureTier.mid =>
            derived.midNameById[midCategoryIdOf(m.leafCategoryId ?? -1)],
          // 远景只回服务端簇，不会出现客户端单点；真出现也不标名（KD6）。
          MarkerDisclosureTier.far => null,
        },
        // 只有按二级聚合出的簇才有同质类目，才能挂名（R3）。
        ClusterMarker() =>
          tier == MarkerDisclosureTier.detail
              ? null
              : derived.midNameById[m.midCategoryId],
        // 叠点堆里混着多条（可能跨类目），主层的名字不能代表整组。
        StackMarker() => null,
      };
      if (text == null || text.isEmpty) continue;
      candidates.add(
        MarkerLabelCandidate(
          marker: m,
          text: text,
          dotColor: m.topCategory?.deepColor ?? neutralCategoryColor,
        ),
      );
    }
    return layoutMarkerLabels(
      candidates: candidates,
      markers: markers,
      visibleRect: visibleRect,
      measureText: measureMarkerLabelText,
      selectedListingId: _selectedListingId,
    );
  }

  /// 图层切换耗时的渲染段与收尾（[140] / PRD §6.10）。
  ///
  /// **两个口径要点**：
  /// - 终点是「Pin **首屏绘制完成**」而非「build 结束」，故收尾放进
  ///   `addPostFrameCallback` —— 它在该帧绘制结束后才跑；
  /// - 只有「新数据首次上屏」那一帧才算：`pinsProvider` 在会话期间处于
  ///   loading（新 family 键 → 新 provider 实例），故 `hasValue` 首次为真的那一帧
  ///   正是本次切换的数据到达帧。`markRenderStart` 与 `finish` 都按会话只生效一次。
  ///
  /// 无活跃会话时（拖动结束触发的视口重取）整个方法直接返回。
  ///
  /// 参数：[pinsAsync] 当前图钉异步态。
  void _measureLayerSwitchRender(AsyncValue<MergedPins> pinsAsync) {
    final recorder = ref.read(layerSwitchRecorderProvider);
    final int? sessionId = recorder.activeSessionId;
    if (sessionId == null) return;

    if (pinsAsync.hasError) {
      // 数据没回来：本次切换未走完。不记渲染段（没有可绘制的 Pin）。
      recorder.finish(sessionId: sessionId, outcome: LayerSwitchOutcome.failed);
      return;
    }
    // 仍在加载：等数据到达的那一帧。
    if (!pinsAsync.hasValue) return;

    recorder.markRenderStart();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 跨帧后会话可能已被新切换取代 —— finish 会按 sessionId 自行作废。
      recorder.finish(
        sessionId: sessionId,
        outcome: LayerSwitchOutcome.success,
      );
    });
  }

  /// 上一帧派生量对应的 `pinList` / `clusters` 引用（引用相同即复用，见 [_derivedFor]）。
  List<MapPinDto>? _derivedPins;
  List<MapClusterDto>? _derivedClusters;
  _PinsDerived? _derivedCache;

  /// 取 pins/簇的派生量，两个列表都与上次同一引用时直接复用。
  ///
  /// 参数：
  /// - [pins] 当前图钉列表；
  /// - [clusters] 当前服务端预聚合簇列表。
  /// 返回：[_PinsDerived]。
  ///
  /// **为什么按引用而不是按值判**：拖动地图时请求视口刻意不动（见 `_fetchLat`
  /// 注释），故 `pinsProvider` 不重发请求、`pinsAsync` 的数据在整段拖动里是**同一个
  /// List 实例** —— 引用相同即「数据没变」，缓存全程命中。相机停稳后
  /// `_syncFetchViewport` 换视口，引用随之改变，此时重建一次是应当付的成本。
  _PinsDerived _derivedFor(List<MapPinDto> pins, List<MapClusterDto> clusters) {
    final cached = _derivedCache;
    if (cached != null &&
        identical(_derivedPins, pins) &&
        identical(_derivedClusters, clusters)) {
      return cached;
    }

    final topCategoryByLeafId = <int, ListingCategory?>{};
    for (final p in pins) {
      // 用 containsKey 而非「取值为 null 就当没缓存」：大类本身可空
      // （分类树版本落后时查不到，§16.4 属预期内），null 不能区分两者。
      if (!topCategoryByLeafId.containsKey(p.leafCategoryId)) {
        topCategoryByLeafId[p.leafCategoryId] = topCategoryOf(p.leafCategoryId);
      }
    }
    // 服务端簇的 category_id 是叶子类目（可空）。当前后端 toCluster 恒回 null，
    // 但契约允许下发，故按同一张表预查，避免以后接通时再改一遍渲染层。
    for (final c in clusters) {
      final leafId = c.categoryId;
      if (leafId != null && !topCategoryByLeafId.containsKey(leafId)) {
        topCategoryByLeafId[leafId] = topCategoryOf(leafId);
      }
    }

    // 名称查表（R7）：只依赖数据、不依赖相机，故与「叶子→大类」同处派生缓存。
    // 叶子未登记时值为 null（不是「未知」占位），装配期据此不标名。
    final leafNameById = <int, String?>{};
    final midNameById = <int, String?>{};
    for (final int leafId in topCategoryByLeafId.keys) {
      leafNameById[leafId] = leafCategoryNameOf(leafId);
      final int midId = midCategoryIdOf(leafId);
      if (!midNameById.containsKey(midId)) {
        midNameById[midId] = midCategoryNameOf(midId);
      }
    }

    final derived = _PinsDerived(
      ids: List<String>.generate(pins.length, (i) => pins[i].id.toString()),
      // 键用 id 字符串而非 int：Marker 层的标识是 String（§10.4.3），键类型必须与
      // 查表方 `marker.listingId` 一致，否则 `containsKey` 永远为 false ——
      // 而那是个 info 级提示，不报错。
      supplyDemandById: {
        for (final p in pins)
          p.id.toString(): supplyDemandFromCompact(p.typeCode),
      },
      topCategoryByLeafId: topCategoryByLeafId,
      // 完整度档（0/1/2）：叠点堆靠它排主层与清单首行（越大越完整）。
      completenessById: {
        for (final p in pins) p.id.toString(): p.completenessLevel,
      },
      leafNameById: leafNameById,
      midNameById: midNameById,
    );
    _derivedPins = pins;
    _derivedClusters = clusters;
    _derivedCache = derived;
    return derived;
  }

  /// 经纬度 → 像素 → 网格聚合 → 阈值判定 → Marker。
  ///
  /// **几何部分每帧重算，派生常量走缓存**：投影一变（拖动/缩放）像素坐标全变，
  /// 缓存命中率接近零，故 [ClusterPoint] 表与聚合必须每帧重算；而「叶子→大类」
  /// 查表与 id 转串**只依赖数据、不依赖相机**，已收进 [_PinsDerived] 按引用缓存。
  ///
  /// 参数：
  /// - [pins]：当前图钉；
  /// - [projection]：精算视口投影；
  /// - [derived]：派生查表；
  /// - [bucketByMid]：是否按二级类目分桶（中景档，R3）。
  List<MapMarker> _buildMarkersFor(
    List<MapPinDto> pins,
    MapProjection projection,
    _PinsDerived derived, {
    bool bucketByMid = false,
  }) {
    final points = List<ClusterPoint>.generate(pins.length, (i) {
      final p = pins[i];
      final pixel = projection.toPixel(p.lat, p.lng);
      return ClusterPoint(
        // ClusterPoint.id 是本地分桶标识（String），服务端帖子 ID 为 int64；
        // 字符串随 pins 在 [_PinsDerived.ids] 里预计算，不在此逐帧分配。
        id: derived.ids[i],
        x: pixel.x,
        y: pixel.y,
        // 服务端下发的就是叶子类目 ID（`category_id` 列，如 10101）。
        leafCategoryId: p.leafCategoryId,
        // 一级大类由叶子 ID 经分类树查表得出，**不做算术推导**；
        // 查表结果按叶子 ID 去重缓存（见 [_derivedFor]）。
        topCategory: derived.topCategoryByLeafId[p.leafCategoryId],
        // 二级 ID 由编号规则换算（`midCategoryIdOf`，全项目唯一入口）。
        midCategoryId: midCategoryIdOf(p.leafCategoryId),
      );
    }, growable: false);

    // 先叠点分组再网格聚合：同一坐标的多条信息（含不同类目）必须收成一枚
    // 带数量的 Pin，否则重合时只有最上面那条能被点中（见 buildMarkersWithOverlap）。
    return buildMarkersWithOverlap(
      points,
      // 中景档按二级分桶后桶更小，用专门的起聚条数；其余档位仍按一级大类阈值。
      // 大类为 null（分类树查不到）时取最保守的阈值 3：宁可多聚也不要在
      // 密集区散成一片点。阈值该取几由产品决定，故留在调用方而非算法层。
      thresholdOf: (topCategory) => bucketByMid
          ? NfrPerf.labelMidTierClusterMinPoints
          : (topCategory?.clusterThreshold ??
                ListingCategory.work.clusterThreshold),
      gridSize: _kClusterGridSize,
      stackTolerance: NfrOverlap.stackTolerancePx,
      bucketByMidCategory: bucketByMid,
      // 主层＝完整度最高的那条；查不到按最低档（0）处理，
      // 让「有数据的那条」优先当门面。
      completenessOf: (id) => derived.completenessById[id] ?? 0,
    );
  }

  /// 服务端预聚合簇 → 可渲染的 [ClusterMarker]。
  ///
  /// 远景（米/像素 > 阈值）服务端只回 `clusters[]`，本方法把每簇的经纬度投影成
  /// 屏幕坐标，并复用 [ClusterMarker] 的「圆圈 + 数量」绘制。簇内成员 ID 服务端
  /// 不下发，点击语义是「放大 2 倍」而非展开列表，故 [ClusterMarker.memberIds] 传空。
  ///
  /// 参数：
  /// - [clusters] 服务端预聚合簇；
  /// - [projection] 当前精算视口投影；
  /// - [derived] 叶子类目 → 一级大类查表。
  /// 返回：[ClusterMarker] 列表。
  List<MapMarker> _buildClusterMarkersFor(
    List<MapClusterDto> clusters,
    MapProjection projection,
    _PinsDerived derived,
  ) {
    final markers = <MapMarker>[];
    for (final c in clusters) {
      final pixel = projection.toPixel(c.lat, c.lng);
      final leafId = c.categoryId;
      markers.add(
        ClusterMarker(
          x: pixel.x,
          y: pixel.y,
          // 后端当前恒回 null（toCluster 不取类目），渲染层按中性配色处理；
          // 契约允许下发时这里已能按叶子 ID 查到一级大类。
          topCategory: leafId == null
              ? null
              : derived.topCategoryByLeafId[leafId],
          count: c.count,
          memberIds: const [],
          // 契约允许簇带叶子类目时，换算成二级 ID 供远景档标名（R4；当前恒 null）。
          midCategoryId: leafId == null ? null : midCategoryIdOf(leafId),
        ),
      );
    }
    return markers;
  }

  void _onScaleUpdate(ScaleUpdateDetails details, MapProjection projection) {
    setState(() {
      if (details.scale != 1.0) {
        // 手势放大 → 看得更近 → 每像素代表的米数变小，故用除法。
        // 上下限防缩到路网糊成一片或放大到浮点精度失效。
        _metersPerPixel = (_scaleStartMetersPerPixel / details.scale).clamp(
          _kMinMetersPerPixel,
          _kMaxMetersPerPixel,
        );
      }
      // 拖动：把像素位移换回经纬度增量。手指右移 → 视口中心左移，故取负。
      final double metersPerDegLat = 111320;
      _centerLat +=
          details.focalPointDelta.dy * _metersPerPixel / metersPerDegLat;
      _centerLng -=
          details.focalPointDelta.dx * _metersPerPixel / metersPerDegLat;
    });
  }

  void _onTapMarker(MapMarker marker) {
    // 叠点堆是「这里重合了几条」，点它要能挑一条 —— 放大解决不了选择问题。
    if (marker is StackMarker) {
      _openStackList(marker);
      return;
    }
    bool cameraChanged = false;
    setState(() {
      switch (marker) {
        case StackMarker():
          // 已在上面提前返回（sealed 类穷尽性由编译器保证，此分支不可达）。
          break;
        case SinglePointMarker():
          _selectedListingId = marker.listingId;
        case ClusterMarker():
          // 点聚合圈放大地图（PRD §6.4.2）。放大 2 倍而非直接展开列表 ——
          // 展开列表会让用户失去空间上下文，而聚合的意义正是空间聚集。
          _selectedListingId = null;
          _metersPerPixel = (_metersPerPixel / 2).clamp(
            _kMinMetersPerPixel,
            _kMaxMetersPerPixel,
          );
          cameraChanged = true;
      }
    });
    // 真地图分支的视角由原生相机持有，Dart 侧改了缩放必须推给相机，否则点聚合圈
    // 「点了没反应」。降级分支没有控制器，这行为空操作。
    if (cameraChanged) _pushCameraToAmap();
  }

  /// 打开叠点清单，并把用户选中的那条直接带进详情页。
  ///
  /// 参数：[marker] 被点中的叠点堆（成员已按完整度排好序）。
  ///
  /// 返回：Future，无返回值；用户点面板外关闭时不做任何状态变更。
  ///
  /// **为什么点行直接进详情**（2026-10-30 用户裁定）：清单里已经有标题、供需、
  /// 类目、距离、价格与完整度，足够判断「是不是这条」；再让用户回到地图点一次
  /// 信息卡是多余的一步。选中态仍然写入，这样从详情返回时地图停在这条上。
  Future<void> _openStackList(StackMarker marker) async {
    final List<int> ids = marker.memberIds
        .map(int.tryParse)
        .whereType<int>()
        .toList(growable: false);
    if (ids.isEmpty) return;
    // 展开清单即退出上一条的选中态：否则地图上会有一枚被放大的 Pin 与清单
    // 同时"选中"，用户不知道当前在操作哪一条。
    setState(() => _selectedListingId = null);
    final LocationFix? fix = ref.read(locationFixProvider);
    final int? picked = await showOverlapListSheet(
      context,
      listingIds: ids,
      // 距离基准与信息卡同源（优先我的位置，未定位时退回视口中心）。
      centerLat: fix?.lat ?? _centerLat,
      centerLng: fix?.lng ?? _centerLng,
    );
    if (!mounted || picked == null) return;
    setState(() => _selectedListingId = picked.toString());
    await context.push('/detail/$picked');
  }
}

/// 列表视图入口。
///
/// 用 `go` 而非 `push`：两个视图同层级，push 会让返回栈累积成
/// 「地图→列表→地图→列表」，用户连按返回要按很多次才退出。
class _ListViewEntryButton extends StatelessWidget {
  const _ListViewEntryButton();

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => context.go(AppRoutes.list),
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: Color(AppColors.surface),
          shape: BoxShape.circle,
          boxShadow: const [
            BoxShadow(
              color: Color(0x1F000000),
              blurRadius: 8,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Icon(Icons.list, color: Color(AppColors.textPrimary)),
      ),
    );
  }
}

/// 「回到当前位置」按钮。
///
/// 与列表/地图入口同一套 44×44 白色圆形 + 阴影；**仅在相机离开当前位置超过
/// 视口短边 `_kRecenterShowDistanceRatio` 比例时渲染** —— 相机就在定位点时
/// 它没有可做的事，常驻反而让人误判定位状态（2026-10-27 用户反馈）。
class _RecenterButton extends StatelessWidget {
  const _RecenterButton({required this.onTap});

  /// 点击回调：把相机移回用户当前位置。
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: Color(AppColors.surface),
          shape: BoxShape.circle,
          boxShadow: const [
            BoxShadow(
              color: Color(0x1F000000),
              blurRadius: 8,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Icon(Icons.my_location, color: Color(AppColors.primary)),
      ),
    );
  }
}

/// 点击单点 Marker 后的信息卡（PRD §6.4.2）。
///
/// **标题与价格按需拉取**（2026-10-08 用户裁定）：`/map/pins` 是紧凑格式，
/// 按设计只有 id/坐标/类目/供需/完整度，**没有标题与价格**；而 PRD §6.4.2 要求
/// 卡片展示二者。补法是点开时拉一次 `GET /posts/{id}`（与详情页同一数据源），
/// 而不是往紧凑格式里加字段 —— 那会破坏它「压体积」的存在前提。
class _ListingInfoCard extends ConsumerWidget {
  const _ListingInfoCard({
    super.key,
    required this.listingId,
    required this.centerLat,
    required this.centerLng,
    required this.onClose,
  });

  /// 帖子 ID；选中态解析失败为 -1，与 detail 路由同口径（走「信息不存在」）。
  final int listingId;

  /// 距离基准点（优先用户当前定位；未定位时退回视口中心）。
  final double centerLat;
  final double centerLng;

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(postDetailProvider(listingId));
    final ListingDetail? detail = detailAsync.asData?.value;
    final ListingCategory? category = detail?.listing.category;
    // 卡片图标与 Pin 圆心同源：叶子 → 二级 → 一级 → 通用图钉。
    // 详情未就绪时 detail 为 null，落到通用图钉（此时文案也在「加载中…」）。
    final int? cardIconId = midCategoryIconIdFor(
      leafCategoryId: detail?.leafCategoryId,
      topCategory: category,
    );
    final IconData cardIcon =
        l2CategoryIcon(detail?.leafCategoryId) ??
        category?.icon ??
        Icons.place;

    return GestureDetector(
      // 整卡可点进详情（PRD §7.5 旅程第 1 步）。整卡而非只给一个小按钮：
      // 卡片本身就是「这条信息」的代表，用户的直觉是点它。
      onTap: () => context.push('/detail/$listingId'),
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: Color(AppColors.surface),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1F000000),
              blurRadius: 12,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 类目未就绪（加载中/失败）时用中性底色 + 通用图钉 —— 不用灰块，
            // 灰块会被读成「图没加载出来」。
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: category?.color ?? Color(AppColors.border),
                shape: BoxShape.circle,
              ),
              child: CategoryGlyph(
                iconId: cardIconId,
                fallbackIcon: cardIcon,
                // 盘径 40，字形占盘 60%（与地图 Pin 同一档）。
                size: 24,
                color: Color(AppColors.surface),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(child: _buildBody(detailAsync)),
            IconButton(
              onPressed: onClose,
              icon: const Icon(Icons.close, size: 18),
              // 视觉 18px，但命中区仍按 44 下限。
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              color: Color(AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  /// 卡片正文三态（loading / error / data）。
  ///
  /// 返回：(标题, 副标题, 是否显示「查看详情」)。
  Widget _buildBody(AsyncValue<ListingDetail> async) {
    final (String title, String subtitle, bool showHint) = async.when(
      loading: () => ('加载中…', '正在获取该条信息', false),
      error: (error, _) {
        // 41001 = 已下架/不存在，是用户的预期结果而非故障，文案与详情页同口径。
        if (asApiException(error).code == ApiErrorCode.postGone) {
          return ('该信息已下架或不存在', '看看附近其它信息', false);
        }
        return ('信息加载失败', '请稍后重试', false);
      },
      data: (detail) {
        final listing = detail.listing;
        final double meters = distanceInMeters(
          centerLat,
          centerLng,
          listing.latitude,
          listing.longitude,
        );
        // 距离文案与列表卡片同一实现（`core/text/distance_label.dart`）。
        final String distance = distanceLabel(meters);
        final String price = listing.priceLabel == null
            ? ''
            : ' · ${listing.priceLabel}';
        return (
          listing.title,
          '${listing.supplyDemand.label} · ${listing.category.label} · $distance$price',
          true,
        );
      },
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: AppTypeScale.h3.size,
            fontWeight: FontWeight.w600,
            color: Color(AppColors.textPrimary),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          subtitle,
          style: TextStyle(
            fontSize: AppTypeScale.small.size,
            color: Color(AppColors.textSecondary),
          ),
        ),
        if (showHint) ...[
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              Text(
                '查看详情',
                style: TextStyle(
                  fontSize: AppTypeScale.small.size,
                  fontWeight: FontWeight.w600,
                  color: Color(AppColors.primary),
                ),
              ),
              Icon(
                Icons.chevron_right,
                size: 16,
                color: Color(AppColors.primary),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// 探索数据态角标（[126]）：加载中 / 加载失败（可点重试）。
///
/// 用小角标而非全屏遮罩：底图与已到手的 Pin 仍可用，遮罩会把「还能看」
/// 变成「什么都看不了」，代价大于收益。
class _PinsStatusChip extends StatelessWidget {
  const _PinsStatusChip({required this.text, this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: Color(AppColors.surface),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1F000000),
              blurRadius: 8,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: AppTypeScale.small.size,
            color: Color(AppColors.textSecondary),
          ),
        ),
      ),
    );
  }
}

/// 当前命中数（地图左下角）。
///
/// 只显示数字，不再塞进条件带：用户扫一眼地图就知道「这组条件有多少结果」，
/// 同时条件带可以彻底交给搜索与 chip。
class _PinsCountBadge extends StatelessWidget {
  const _PinsCountBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '当前 $count 条结果',
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        decoration: BoxDecoration(
          color: Color(AppColors.surface),
          borderRadius: BorderRadius.circular(AppRadius.full),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1F000000),
              blurRadius: 8,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Color(AppColors.primary),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '$count 条',
              style: TextStyle(
                fontSize: AppTypeScale.small.size,
                fontWeight: FontWeight.w600,
                color: Color(AppColors.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 地图图例（PRD §6.4.2）：实心 = 资源，空心 = 需求。
///
/// 和 Pin、卡片圆标共用同一套「实心/空心」规则，只解释形状，不引入新色相。
class _MapLegend extends StatelessWidget {
  const _MapLegend();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      decoration: BoxDecoration(
        color: Color(AppColors.surface),
        borderRadius: BorderRadius.circular(AppRadius.full),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1F000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _dot(filled: true),
          const SizedBox(width: AppSpacing.xs),
          Text(
            '资源',
            style: TextStyle(
              fontSize: AppTypeScale.caption.size,
              color: Color(AppColors.textSecondary),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          _dot(filled: false),
          const SizedBox(width: AppSpacing.xs),
          Text(
            '需求',
            style: TextStyle(
              fontSize: AppTypeScale.caption.size,
              color: Color(AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }

  /// 供需圆点：实心=资源、空心=需求。
  ///
  /// 参数：[filled] 是否实心。
  /// 返回：10×10 圆点。
  Widget _dot({required bool filled}) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: filled
            ? const Color(AppColors.primary)
            : const Color(AppColors.surface),
        border: Border.all(color: const Color(AppColors.primary), width: 1.5),
      ),
    );
  }
}

/// 一帧的 Marker 层装配结果（见 [_MapScreenState._markerLayerFrame]）。
///
/// - [markers]：要画的 Marker；
/// - [labels]：要画的类目名标签（与 [markers] 同坐标系，同一次装配产出）；
/// - [offset]：Marker 坐标 → 屏幕坐标的平移量（含余量偏移与拖动位移）；
/// - [layerSize]：Marker 坐标系的画布尺寸（即精算视口尺寸）。
typedef _MarkerFrame = ({
  List<MapMarker> markers,
  List<MarkerLabelPlacement> labels,
  Offset offset,
  Size layerSize,
});

/// 一帧内反复用到的 pins 派生量（按 `pinList` 引用记忆化）。
///
/// **为什么值得缓存**：POC-B 分项实测（`tool/poc_b_pipeline_benchmark.dart`）显示，
/// 5 万点时单帧 Dart 开销约 25ms，其中「重建供需查表」单独 6.6ms，「建点表」8.8ms
/// 里的大头是 `topCategoryOf` 查表与 `id.toString()` 分配 —— 三者都只依赖 pins、
/// **不依赖相机**，却原本随每一帧重算。拖动时每秒几十帧，这是纯浪费。
class _PinsDerived {
  const _PinsDerived({
    required this.ids,
    required this.supplyDemandById,
    required this.topCategoryByLeafId,
    required this.completenessById,
    required this.leafNameById,
    required this.midNameById,
  });

  /// 与 pins 同序的 id 字符串（省掉每帧数万次 `int.toString()` 分配）。
  final List<String> ids;

  /// 供需查表（MarkerLayer 据此画实心/空心图与 ? 角标）。
  final Map<String, SupplyDemand> supplyDemandById;

  /// 叶子类目 ID → 一级大类（查分类树）。
  ///
  /// 按叶子去重后通常只有几条，故缓存的是「叶子→大类」而非逐 pin。
  /// 值可空（查询不到时），判命中须用 `containsKey`。
  final Map<int, ListingCategory?> topCategoryByLeafId;

  /// 信息 ID → 完整度档（0/1/2，越大越完整）。
  ///
  /// 叠点堆用它决定「谁当主层」与清单首行；缺失时调用方按最低档处理。
  final Map<String, int> completenessById;

  /// 叶子类目 ID → 三级类目名（近景档标签，R2）。
  ///
  /// 值可空：分类树查不到时置 null，装配期据此不标名（R7，「未知」不是名字）。
  final Map<int, String?> leafNameById;

  /// 二级类目 ID → 二级类目名（中景/远景档标签，R3 / R4）。
  final Map<int, String?> midNameById;
}

/// 定位前骨架屏（PRD §6.7 `:1305`）。
///
/// 半透明白遮罩 + 居中「正在定位」提示：定位通常在首帧内返回，遮罩只为
/// 避免用户先看到默认中心的底图再突然跳到自己位置（闪跳）。
class _LocatingSkeleton extends StatelessWidget {
  const _LocatingSkeleton();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(AppColors.background).withValues(alpha: 0.7),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: AppSpacing.md),
          Text(
            '正在获取你的位置…',
            style: TextStyle(
              fontSize: AppTypeScale.body.size,
              color: const Color(AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

/// C 态降级提示条（PRD §6.8 / §6.4.4 C）。
///
/// 已授权但连续取点失败 ≥ [NfrLocation.locateFailThreshold] 时显示：告知
/// 已切换默认位置，并给「手动选城市」出口 —— 与 §6.4.4「不得做成必须授权
/// 才能继续的硬门禁」一致。
class _LocateFailedBanner extends StatelessWidget {
  const _LocateFailedBanner({required this.onManualCity});

  final VoidCallback onManualCity;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: const Color(AppColors.surface),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1F000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Icon(
            Icons.location_off,
            size: 18,
            color: const Color(AppColors.textSecondary),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              '定位失败，已切换到默认位置',
              style: TextStyle(
                fontSize: AppTypeScale.small.size,
                color: const Color(AppColors.textSecondary),
              ),
            ),
          ),
          TextButton(onPressed: onManualCity, child: const Text('手动选城市')),
        ],
      ),
    );
  }
}

/// 两点间球面距离（米），Haversine。
///
/// 参数：
/// - [lat1]/[lng1] 起点纬度/经度；
/// - [lat2]/[lng2] 终点纬度/经度。
/// 返回：球面距离（米）。
double _distanceMeters(double lat1, double lng1, double lat2, double lng2) {
  const earthRadiusMeters = 6371000.0;
  final dLat = (lat2 - lat1) * math.pi / 180;
  final dLng = (lng2 - lng1) * math.pi / 180;
  final a =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) *
          math.cos(lat2 * math.pi / 180) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * earthRadiusMeters * math.asin(math.min(1, math.sqrt(a)));
}
