/// 列表页（PRD §6.4.3 / §10.1）。
///
/// **与地图页共享当前条件**：两页都读 `effectiveFilterProvider`（生效条件投影），
/// 在列表页改了范围或分类，切回地图立刻生效。PRD §10.1 明确要求，否则会出现
/// 「地图 3 个 Pin、列表 12 条」这种用户一眼看得见的不一致。
///
/// **筛选面板改为按需展开**（右上 ⋮）：地图页的浮层与列表页的常驻面板原本是
/// 两套形状不同的筛选体系，观感上像两个产品；本轮统一为同一条条件带。
///
/// **本期不做的四项**（说明文档 M4-3 已记录范围与原因）：收藏星标（依赖账号）、
/// 实名/资质小标（依赖 §6.9 信任体系）、「联系 TA」按钮（联系中转页尚未实现，
/// 放了会跳占位屏）、位置文案（需逆地理编码，依赖高德 Key）。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/cache/grid_id.dart';
import '../../core/network/api_error_code.dart';
import '../../core/network/api_exception.dart';
import '../../core/text/distance_label.dart';
import '../../core/time_format.dart';
import '../../core/ui/empty_state_view.dart';
import '../../design_tokens.dart';
import '../../domain/category_tree.dart';
import '../../domain/listing.dart';
import '../../domain/listing_category.dart';
// 色与图标已迁至 style 扩展（详细设计 §10.4.1）。
import '../../domain/listing_category_style.dart';
import '../../domain/listing_detail.dart';
import '../../router/app_router.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/category_glyph.dart';
import '../../widgets/fade_in.dart';
import '../../widgets/pressable.dart';
import '../location/location_center.dart';
import 'condition_band.dart';
import 'discovery_filter.dart';
import 'discovery_providers.dart';
import 'discovery_query.dart';
import 'effective_filter_provider.dart';
import 'filter_panel.dart';
import 'listing_sort.dart';
import 'location_panel.dart';
import 'map_dto.dart';
import 'search_conditions.dart';
import 'voice_search_sheet.dart';

/// 列表渲染打点的节流时间戳（仅 kDebugMode 使用，release 下不参与逻辑）。
int _kLastSearchUiLogMs = 0;

class ListScreen extends ConsumerWidget {
  const ListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 探索数据源：真后端 `/posts/search`（[126] 前端段；此前读本地 mock 样例）。
    // 请求参数全部来自生效条件投影 —— 与地图页同一份，本页不再自己回落。
    final effective = ref.watch(effectiveFilterProvider);
    final sort = ref.watch(listingSortProvider);
    final center = ref.watch(locationCenterProvider);
    // 搜索锚点优先：与地图用同一中心，否则同条件两页会圈出不同网格。
    final double lat = effective.anchorLat ?? center.lat;
    final double lng = effective.anchorLng ?? center.lng;
    final query = SearchQuery(
      leafCategoryIds: effective.leafCategoryIds,
      postTypes: postTypesFor(effective.supplyDemand),
      radius: toApiRadius(effective.radius),
      // 列表页没有视口，网格取参考中心 —— 与服务端「按网格 + 半径扩邻域」的
      // 过滤方式一致（半径决定往外扩几圈）。
      gridId: gridIdOf(lng, lat),
      categoryVersion: categoryTreeVersion,
      lng: lng,
      lat: lat,
      priceMin: effective.priceMin,
      priceMax: effective.priceMax,
      communityId: effective.communityId,
      sort: sort.apiValue,
    );
    final pageAsync = ref.watch(searchPagerProvider(query));
    // 弱网兜底（2026-11-01）：换成新条件后首帧还没有数据时，先接着展示上一份
    // 成功结果 + 顶部进度条，而不是整屏空白转圈（实测弱网下这一段要数秒）。
    final SearchPageState? fallback = pageAsync.isLoading
        ? ref.read(searchPageCacheProvider).mostRecent
        : null;
    if (kDebugMode) {
      // 列表首屏耗时的「渲染段」打点（2026-11-01）：与 [SEARCH] 网络段对照，
      // 差值即「响应已到但页面还没出列表」的耗时。500ms 节流避免 build 刷屏。
      pageAsync.whenData((page) {
        final int now = DateTime.now().millisecondsSinceEpoch;
        if (now - _kLastSearchUiLogMs > 500) {
          _kLastSearchUiLogMs = now;
          debugPrint(
            '[SEARCH-UI] total=${page.total} '
            'at=${DateTime.now().toIso8601String()}',
          );
        }
      });
    }

    /// 打开底部筛选面板（与地图页同一份 [FilterPanel]）。
    ///
    /// 参数：[locationView] 是否直接进入位置视图（空态「换个位置找」）。
    /// 返回：无（面板由底部弹层承载）。
    void openFilter({bool locationView = false}) {
      showAppSheet<void>(
        context: context,
        // 与地图页浮层一致：不压暗背后内容，用户仍能看见当前结果。
        barrierColor: Colors.transparent,
        builder: (sheetContext) => Padding(
          // 弹层默认不随键盘避让：位置视图有输入框，不抬起来会被键盘盖住。
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
          ),
          child: SafeArea(
            top: false,
            child: FilterPanel(
              elevated: false,
              initialLocationView: locationView,
              // 选好位置就关掉弹层，结果区立刻按新圆心刷新。
              onAnchorApplied: () => Navigator.of(sheetContext).pop(),
            ),
          ),
        ),
      );
    }

    /// 封面 403（签名过期）时静默重取一次（I3 D1 定稿③）。
    ///
    /// 参数：无 —— 固定作用于当前查询 [query]。
    /// 返回：无。首次触发 `invalidate`；同一条件再来 403 直接忽略，
    ///   避免「403 → 重取 → 又 403」的请求循环。
    void onCoverForbidden() {
      if (!ref.read(coverResignProvider.notifier).markResigned(query)) {
        return;
      }
      ref.invalidate(searchPagerProvider(query));
    }

    return Scaffold(
      backgroundColor: Color(AppColors.background),
      appBar: _buildAppBar(context),
      body: Column(
        children: [
          // 固定搜索栏 + 动态 chip 栏：与地图页同款，切页后这次搜索继续有效（R19）。
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              AppSpacing.xs,
            ),
            child: ConditionBand(
              onFilter: () => openFilter(),
              onVoice: () =>
                  showVoiceSearchSheet(context, anchorLat: lat, anchorLng: lng),
              onSubmit: (text) => ref
                  .read(searchConditionsProvider.notifier)
                  .submit(text: text, currentLat: lat, currentLng: lng),
              onRetry: () => ref
                  .read(searchConditionsProvider.notifier)
                  .submit(
                    text: ref.read(searchConditionsProvider).queryText,
                    retry: true,
                  ),
            ),
          ),
          _SortBar(count: (pageAsync.asData?.value ?? fallback)?.total),
          const Divider(height: 1),
          Expanded(
            child: _buildBody(
              ref,
              pageAsync,
              query,
              fallback: fallback,
              onChangeCenter: () => openFilter(locationView: true),
              onCoverForbidden: onCoverForbidden,
            ),
          ),
        ],
      ),
    );
  }

  /// 结果区三态（loading / error / data）。
  ///
  /// 空态与加载态必须分开：空结果要回显筛选条件并提供「扩大到全城」，
  /// 而加载中是等数据 —— 两者都画成空白时，用户会把「还没回来」读成「没有内容」。
  ///
  /// [fallback] 是「切换条件后新数据尚未返回」时用来顶住屏幕的上一份结果
  /// （2026-11-01 弱网兜底）：此时顶部显示进度条，列表保持可见，
  /// 新结果到达即替换 —— 既不让用户空等，也不把旧结果当成新条件的结论。
  Widget _buildBody(
    WidgetRef ref,
    AsyncValue<SearchPageState> async,
    SearchQuery query, {
    SearchPageState? fallback,
    required VoidCallback onChangeCenter,
    required VoidCallback onCoverForbidden,
  }) {
    final page = async.asData?.value ?? fallback;
    // 首屏失败（无任何可展示数据）才整屏报错；刷新失败但有旧数据时保留列表，
    // 只在顶部加一条可点击重试的提示条 —— 把已看到的卡片清掉是更糟的体验。
    if (async.hasError && !async.isLoading && page == null) {
      return _LoadFailedState(
        error: asApiException(async.error!),
        onRetry: () => ref.invalidate(searchPagerProvider(query)),
      );
    }
    if (page == null) {
      // 首屏用骨架而不是转圈：转圈会把「慢」感知成「卡」（详设 §15.3）。
      return const _ListingSkeletonList();
    }
    if (page.items.isEmpty) {
      // 空态只在本轮已返回时给：否则会把「还在刷新」误读成「没有内容」。
      return async.asData != null
          ? _EmptyState(onChangeCenter: onChangeCenter)
          : const _ListingSkeletonList();
    }
    // 首屏骨架 → 内容的 180ms 淡入（U-09）；分页追加另由 [_ListingList] 处理。
    final Widget list = FadeIn(
      child: _ListingList(
        cards: page.items,
        hasMore: page.hasMore,
        isLoadingMore: page.isLoadingMore,
        moreError: page.moreError,
        onCoverForbidden: onCoverForbidden,
        // 读 notifier 而非 watch：翻页是命令、不是渲染输入。
        onLoadMore: () =>
            ref.read(searchPagerProvider(query).notifier).loadMore(),
      ),
    );
    // 刷新失败但旧结果还在：顶部一条可点重试的提示，列表保持可见。
    if (async.hasError && !async.isLoading) {
      return Column(
        children: [
          _StaleBanner(
            onRetry: () => ref.invalidate(searchPagerProvider(query)),
          ),
          Expanded(child: list),
        ],
      );
    }
    if (async.asData == null) {
      return Column(
        children: [
          const LinearProgressIndicator(minHeight: 2),
          Expanded(child: list),
        ],
      );
    }
    return list;
  }

  /// 顶部栏（PRD §6.4.3：标题 + 地图视图跳转）。
  ///
  /// 搜索栏与筛选入口都在下方常驻（[ConditionBand]），这里不再放搜索/漏斗
  /// 图标 —— 两处入口会让用户以为有两个搜索框。
  PreferredSizeWidget _buildAppBar(BuildContext context) {
    return AppBar(
      toolbarHeight: 48,
      backgroundColor: Color(AppColors.surface),
      elevation: 0,
      title: Text(
        '附近信息',
        style: TextStyle(
          fontSize: AppTypeScale.h3.size,
          fontWeight: FontWeight.w600,
          color: Color(AppColors.textPrimary),
        ),
      ),
      actions: [
        TextButton.icon(
          // go 而非 push：地图与列表是同一层级的两个视图，push 会让返回栈
          // 累积成「地图→列表→地图→列表」，用户连按返回要按很多次才退出。
          onPressed: () => context.go(AppRoutes.home),
          icon: Icon(
            Icons.map_outlined,
            size: 18,
            color: Color(AppColors.primary),
          ),
          label: Text(
            '地图',
            style: TextStyle(
              fontSize: AppTypeScale.small.size,
              color: Color(AppColors.primary),
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
      ],
    );
  }
}

/// 结果行：命中数 + 排序五档。
///
/// 命中数从条件带移到本行：搜索栏/筛选栏只负责条件，结果数字归结果区，
/// 两处职责不再混在一起。
class _SortBar extends ConsumerWidget {
  const _SortBar({this.count});

  /// 命中数；null 表示取数未完成。
  final int? count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(listingSortProvider);

    return Container(
      color: Color(AppColors.surface),
      padding: const EdgeInsets.only(
        left: AppSpacing.md,
        right: AppSpacing.md,
        bottom: AppSpacing.sm,
      ),
      child: Row(
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 64),
            child: Text(
              count == null ? '—' : '$count 条结果',
              style: TextStyle(
                fontSize: AppTypeScale.small.size,
                fontWeight: FontWeight.w600,
                color: Color(AppColors.textPrimary),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              // 排序档位反向排列（末尾在右）时会与视觉顺序不符，故保持正序。
              child: Row(
                children: ListingSort.values.map((s) {
                  return Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.sm),
                    child: _SortChip(
                      sort: s,
                      selected: s == current,
                      onTap: () =>
                          ref.read(listingSortProvider.notifier).set(s),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SortChip extends StatelessWidget {
  const _SortChip({
    required this.sort,
    required this.selected,
    required this.onTap,
  });

  final ListingSort sort;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        // 视觉高 28，靠上下透明 padding 补到 44 命中区（iOS HIG 下限）。
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          sort.label,
          style: TextStyle(
            fontSize: AppTypeScale.small.size,
            // 选中态同时改颜色与字重：只改颜色在色觉障碍下不可辨，
            // 只改字重则在小字号下差异过弱。
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected
                ? Color(AppColors.primary)
                : Color(AppColors.textSecondary),
          ),
        ),
      ),
    );
  }
}

/// 列表 + 无限滚动底部行。
class _ListingList extends StatefulWidget {
  const _ListingList({
    required this.cards,
    required this.hasMore,
    required this.isLoadingMore,
    required this.moreError,
    required this.onLoadMore,
    required this.onCoverForbidden,
  });

  final List<PostCardDto> cards;
  final bool hasMore;
  final bool isLoadingMore;
  final Object? moreError;
  final VoidCallback onLoadMore;

  /// 封面 403（签名过期）回调：由 [ListScreen] 做「每条件一次」去重后重取。
  final VoidCallback onCoverForbidden;

  @override
  State<_ListingList> createState() => _ListingListState();
}

class _ListingListState extends State<_ListingList> {
  /// 追加进来、尚未首次显示的卡片 ID。
  ///
  /// 只在「长度变长」时登记；首次渲染不放进来（首屏由骨架淡入接管，
  /// U-09 要求两者不叠加）。元素首次被构建后即移除，滚动出去再回来不重播。
  final Set<int> _pendingFadeIds = <int>{};

  @override
  void didUpdateWidget(covariant _ListingList oldWidget) {
    super.didUpdateWidget(oldWidget);
    final List<PostCardDto> oldCards = oldWidget.cards;
    final List<PostCardDto> newCards = widget.cards;
    if (newCards.length <= oldCards.length) return;
    for (int i = oldCards.length; i < newCards.length; i++) {
      _pendingFadeIds.add(newCards[i].id);
    }
  }

  @override
  Widget build(BuildContext context) {
    // ListView.builder 而非 ListView(children:)：结果集可能很大，
    // 后者会一次性构建全部卡片。
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        // 提前一屏触发：等真的滚到底再加载，用户必然看到一次空等。
        if (notification.metrics.extentAfter < _loadMoreTriggerExtent &&
            widget.hasMore &&
            !widget.isLoadingMore) {
          widget.onLoadMore();
        }
        // 返回 false：继续向上冒泡，不吞掉滚动通知。
        return false;
      },
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        // 多一项承载底部行（加载中 / 没有更多 / 失败重试）。
        itemCount: widget.cards.length + 1,
        itemBuilder: (context, i) {
          if (i == widget.cards.length) {
            return _LoadMoreRow(
              hasMore: widget.hasMore,
              isLoadingMore: widget.isLoadingMore,
              hasError: widget.moreError != null,
              onRetry: widget.onLoadMore,
            );
          }
          final PostCardDto card = widget.cards[i];
          final Widget item = _ListingCard(
            card: card,
            onCoverForbidden: widget.onCoverForbidden,
          );
          if (_pendingFadeIds.remove(card.id)) {
            return FadeIn(key: ValueKey<int>(card.id), child: item);
          }
          return item;
        },
      ),
    );
  }
}

/// 触底加载的提前量（逻辑像素）：约半屏，兼顾「提前」与「不乱发请求」。
const double _loadMoreTriggerExtent = 400;

/// 无限滚动底部行。
class _LoadMoreRow extends StatelessWidget {
  const _LoadMoreRow({
    required this.hasMore,
    required this.isLoadingMore,
    required this.hasError,
    required this.onRetry,
  });

  final bool hasMore;
  final bool isLoadingMore;
  final bool hasError;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    if (hasError) {
      // 只有「下一页失败」会走到这里；上面已加载的条目保持可见，不清屏。
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
        child: Center(
          child: TextButton(
            onPressed: onRetry,
            child: const Text('这一页没加载出来，点击重试'),
          ),
        ),
      );
    }
    if (isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (!hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
        child: Center(
          child: Text(
            '没有更多了',
            style: TextStyle(
              fontSize: AppTypeScale.caption.size,
              color: Color(AppColors.textPlaceholder),
            ),
          ),
        ),
      );
    }
    // 还有下一页但尚未触发加载：留出与底部行等高的空白，
    // 避免加载完成时列表高度突变把滚动位置顶回去。
    return const SizedBox(height: AppSpacing.xl);
  }
}

/// 卡片图位宽高比。J38 只允许 1:1 / 4:3 / 16:9，列表通栏取最宽的 16:9
/// （390 宽屏 → 358×201）。与 I2 设计稿（2026-11-29）冻结值一致。
const double _kCardCoverAspect = 16 / 9;

/// 卡片光影（elevation/card）。参数取自 Token 真源 [AppElevation]，不写字面值。
///
/// 返回：可直接用于 [BoxDecoration.boxShadow] 的阴影列表。
List<BoxShadow> _cardShadows() {
  return [
    BoxShadow(
      color: Color(
        AppElevation.card.argb,
      ).withValues(alpha: AppElevation.card.opacity),
      offset: Offset(AppElevation.card.dx, AppElevation.card.dy),
      blurRadius: AppElevation.card.blur,
    ),
  ];
}

/// 列表卡片（PRD §6.4.3；I2 设计稿 2026-11-29）。
///
/// 结构：16:9 图位通栏 + 44 分类徽标 + 定高槽位。图位无封面时用同高的
/// 「主色浅底 + 类目字形」头图，有图 / 无图混排不塌陷（I0 定稿补偿项 C-1）。
///
/// 数据来自 `/posts/search` 的 `PostCard`：距离由服务端算好随卡片下发
/// （`distance_m`，2026-10-08 起一律下发），故本卡不必再持有基准中心。
class _ListingCard extends StatelessWidget {
  const _ListingCard({required this.card, required this.onCoverForbidden});

  final PostCardDto card;

  /// 封面 403 回调（签名过期重签用），透传给 [_CardCover]。
  final VoidCallback onCoverForbidden;

  @override
  Widget build(BuildContext context) {
    // 大类由叶子 ID 查分类树（不做算术推导）；查不到为 null，色块走中性态
    // ——§16.4 版本落后是预期内状态，不应把该条丢弃。
    final ListingCategory? category = topCategoryOf(card.leafCategoryId ?? -1);
    final SupplyDemand supplyDemand = supplyDemandFromApi(card.type);
    final String? priceLabel = formatPriceLabel(card.price, card.priceUnit);
    // 数字价与单位分开渲染（22 / 11）是为了 G3 的层级比；文案仍由
    // formatPriceLabel 唯一拼装，这里只按首个空格切开，不另写格式化规则。
    final List<String> priceParts =
        priceLabel?.split(' ') ?? const <String>[];
    final String? age = card.publishAt == null
        ? null
        : formatRelativeAge(card.publishAt!);
    final String? distanceText = card.distanceM == null
        ? null
        : distanceLabel(card.distanceM!.toDouble());
    final List<String> meta = [?distanceText, ?age];
    final List<String> breadcrumb = [
      if (category != null) category.label,
      supplyDemand.label,
    ];
    final CompletenessLevel completeness = CompletenessLevel.fromApi(
      card.completenessLevel,
    );

    return _PressableCard(
      onTap: () => context.push('/detail/${card.id}'),
      semanticLabel: '${card.title}，查看详情',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardCover(
            card: card,
            category: category,
            onForbidden: onCoverForbidden,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.lg,
              AppSpacing.lg,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _CategoryBadge(
                  category: category,
                  supplyDemand: supplyDemand,
                  leafCategoryId: card.leafCategoryId,
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 标题槽位定高 40（2 行 × 20）：长标题不把下方元素推走（J15）。
                      SizedBox(
                        height: 40,
                        child: Text(
                          card.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppTypeScale.h3.size,
                            fontWeight: FontWeight.w600,
                            color: Color(AppColors.textPrimary),
                            height: 20 / 15,
                          ),
                        ),
                      ),
                      // 价格槽位定高 32：数字价与「面议」同高，切换不跳版。
                      SizedBox(
                        height: 32,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              priceParts.isEmpty ? '面议' : priceParts.first,
                              style: TextStyle(
                                fontSize: AppTypeScale.h1.size,
                                fontWeight: FontWeight.w600,
                                // 价格用强调色而非分类色：分类色已由左侧徽标
                                // 承担，两处同色会让价格读成分类的附属信息。
                                color: Color(AppColors.accent),
                              ),
                            ),
                            if (priceParts.length > 1) ...[
                              const SizedBox(width: AppSpacing.xs),
                              Text(
                                priceParts.skip(1).join(' '),
                                style: TextStyle(
                                  fontSize: AppTypeScale.caption.size,
                                  color: Color(AppColors.textSecondary),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      // 元信息槽位定高 16。
                      SizedBox(
                        height: 16,
                        child: Text(
                          meta.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppTypeScale.caption.size,
                            color: Color(AppColors.textSecondary),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      SizedBox(
                        height: 16,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                // 面包屑本应两级（PRD §6.4.3），二级分类属
                                // §7.4.1 模板字段，尚未建模。先出一级，
                                // 二级到位后在此处补 ' / 二级名'。
                                breadcrumb.join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: AppTypeScale.caption.size,
                                  color: Color(AppColors.textSecondary),
                                ),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            _CompletenessTag(level: completeness),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 可按下卡片：整卡命中 + 按下反馈（U-04 的 [Pressable] 统一实现）。
///
/// 用 [Pressable] 而不是 InkWell 的原因：卡内是图片 + 自定义圆角容器，
/// 水波纹会被裁掉或压在图片下看不见；缩放与覆盖层能同时作用于图片与文字。
class _PressableCard extends StatelessWidget {
  const _PressableCard({
    required this.child,
    required this.onTap,
    required this.semanticLabel,
  });

  /// 卡片内容。
  final Widget child;

  /// 点击回调（跳详情）。
  final VoidCallback onTap;

  /// 读屏名称。
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      child: Pressable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        semanticLabel: semanticLabel,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Color(AppColors.surface),
            borderRadius: BorderRadius.circular(AppRadius.xl),
            boxShadow: _cardShadows(),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// 卡片图位：有封面加载网络图，无封面 / 加载中 / 失败都回落同高头图。
///
/// 有状态的原因只为一件事：**图片失败最多自动重试 1 次**（I3 D1 ⑤），
/// 重试靠换 [ValueKey] 重建 [Image] 实现 —— 不能改 URL 参数，那会破坏
/// OSS 签名（`x-oss-process` 已参与签名，拼接即 403）。
class _CardCover extends StatefulWidget {
  const _CardCover({
    required this.card,
    required this.category,
    required this.onForbidden,
  });

  /// 列表卡片数据。
  final PostCardDto card;

  /// 一级大类；null = 分类树版本落后。
  final ListingCategory? category;

  /// 403（签名过期）回调，由上层按「每个查询条件一次」去重。
  final VoidCallback onForbidden;

  @override
  State<_CardCover> createState() => _CardCoverState();
}

class _CardCoverState extends State<_CardCover> {
  /// 重建计数：自增即换 Key，触发一次重新请求。
  int _attempt = 0;

  /// 是否已用掉自动重试。
  bool _retried = false;

  @override
  Widget build(BuildContext context) {
    final Widget placeholder = _CoverPlaceholder(
      category: widget.category,
      leafCategoryId: widget.card.leafCategoryId,
    );
    final String? url = widget.card.coverUrl;
    // 只认 http(s)：契约允许历史数据是 OSS 对象键，交给 Image.network 会抛
    // 「无法解析 URI」，这里显性降级为占位而不是让卡片崩掉。
    final bool loadable = url != null &&
        (url.startsWith('http://') || url.startsWith('https://'));
    return AspectRatio(
      aspectRatio: _kCardCoverAspect,
      child: !loadable
          ? placeholder
          : Image.network(
              url,
              // 失败重试时换 Key 才重建图片流；URL 本身必须原样（签名不可改）。
              key: ValueKey<String>('cover:$url#$_attempt'),
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              errorBuilder: (context, error, stackTrace) {
                _handleLoadError(error);
                return const _CoverFailedPlaceholder();
              },
              frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                if (wasSynchronouslyLoaded || frame != null) return child;
                return const _CoverSkeleton();
              },
            ),
    );
  }

  /// 图片加载失败分流：403 走静默重签，其余自动重试 1 次后落失败占位。
  ///
  /// 参数：[error] 图片流抛出的错误。
  /// 返回：无。
  void _handleLoadError(Object error) {
    if (error is NetworkImageLoadException && error.statusCode == 403) {
      // 签名过期：交给上层重取一次（同条件去重）。不在本帧直接调用，
      // 因为 errorBuilder 在构建/布局期执行，就地改 Provider 会报错。
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.onForbidden());
      return;
    }
    if (_retried) {
      return;
    }
    _retried = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _attempt++);
    });
  }
}

/// 封面加载失败占位（I3 ⑤/⑥）。
///
/// 与 [_CoverPlaceholder]（「待补封面」）**必须区分文案与色相**：网络/签名坏了
/// 不等于这条没图，混写会让用户误判供给质量，或对着「没图」反复刷新。
class _CoverFailedPlaceholder extends StatelessWidget {
  const _CoverFailedPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        // 由语义色派生浅底（与 _StaleBanner 同法），不新增字面色值。
        color: Color(AppColors.error).withValues(alpha: 0.06),
        border: Border(
          top: BorderSide(color: Color(AppColors.error), width: 4),
        ),
      ),
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.broken_image_outlined,
              size: 56,
              color: Color(AppColors.errorText),
            ),
            const SizedBox(width: AppSpacing.md),
            Text(
              '封面加载失败',
              style: TextStyle(
                fontSize: AppTypeScale.small.size,
                fontWeight: FontWeight.w600,
                color: Color(AppColors.errorText),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 无图头图（C-1）：主色浅底 + 4px 主色顶边 + 56px 类目字形 + 12px 文案。
class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder({
    required this.category,
    required this.leafCategoryId,
  });

  /// 一级大类；null 时走中性字形。
  final ListingCategory? category;

  /// 叶子类目 ID，用于取「叶子 → 二级 → 一级」字形。
  final int? leafCategoryId;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Color(AppColors.primaryLight),
        border: Border(
          top: BorderSide(color: Color(AppColors.primary), width: 4),
        ),
      ),
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CategoryGlyph(
              iconId: midCategoryIconIdFor(
                leafCategoryId: leafCategoryId,
                topCategory: category,
              ),
              fallbackIcon:
                  l2CategoryIcon(leafCategoryId) ??
                  category?.icon ??
                  Icons.place,
              size: 56,
              color: Color(AppColors.primaryDark),
            ),
            const SizedBox(width: AppSpacing.md),
            Text(
              '待补封面',
              style: TextStyle(
                fontSize: AppTypeScale.small.size,
                fontWeight: FontWeight.w600,
                color: Color(AppColors.primaryDark),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 封面加载中的骨架块（与真实图位同尺寸，落图不跳动）。
class _CoverSkeleton extends StatelessWidget {
  const _CoverSkeleton();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(color: Color(AppColors.border));
  }
}

/// 完整度三档小标（与详情页同一映射，不另建色表）。
class _CompletenessTag extends StatelessWidget {
  const _CompletenessTag({required this.level});

  /// 完整度档位。
  final CompletenessLevel level;

  @override
  Widget build(BuildContext context) {
    final (int dot, int textColor) = switch (level) {
      CompletenessLevel.green => (AppColors.success, AppColors.successText),
      CompletenessLevel.yellow => (AppColors.warning, AppColors.warningText),
      CompletenessLevel.red => (AppColors.error, AppColors.errorText),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: Color(dot), shape: BoxShape.circle),
        ),
        const SizedBox(width: AppSpacing.xs),
        Text(
          level.label,
          style: TextStyle(
            fontSize: AppTypeScale.caption.size,
            color: Color(textColor),
          ),
        ),
      ],
    );
  }
}

/// 首屏骨架（3 卡）：几何与真实卡一致，数据落位时不跳动（J42）。
class _ListingSkeletonList extends StatelessWidget {
  const _ListingSkeletonList();

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      // 骨架期不允许滚动：滚动到不存在的卡片会让用户以为内容在闪。
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      itemCount: 3,
      itemBuilder: (context, index) => const _SkeletonCard(),
    );
  }
}

/// 单张骨架卡：图位 + 徽标 + 标题两行 + 价格 + 元信息。
class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Color(AppColors.surface),
          borderRadius: BorderRadius.circular(AppRadius.xl),
          boxShadow: _cardShadows(),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AspectRatio(
              aspectRatio: _kCardCoverAspect,
              child: ColoredBox(color: Color(AppColors.border)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.md,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Color(AppColors.border),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _SkeletonBar(widthFactor: 0.86),
                        SizedBox(height: AppSpacing.sm),
                        _SkeletonBar(widthFactor: 0.62),
                        SizedBox(height: AppSpacing.md),
                        _SkeletonBar(widthFactor: 0.38, height: 24),
                        SizedBox(height: AppSpacing.md),
                        _SkeletonBar(widthFactor: 0.54),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 骨架条（宽度按可用宽度比例，避免写死像素）。
class _SkeletonBar extends StatelessWidget {
  const _SkeletonBar({required this.widthFactor, this.height = 12});

  /// 占可用宽度的比例（0–1）。
  final double widthFactor;

  /// 条高，默认 12。
  final double height;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: widthFactor,
        child: Container(
          height: height,
          decoration: BoxDecoration(
            color: Color(AppColors.border),
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
        ),
      ),
    );
  }
}

/// 刷新失败但列表还在时的提示条：保留已加载卡，点击重试（不清屏）。
class _StaleBanner extends StatelessWidget {
  const _StaleBanner({required this.onRetry});

  /// 重试回调。
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Color(AppColors.warning).withValues(alpha: 0.12),
      child: InkWell(
        onTap: onRetry,
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.wifi_off,
                size: 16,
                color: Color(AppColors.warningText),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                '网络不可用 · 显示上次内容，点击重试',
                style: TextStyle(
                  fontSize: AppTypeScale.caption.size,
                  color: Color(AppColors.warningText),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 列表加载失败态（与空态分开：失败要能重试，空结果要能放宽条件）。
class _LoadFailedState extends StatelessWidget {
  const _LoadFailedState({required this.error, required this.onRetry});

  /// 归一后的 API 异常，用于区分「没网」与业务错误。
  final ApiException error;

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    // 网络失败用离线插画；其余错误保持中性图标，避免把业务错误画成「没网」。
    final bool offline = error.code == ApiErrorCode.networkFailure;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (offline)
            const EmptyIllustration(
              asset: 'assets/illustrations/storyset/offline.svg',
              maxWidth: 220,
            )
          else
            Icon(
              Icons.cloud_off,
              size: 48,
              color: Color(AppColors.textPlaceholder),
            ),
          const SizedBox(height: AppSpacing.md),
          Text(
            '信息加载失败',
            style: TextStyle(
              fontSize: AppTypeScale.body.size,
              color: Color(AppColors.textSecondary),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}

/// 左侧分类色块（PRD §6.4.3：大类色方块 + 资源/需求态图标）。
///
/// 与地图 Marker 同一套配色规则（§6.4.2）：资源＝分类色实心配白图标，
/// 需求＝浅底配分类深色图标。两处若各自定义，用户在地图上认得的颜色
/// 到列表里对不上。
class _CategoryBadge extends StatelessWidget {
  const _CategoryBadge({
    required this.category,
    required this.supplyDemand,
    this.leafCategoryId,
  });

  /// 一级大类；null = 本地分类树查不到（版本落后，§16.4 预期内状态）。
  /// 此时走中性配色而**不丢弃该条** —— 丢一条会让用户以为平台没有这条信息。
  final ListingCategory? category;

  /// 叶子类目 ID（`PostCard.leaf_category_id`），用于取二级字形。
  ///
  /// 二级图标比一级更能说明「这条在做什么」（PRD §6.4.2 的选型动机），
  /// 列表卡与地图 Pin 共用同一份映射，两处字形必须一致。
  final int? leafCategoryId;

  final SupplyDemand supplyDemand;

  @override
  Widget build(BuildContext context) {
    final isSupply = supplyDemand == SupplyDemand.supply;
    final Color? accent = category?.color;
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: isSupply && accent != null
            ? accent
            : Color(AppColors.background),
        // 圆形底盘（I2 设计稿：与地图 Pin / 详情圆标同一形状语言）。
        borderRadius: BorderRadius.circular(AppRadius.full),
        border: isSupply && accent != null
            ? null
            : Border.all(color: accent ?? Color(AppColors.border), width: 1.5),
      ),
      child: CategoryGlyph(
        // 叶子 → 二级 → 一级（分类树落后时的三级降级，与地图 Pin 同序）。
        iconId: midCategoryIconIdFor(
          leafCategoryId: leafCategoryId,
          topCategory: category,
        ),
        fallbackIcon: l2CategoryIcon(leafCategoryId) ?? category?.icon ?? Icons.place,
        size: 24,
        // 需求态/中性态用深色：分类原色在浅灰底上对比度不足
        // （design_tokens.dart:74）。
        color: isSupply && accent != null
            ? Color(AppColors.surface)
            : (category?.deepColor ?? Color(AppColors.textSecondary)),
      ),
    );
  }
}

/// 空态（PRD §6.4.4）。
///
/// 本期只做静态空态。§6.4.4 的 S2 动态蜂窝半径引擎与 30 秒分层兜底属
/// Batch2，此处不实现 —— 做半套（比如只做自动扩圈不做兜底文案）会让用户
/// 看到范围莫名其妙变了却没有任何解释。
class _EmptyState extends ConsumerWidget {
  const _EmptyState({required this.onChangeCenter});

  /// 「换个位置找」：打开位置视图。
  final VoidCallback onChangeCenter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final effective = ref.watch(effectiveFilterProvider);
    final bool hasFix = ref.watch(locationFixProvider) != null;
    final String summary = effective.chips.map((c) => c.label).join(' · ');
    // 放宽一档：1/3km 先到 5km（最常见的一步），再往上只能到全城。
    final (String widenLabel, SearchRadius? widenTarget) = switch (
      effective.radius
    ) {
      SearchRadius.km1 || SearchRadius.km3 => ('放宽到 5km', SearchRadius.km5),
      SearchRadius.km5 || SearchRadius.km10 => ('扩大到全城', SearchRadius.city),
      SearchRadius.city => ('', null),
    };
    final String title = effective.radius == SearchRadius.city
        ? '全城也没有找到'
        : '${effective.radius.label} 内没有找到';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            EmptyIllustration(
              // 有筛选条件时是「这组条件没有」，否则是「这一带还没有信息」。
              asset: summary.isNotEmpty
                  ? 'assets/illustrations/storyset/zero-result.svg'
                  : 'assets/illustrations/storyset/empty-list.svg',
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              title,
              style: TextStyle(
                fontSize: AppTypeScale.body.size,
                color: Color(AppColors.textSecondary),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              // 空结果最常见的原因是范围太小或圆心不准；只说「没有信息」
              // 会让用户以为平台没内容。
              '可能是这一带确实没有，也可能是圆心不够准。两个都试试：',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppTypeScale.caption.size,
                color: Color(AppColors.textSecondary),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widenTarget != null) ...[
                  OutlinedButton(
                    onPressed: () => ref
                        .read(searchConditionsProvider.notifier)
                        .setRadius(widenTarget),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Color(AppColors.primary),
                      side: const BorderSide(color: Color(AppColors.primary)),
                    ),
                    child: Text(widenLabel),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                ],
                ElevatedButton.icon(
                  onPressed: onChangeCenter,
                  icon: const Icon(Icons.place_outlined, size: 16),
                  label: const Text('换个位置找'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Color(AppColors.primary),
                    foregroundColor: Color(AppColors.surface),
                    elevation: 0,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              // 回显圆心：空结果时用户最需要知道「到底在按哪里搜」。
              '当前圆心：${currentCenterLabel(effective: effective, hasFix: hasFix)}',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppTypeScale.caption.size,
                color: Color(AppColors.textPlaceholder),
              ),
            ),
            if (summary.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                '当前筛选：$summary',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: AppTypeScale.caption.size,
                  color: Color(AppColors.textPlaceholder),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 发布时间的相对文案（实现见 `core/time_format.dart` 唯一实现处，
/// 「我的发布」卡片副标题为第二消费方，按编码规范 §1.1 上浮）。
