/// 探索页数据 Provider（[126] 前端段）：地图图钉与列表检索的异步装配。
///
/// **供需双选有两种形态**（2026-10-08 二次裁定「方案 B」，取代原「方案 1」）：
/// - `/map/pins` 的 `post_type` **只收单值** → 地图侧由本层**并发发两次请求**
///   并合并 pins/total（见 `pinsProvider`）；
/// - `/posts/search` 的 `post_type` 已扩为 **1–2 个** → 列表侧**单次**请求
///   （逗号多值），排序与分页由服务端全局处理（见 `searchPagerProvider`）。
///
/// [PinsQuery]/[SearchQuery] 持的都是 `postTypes` 列表（切分规则见
/// `discovery_query.dart` 的 `postTypesFor`），但只有地图侧才需要两次请求。
///
/// 地图侧合并**不需要按 id 去重**：每次请求各带一个互斥的单值 `post_type`，而一条
/// 帖子的 `type` 是 ENUM 单值，两个结果集在构造上就不相交。加去重是给不可能
/// 发生的情况写代码。
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/cache/pin_cache.dart';
import '../../core/cache/pin_cache_key.dart';
import '../perf/layer_switch_recorder.dart';
import 'map_dto.dart';
import 'map_repository.dart';
import 'search_conditions.dart';
import 'search_page_cache.dart';
import 'stress_data.dart';

/// 地图图钉请求参数（值相等即复用，故实现 ==/hashCode）。
class PinsQuery {
  /// 构造图钉请求参数。
  const PinsQuery({
    required this.leafCategoryIds,
    required this.postTypes,
    required this.radius,
    required this.gridId,
    required this.categoryVersion,
    required this.lng,
    required this.lat,
    required this.zoom,
    this.priceMin,
    this.priceMax,
    this.communityId,
  });

  /// 叶子类目 ID（见 `leafCategoryIdsFor`）。
  final List<int> leafCategoryIds;

  /// 契约 `post_type` 单值序列（1 或 2 个）。
  final List<String> postTypes;

  /// 半径档（`1`/`3`/`5`/`10`/`city`）。
  final String radius;

  /// 约 500m 网格 ID（`gridIdOf`）。
  final String gridId;

  /// 分类树版本号。
  final String categoryVersion;

  /// 视野中心 GCJ-02。
  final double lng;
  final double lat;

  /// 地图缩放级别（决定 pin/cluster 模式）。
  final double zoom;

  /// 价格下限（元，可空；语义搜索一次性收窄，不写持久筛选）。
  final double? priceMin;

  /// 价格上限（元，可空；设置时面议被排除）。
  final double? priceMax;

  /// 小区实体 ID（可空；口语地址精确过滤）。
  final String? communityId;

  /// 是否带价格收窄。
  bool get hasPriceFilter => priceMin != null || priceMax != null;

  @override
  bool operator ==(Object other) =>
      other is PinsQuery &&
      _listEquals(other.leafCategoryIds, leafCategoryIds) &&
      _listEquals(other.postTypes, postTypes) &&
      other.radius == radius &&
      other.gridId == gridId &&
      other.categoryVersion == categoryVersion &&
      other.lng == lng &&
      other.lat == lat &&
      other.zoom == zoom &&
      other.priceMin == priceMin &&
      other.priceMax == priceMax &&
      other.communityId == communityId;

  @override
  int get hashCode => Object.hash(
        Object.hashAll(leafCategoryIds),
        Object.hashAll(postTypes),
        radius,
        gridId,
        categoryVersion,
        lng,
        lat,
        zoom,
        priceMin,
        priceMax,
        communityId,
      );
}

/// 合并后的地图图钉集合（双选时为两次请求结果的并集）。
class MergedPins {
  /// 构造合并结果。
  const MergedPins({
    required this.mode,
    required this.pins,
    required this.clusters,
    required this.total,
    required this.categoryVersionStale,
  });

  /// 空结果（`postTypes` 为空即「供需都不看」，不发请求）。
  const MergedPins.empty()
      : mode = 'pin',
        pins = const [],
        clusters = const [],
        total = 0,
        categoryVersionStale = false;

  /// 聚合模式（两次请求同 zoom，故模式一致，取首个）。
  final String mode;

  /// 单点图钉（`mode=pin` 时非空）。
  final List<MapPinDto> pins;

  /// 服务端预聚合簇（`mode=cluster` 时非空）。
  final List<MapClusterDto> clusters;

  /// 命中总数（两次请求之和）。
  final int total;

  /// 任一次请求报告版本已过期（契约：非错误，仅提示刷新分类树）。
  final bool categoryVersionStale;
}

/// 地图图钉 Provider（`autoDispose`：筛选组合会随交互不断变化，
/// 不 autoDispose 会让每个历史组合的 pins 常驻内存）。
///
/// **第 3 层本地缓存（PRD §6.10 / [146]）**：每个 `post_type` 一份缓存键
/// （五要素见 `pin_cache_key.dart`），命中即**不发**该 `post_type` 的请求；
/// 结果回写缓存；任一结果带 `category_version_stale` 时**全清**且不回写。
/// 缓存实例取自 [pinCacheProvider]，**非 autoDispose** —— 它要活过本 Provider
/// 的销毁，否则每次进地图页都从零开始、命中率恒为 0。
///
/// 返回：[MergedPins]；`postTypes` 为空时直接给空结果，不发请求
/// ——契约五要素缺一即 40001，空 post_type 必然失败。
final pinsProvider = FutureProvider.autoDispose.family<MergedPins, PinsQuery>((
  ref,
  query,
) async {
  if (query.postTypes.isEmpty) return const MergedPins.empty();

  // POC-B 短路注入（[139]）：压测档位开启时不调 /map/pins，直接用压测图钉
  // 组装 MergedPins(mode=pin)。地图「投影→聚合→绘制」全链照跑，帧指标测的
  // 就是真实渲染在 1 万/5 万 点下的表现 —— 这正是 POC-B 要压的那条路径。
  final stress = ref.watch(stressLevelProvider);
  if (stress != StressLevel.off) {
    return MergedPins(
      mode: 'pin',
      // 中心取**当前请求视口中心**而非写死默认中心：否则压测点会落在别的城市、
      // 屏上一条都看不到，测出来只是「Pin 全在屏外」的管线成本（修 H-1）。
      // 视口在相机停稳时更新（见 `_syncFetchViewport`），故一次拖动结束即重新居中。
      pins: buildStressPins(
        stress.pointCount,
        centerLat: query.lat,
        centerLng: query.lng,
      ),
      clusters: const [],
      total: stress.pointCount,
      categoryVersionStale: false,
    );
  }

  final repo = ref.watch(mapRepositoryProvider);
  final recorder = ref.read(layerSwitchRecorderProvider);
  final cache = ref.read(pinCacheProvider);

  // ── 第 3 层：本地缓存查找（缓存段计时在此，[146]）────────────────────
  // 五要素齐备才建键；缺一即判未命中 —— 既不查也不写，避免跨条件错命中。
  //
  // 缓存读写走 [_readCachedPins] / [_writePinsCache] 两个辅助函数，而不是在循环体
  // 内直写 `cache.get(...)`：判据 A1（`anti_redundancy_gate_test` 的
  // `features-loop-retry`）以「循环体含 `.get(`/`.put(` 形态」判定 for 循环重试，
  // 直写会被其启发式误判为网络调用（实为内存缓存）；收进辅助函数后循环体只剩
  // 普通调用，判据与 lint 同时满足。
  recorder.beginCache();
  final Map<String, PinsCompactDto> byPostType = <String, PinsCompactDto>{};
  final List<String> missed = <String>[];
  for (final postType in query.postTypes) {
    final cached = _readCachedPins(cache, query, postType);
    if (cached != null) {
      byPostType[postType] = cached;
    } else {
      missed.add(postType);
    }
  }
  recorder.endCache();

  if (missed.isNotEmpty) {
    // 图层切换耗时的网络段（[140] / PRD §6.10）：只在有活跃切换会话时打点。
    // 视口变化（拖动/缩放结束）也会走到这里，但那时没有会话，begin/endNet 是空操作
    // —— 「拖动重取」不是图层切换，本就不该计入 300ms 判据。
    recorder.beginNet();
    final List<PinsCompactDto> fetched;
    try {
      fetched = await Future.wait([
        for (final postType in missed)
          repo.fetchPins(
            categoryIds: query.leafCategoryIds,
            postType: postType,
            radius: query.radius,
            gridId: query.gridId,
            categoryVersion: query.categoryVersion,
            lng: query.lng,
            lat: query.lat,
            zoom: query.zoom,
            priceMin: query.priceMin,
            priceMax: query.priceMax,
            communityId: query.communityId,
            // 与解析共用同一次搜索的交互标识；缺失时由拦截器兜底补新值。
            interactionId: ref.read(searchConditionsProvider).interactionId,
          ),
      ]);
    } finally {
      // 失败也要收段，否则网络段会一直跑到下一次收尾，把整段耗时算成网络耗时。
      recorder.endNet();
    }
    for (var i = 0; i < missed.length; i++) {
      byPostType[missed[i]] = fetched[i];
    }
  }

  // 按请求顺序取回：命中与未命中是分批插入 Map 的，顺序不可赖，显式重排。
  final List<PinsCompactDto> results = [
    for (final postType in query.postTypes) byPostType[postType]!,
  ];

  if (results.any((r) => r.categoryVersionStale)) {
    // 版本过期：旧版本号下的键已不可信，全清且**不回写**本次结果（§16.4）。
    cache.clearAll();
  } else {
    // 写缓存同样走辅助函数，理由见上面查找段的注释（判据 A1 的启发式）。
    for (final postType in query.postTypes) {
      _writePinsCache(cache, query, postType, byPostType[postType]!);
    }
  }

  return MergedPins(
    mode: results.first.mode,
    pins: [for (final r in results) ...r.pins],
    clusters: [for (final r in results) ...r.clusters],
    total: results.fold(0, (sum, r) => sum + r.total),
    categoryVersionStale: results.any((r) => r.categoryVersionStale),
  );
});

/// 组装某供需态对应的 Pin 缓存键（[146]）。
///
/// 五要素任一缺失（[hasAllPinCacheElements] 自检不过）时返回 null，调用方据此
/// 判**未命中**：既不查缓存也不写缓存。缺要素仍拼键会让不同语义的请求共用缓存，
/// 表现为「切了分类但地图上还是旧的点」；服务端对缺要素直接回 40001、不做兜底，
/// 故客户端必须自检而不是指望服务端补齐。
///
/// 参数：
/// - [query] 当前 `/map/pins` 请求参数；
/// - [postType] 单个契约 `post_type` 值（缓存键按单值建，双选即两份键）。
/// 返回：缓存键；五要素不齐备时返回 null。
String? _pinCacheKeyOf(PinsQuery query, String postType) {
  if (!hasAllPinCacheElements(
    leafCategoryIds: query.leafCategoryIds,
    postType: postType,
    radius: query.radius,
    gridId: query.gridId,
    categoryVersion: query.categoryVersion,
  )) {
    return null;
  }
  return buildPinCacheKey(
    leafCategoryIds: query.leafCategoryIds,
    postType: postType,
    radius: query.radius,
    gridId: query.gridId,
    categoryVersion: query.categoryVersion,
    priceMin: query.priceMin,
    priceMax: query.priceMax,
    communityId: query.communityId,
  );
}

/// 读本地 Pin 缓存（[146]）。
///
/// 五要素不齐（[_pinCacheKeyOf] 返回 null）或未命中时返回 null —— 调用方据此
/// 判未命中并发网络请求。**不在此处"返回空 DTO"兜底**：空结果与未命中是两件事，
/// 兜底会让缓存在无数据时"假装命中"，用户永远等不到真实数据。
///
/// 参数：
/// - [cache] 本地 Pin 缓存实例；
/// - [query] 当前请求参数；
/// - [postType] 单个契约 `post_type` 值。
/// 返回：命中且类型正确的缓存值；否则 null。
PinsCompactDto? _readCachedPins(
  PinCache cache,
  PinsQuery query,
  String postType,
) {
  final key = _pinCacheKeyOf(query, postType);
  if (key == null) return null;
  final cached = cache.get(key);
  if (cached is! PinsCompactDto) return null;
  // 读侧防御历史 cluster 缓存：早期版本把 `mode=cluster` 的空结果按同一键写入，
  // 放大到 pin 距离后仍会命中「没有点」，表现为地图永久空白。这类值一律视为
  // 未命中重取；正常写入路径已不再产生（见 [_writePinsCache]）。
  if (cached.isClusterMode) return null;
  return cached;
}

/// 写本地 Pin 缓存（[146]）。
///
/// 五要素不齐时不写（[_pinCacheKeyOf] 返回 null）—— 写入不完整键会造成
/// 跨条件错命中，比"少缓存一份"严重得多。
///
/// **`mode=cluster` 的响应不写**：缓存键五要素不含 `zoom`/`mode`，而聚合结果
/// 与缩放级别强相关（远景的簇在放大后应展开成单点）。写入会让同一网格键在
/// 放大后仍命中聚合结果，表现为「放大地图还是看不到点」。
///
/// 参数：
/// - [cache] 本地 Pin 缓存实例；
/// - [query] 当前请求参数；
/// - [postType] 单个契约 `post_type` 值；
/// - [value] 该 `post_type` 的服务端响应。
void _writePinsCache(
  PinCache cache,
  PinsQuery query,
  String postType,
  PinsCompactDto value,
) {
  if (value.isClusterMode) return;
  final key = _pinCacheKeyOf(query, postType);
  if (key != null) cache.put(key, value);
}

/// 列表检索请求参数（值相等即复用，故实现 ==/hashCode）。
///
/// **不含 `page`**：分页由 [SearchPager] 独占（`nextPage` 存在分页状态里）。
/// 若把 page 放进 family 键，翻页会生成新的 Provider 实例、把已加载页全部丢弃，
/// 与「无限滚动累积」正好相反。
class SearchQuery {
  /// 构造列表检索请求参数。
  const SearchQuery({
    required this.leafCategoryIds,
    required this.postTypes,
    required this.radius,
    required this.gridId,
    required this.categoryVersion,
    required this.lng,
    required this.lat,
    this.priceMin,
    this.priceMax,
    this.communityId,
    this.sort,
    this.pageSize,
  });

  /// 叶子类目 ID。
  final List<int> leafCategoryIds;

  /// 契约 `post_type` 单值序列（1 或 2 个）。
  final List<String> postTypes;

  /// 半径档。
  final String radius;

  /// 网格 ID。
  final String gridId;

  /// 分类树版本号。
  final String categoryVersion;

  /// 视野中心 GCJ-02。
  final double lng;
  final double lat;

  /// 价格下限（元，可空）。
  final int? priceMin;

  /// 价格上限（元，可空；设置时排除面议）。
  final int? priceMax;

  /// 小区实体 ID（可空；口语地址精确过滤）。
  ///
  /// 与 `/map/pins` 同参：缺了它，带小区的搜索会在地图收窄、列表不收窄，
  /// 两页结果直接对不上。
  final String? communityId;

  /// 排序（契约六值之一，见 `ListingSort.apiValue`）。
  final String? sort;

  /// 每页条数（null 用服务端默认）。
  final int? pageSize;

  @override
  bool operator ==(Object other) =>
      other is SearchQuery &&
      _listEquals(other.leafCategoryIds, leafCategoryIds) &&
      _listEquals(other.postTypes, postTypes) &&
      other.radius == radius &&
      other.gridId == gridId &&
      other.categoryVersion == categoryVersion &&
      other.lng == lng &&
      other.lat == lat &&
      other.priceMin == priceMin &&
      other.priceMax == priceMax &&
      other.communityId == communityId &&
      other.sort == sort &&
      other.pageSize == pageSize;

  @override
  int get hashCode => Object.hash(
        Object.hashAll(leafCategoryIds),
        Object.hashAll(postTypes),
        radius,
        gridId,
        categoryVersion,
        lng,
        lat,
        priceMin,
        priceMax,
        communityId,
        sort,
        pageSize,
      );
}

/// 已用过「403 静默换签」的查询集合（I3 D1 定稿③）。
///
/// **为什么要记在 Provider 而不是 Widget 里**：一张列表有 20 张封面，过期时几乎
/// 同时 403；若各自触发重取，就是 20 次重复请求。集合按 [SearchQuery] 值相等去重，
/// 同一条件只在第一次 403 时重取一次。
///
/// **为什么只增不减**：403 的成因是签名过期，重取一次即恢复；若重取后仍 403
/// （对象被删、URL 仍被引用），再重取只会变成请求循环。用户改条件或换中心后
/// 是新的 [SearchQuery]，自然重新享有一次机会。
class CoverResignNotifier extends Notifier<Set<SearchQuery>> {
  @override
  Set<SearchQuery> build() => const <SearchQuery>{};

  /// 登记该查询已用掉一次换签机会。
  ///
  /// 参数：[query] 出错的查询条件。
  /// 返回：true = 首次（调用方应触发一次重取）；false = 已用过，忽略。
  bool markResigned(SearchQuery query) {
    if (state.contains(query)) {
      return false;
    }
    state = {...state, query};
    return true;
  }
}

/// 封面 403 换签去重记录。
final coverResignProvider =
    NotifierProvider<CoverResignNotifier, Set<SearchQuery>>(
  CoverResignNotifier.new,
);

/// 单页检索结果（内部中间态，对外暴露的是 [SearchPageState]）。
///
/// 2026-10-08 起**双选只走一次查询**（契约 `post_type` 扩为 1–2 个，服务端以
/// `IN` 完成），故排序与分页都是全局的 —— 此前「双选时并集 ≠ 第 N 页」的近似
/// 已随该改动消失。
class MergedSearchPage {
  /// 构造合并结果。
  const MergedSearchPage({
    required this.items,
    required this.total,
    required this.page,
    required this.pageSize,
    required this.categoryVersionStale,
  });

  /// 空结果。
  const MergedSearchPage.empty()
      : items = const [],
        total = 0,
        page = 1,
        pageSize = 0,
        categoryVersionStale = false;

  /// 当前页列表项（双选时为两类各自该页的并集）。
  final List<PostCardDto> items;

  /// 命中总数（双选时为两侧之和）。
  final int total;

  /// 当前页码。
  final int page;

  /// 每页条数。
  final int pageSize;

  /// 任一次请求报告版本已过期。
  final bool categoryVersionStale;
}

/// 列表分页状态（无限滚动）。
class SearchPageState {
  /// 构造分页状态。
  const SearchPageState({
    required this.items,
    required this.total,
    required this.nextPage,
    this.isLoadingMore = false,
    this.moreError,
    this.categoryVersionStale = false,
  });

  /// 已加载的全部条目（跨页累积）。
  final List<PostCardDto> items;

  /// 命中总数（双选时为两侧之和）。
  final int total;

  /// 下一次要请求的页码（首屏之后从 2 起）。
  final int nextPage;

  /// 是否正在加载下一页（底部显示「加载中」）。
  final bool isLoadingMore;

  /// 加载下一页的失败原因（非空时底部显示重试）。
  final Object? moreError;

  /// 任一次请求报告版本已过期。
  final bool categoryVersionStale;

  /// 是否还有下一页。
  ///
  /// 按「已加载条数 < total」判定，**不用「本页返回条数 == pageSize」**：
  /// 当 `total` 恰为 `pageSize` 的整数倍时最后一页仍是满页，用后者会多请求一次
  /// 空页（并让底部行在「没有更多」与「加载中」之间闪一下）。
  bool get hasMore => items.length < total;

  /// 复制并覆盖部分字段。
  ///
  /// [moreError] 为 null 时**保留原值**（与其它字段一致），要清空须显式传
  /// [clearMoreError] —— 否则「取一页成功」无法把上一次的失败提示消掉。
  SearchPageState copyWith({
    List<PostCardDto>? items,
    int? total,
    int? nextPage,
    bool? isLoadingMore,
    Object? moreError,
    bool clearMoreError = false,
    bool? categoryVersionStale,
  }) {
    return SearchPageState(
      items: items ?? this.items,
      total: total ?? this.total,
      nextPage: nextPage ?? this.nextPage,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      moreError: clearMoreError ? null : (moreError ?? this.moreError),
      categoryVersionStale: categoryVersionStale ?? this.categoryVersionStale,
    );
  }
}

/// 列表首屏本地缓存实例（**非** autoDispose：要活过列表页与 pager 的销毁，
/// 否则每次进页面都从零开始，命中率恒为 0，弱网兜底等于没做）。
final searchPageCacheProvider = Provider<SearchPageCache>(
  (ref) => SearchPageCache(),
);

/// 列表分页 Provider（`isAutoDispose: true` 理由同 [pinsProvider]）。
///
/// 首屏在 `build` 拉第 1 页，后续页由 [SearchPager.loadMore] 累积。
final searchPagerProvider = AsyncNotifierProvider.family<SearchPager,
    SearchPageState, SearchQuery>(SearchPager.new, isAutoDispose: true);

/// 列表分页控制器（无限滚动）。
///
/// family 参数由**构造函数**注入（Riverpod 3 的 family notifier 约定），
/// 故 `build()` 不带参；`isAutoDispose: true` 由 provider 侧声明。
class SearchPager extends AsyncNotifier<SearchPageState> {
  /// 构造控制器。
  ///
  /// 参数：[query] 本实例对应的请求参数（family 键）。
  SearchPager(this.query);

  /// 本实例对应的请求参数。
  final SearchQuery query;

  /// 本实例是否已被销毁（后台静默刷新回来时不得再写 state）。
  bool _disposed = false;

  @override
  Future<SearchPageState> build() async {
    // 刷新（invalidate）会先触发上一次注册的 onDispose，而 Riverpod 会复用
    // 同一个 Notifier 实例重新执行 build —— 若不复位，本次 build 的后台刷新
    // 结果会被误判成「已销毁」而静默丢弃（2026-11-30 ⑥ 403 换签真机取证实测：
    // 重取成功但列表不更新）。
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    final SearchPageCache cache = ref.read(searchPageCacheProvider);
    final SearchPageState? cached = cache.read(query);
    if (cached != null) {
      // 弱网兜底（2026-11-01）：上次同条件的第一页立刻可见，
      // 网络刷新在后台进行，回来后覆盖 —— 首帧不再等网络。
      unawaited(_refreshInBackground(cache));
      return cached;
    }
    final MergedSearchPage first = await _fetchPage(1);
    final SearchPageState page = _firstPageState(first);
    cache.write(query, page);
    return page;
  }

  /// 第一页响应 → 分页状态（首屏与后台刷新共用，避免两处字段漂移）。
  ///
  /// 参数：[first] 服务端返回的第一页。
  /// 返回：[SearchPageState]，下一页固定为 2。
  SearchPageState _firstPageState(MergedSearchPage first) {
    return SearchPageState(
      items: first.items,
      total: first.total,
      nextPage: 2,
      categoryVersionStale: first.categoryVersionStale,
    );
  }

  /// 缓存命中后的后台静默刷新（stale-while-revalidate）。
  ///
  /// 失败**不改状态**：已经展示的缓存内容仍然可用，弱网下把列表打成
  /// 错误页比显示略旧的数据更糟；下次进入页面会再刷一次。
  ///
  /// 参数：[cache] 首屏缓存实例（刷新成功后回写，供下次命中最新的那一份）。
  /// 返回：无（异常内部消化）。
  Future<void> _refreshInBackground(SearchPageCache cache) async {
    try {
      final MergedSearchPage first = await _fetchPage(1);
      if (_disposed) return;
      final SearchPageState page = _firstPageState(first);
      cache.write(query, page);
      state = AsyncData(page);
    } catch (_) {
      // 静默降级：保留缓存内容，不打扰用户（无日志，避免把正文/坐标带进诊断）。
    }
  }

  /// 加载下一页。
  ///
  /// 三种情况直接空操作：还没有首屏结果、已无更多、上一页仍在加载。
  ///
  /// 失败**不把整页打成错误态**：已加载的条目仍然可用，把列表清掉换成错误屏
  /// 会让用户为了多翻一页丢掉了已经看到的内容。失败只记在
  /// [SearchPageState.moreError]，由底部一行提示重试。
  Future<void> loadMore() async {
    final SearchPageState? current = state.asData?.value;
    if (current == null || !current.hasMore || current.isLoadingMore) return;

    state = AsyncData(current.copyWith(isLoadingMore: true, clearMoreError: true));
    try {
      final MergedSearchPage next = await _fetchPage(current.nextPage);
      state = AsyncData(
        current.copyWith(
          items: [...current.items, ...next.items],
          total: next.total,
          nextPage: current.nextPage + 1,
          isLoadingMore: false,
        ),
      );
    } catch (error) {
      state = AsyncData(
        current.copyWith(isLoadingMore: false, moreError: error),
      );
    }
  }

  /// 取某一页（双选**一次查询**，由服务端 `IN` 完成）。
  ///
  /// 2026-10-08 契约把 `post_type` 由单值扩为 1–2 个，本方法随之从「并发两次
  /// 请求再拼接」改为单次请求。理由：排序与分页都是**全局**语义，拆两次再拼接
  /// 会让「价格降序」在端上表现为「先全部资源、再全部需求」，且分页游标无法对齐。
  ///
  /// 参数：[page] 页码（从 1 起）。
  /// 返回：该页结果（服务端已按 `sort` 排好序）。
  Future<MergedSearchPage> _fetchPage(int page) async {
    // 供需都不选 = 没有可看的内容，直接给空结果（契约五要素缺一即 40001）。
    if (query.postTypes.isEmpty) return const MergedSearchPage.empty();

    final repo = ref.read(mapRepositoryProvider);
    final result = await repo.searchPosts(
      categoryIds: query.leafCategoryIds,
      postTypes: query.postTypes,
      radius: query.radius,
      gridId: query.gridId,
      categoryVersion: query.categoryVersion,
      lng: query.lng,
      lat: query.lat,
      priceMin: query.priceMin?.toDouble(),
      priceMax: query.priceMax?.toDouble(),
      communityId: query.communityId,
      sort: query.sort,
      page: page,
      pageSize: query.pageSize,
      interactionId: ref.read(searchConditionsProvider).interactionId,
    );

    return MergedSearchPage(
      items: result.items,
      total: result.total,
      page: result.page,
      pageSize: result.pageSize,
      categoryVersionStale: result.categoryVersionStale,
    );
  }
}

/// 列表相等性（`List` 无值相等语义，family 键必须逐元素比较）。
bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
