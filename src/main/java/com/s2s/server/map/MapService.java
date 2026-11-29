package com.s2s.server.map;

import com.s2s.server.category.CategoryService;
import com.s2s.server.common.constants.NfrApi;
import com.s2s.server.common.constants.NfrCache;
import com.s2s.server.common.constants.NfrMatch;
import com.s2s.server.common.constants.NfrPerf;
import com.s2s.server.common.dto.AuthorBrief;
import com.s2s.server.common.error.BizException;
import com.s2s.server.common.error.ErrorCode;
import com.s2s.server.map.dto.ClusterItem;
import com.s2s.server.map.dto.PinsCompactResponse;
import com.s2s.server.map.dto.PostCard;
import com.s2s.server.map.dto.SearchPostsResponse;
import com.s2s.server.map.mapper.MapPostMapper;
import com.s2s.server.ops.OpsFollowUpService;
import com.s2s.server.post.AvatarUrlAssembler;
import com.s2s.server.post.CoverUrlAssembler;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;
import org.springframework.stereotype.Service;

/**
 * 地图域服务（[126]；详设 §5.4）。
 *
 * <p>职责：承载 {@code GET /map/pins}（覆盖索引查询 + 紧凑序列化）与
 * {@code GET /posts/search}（列表检索）的业务逻辑。核心口径：</p>
 * <ul>
 *   <li>缓存键五要素（分类 ID/供需态/半径档/坐标网格/数据版本号）任一缺失回
 *       {@code 40001}，不做默认值兜底（详设 §5.4.4）；</li>
 *   <li>半径档→网格展开：每向 {@code ±ceil(半径km / 网格边长km)} 格，{@code city} 不过滤网格；</li>
 *   <li>聚合模式按 {@code zoom} 换算 metersPerPixel 与阈值比较（按 zoom 非点数）；</li>
 *   <li>分类树版本不一致不报错，仅在响应附 {@code category_version_stale}（详设 §5.4.5）。</li>
 * </ul>
 */
@Service
public class MapService {

    /** grid_id 正则：{@code ^-?\d+_-?\d+$}（openapi {@code GridId}）。 */
    private static final Pattern GRID_ID_PATTERN = Pattern.compile("^-?\\d+_-?\\d+$");

    /** 半径档合法值（openapi {@code RadiusEnum}）。 */
    private static final Set<String> RADIUS_VALUES = Set.of("1", "3", "5", "10", "city");

    /** 供需态合法值（openapi {@code PostTypeEnum}）。 */
    private static final Set<String> POST_TYPES = Set.of("resource", "demand");

    /** 列表排序合法值（openapi {@code sort}；2026-10-08 由三值扩展为六值）。 */
    private static final Set<String> SORT_VALUES = Set.of("distance", "publish_time", "completeness",
            "composite", "price_asc", "price_desc");

    /** 聚合模式字面量。 */
    private static final String MODE_PIN = "pin";
    private static final String MODE_CLUSTER = "cluster";

    /** 排序值字面量：仅按距离（非个性化）。 */
    private static final String SORT_DISTANCE = "distance";

    /** 排序值字面量：综合加权（时效/距离/完整度），属个性化排序，受用户开关约束。 */
    private static final String SORT_COMPOSITE = "composite";

    /** pins 的固定列序声明（openapi {@code PinsCompactResponse.schema}）。 */
    private static final List<String> PIN_SCHEMA =
            List.of("id", "lng", "lat", "category_id", "type", "completeness_level");

    /** Web Mercator：zoom 0 的每像素米数（地球周长 / 256 瓦片像素）。 */
    private static final double METERS_PER_PIXEL_AT_ZOOM_0 = 156543.03392;

    /** 地球平均半径（米），Haversine 距离计算用。 */
    private static final double EARTH_RADIUS_METERS = 6371000.0;

    private final MapPostMapper mapPostMapper;
    private final CategoryService categoryService;
    private final OpsFollowUpService opsFollowUpService;
    private final AvatarUrlAssembler avatarUrlAssembler;
    private final CoverUrlAssembler coverUrlAssembler;

    /**
     * 构造地图域服务。
     *
     * @param mapPostMapper   map 只读查询 Mapper
     * @param categoryService 分类树服务（提供版本协商）
     * @param opsFollowUpService 运营跟进服务
     * @param avatarUrlAssembler 作者头像 URL 组装器（对象键现签）
     * @param coverUrlAssembler  列表封面 URL 组装器（U-00，整页批量现签）
     */
    public MapService(MapPostMapper mapPostMapper, CategoryService categoryService,
            OpsFollowUpService opsFollowUpService,
            AvatarUrlAssembler avatarUrlAssembler,
            CoverUrlAssembler coverUrlAssembler) {
        this.mapPostMapper = mapPostMapper;
        this.categoryService = categoryService;
        this.opsFollowUpService = opsFollowUpService;
        this.avatarUrlAssembler = avatarUrlAssembler;
        this.coverUrlAssembler = coverUrlAssembler;
    }

    /**
     * 拉取地图图钉集合（紧凑数组格式）。
     *
     * @param categoryIds     分类 ID 列表（缓存键要素 1）
     * @param postType        供需态（缓存键要素 2）
     * @param radius          半径档（缓存键要素 3）
     * @param gridId          约 500m 坐标网格（缓存键要素 4）
     * @param categoryVersion 分类树版本号（缓存键要素 5）
     * @param lng             视野中心经度（GCJ-02）
     * @param lat             视野中心纬度（GCJ-02）
     * @param zoom            地图缩放级别（决定 cluster/pin 模式）
     * @param priceMin        价格下限（元，可空；持久条件，地图与列表同口径）
     * @param priceMax        价格上限（元，可空；设置时面议 price IS NULL 被排除）
     * @param communityId     小区实体 ID（可空；口语地址精确过滤）
     * @return 图钉紧凑响应
     */
    public PinsCompactResponse getPins(List<Integer> categoryIds, String postType, String radius,
            String gridId, String categoryVersion, Double lng, Double lat, Double zoom,
            BigDecimal priceMin, BigDecimal priceMax, String communityId) {
        validatePinsParams(categoryIds, postType, radius, gridId, categoryVersion, lng, lat, zoom);
        validatePriceRange(priceMin, priceMax);

        List<String> gridIds = expandGridCells(gridId, radius);
        boolean stale = categoryService.isVersionStale(categoryVersion);
        String mode = resolveMode(zoom, lat);

        if (MODE_CLUSTER.equals(mode)) {
            List<ClusterItem> clusters = mapPostMapper.selectClusters(
                            gridIds, categoryIds, postType, priceMin, priceMax, communityId,
                            NfrPerf.RENDER_MAX_PINS).stream()
                    .map(this::toCluster)
                    .toList();
            int total = clusters.stream().mapToInt(ClusterItem::count).sum();
            return new PinsCompactResponse(mode, null, null, clusters, total, stale);
        }

        List<List<Object>> pins = mapPostMapper.selectPins(
                        gridIds, categoryIds, postType, priceMin, priceMax, communityId,
                        NfrPerf.RENDER_MAX_PINS).stream()
                .map(this::toPin)
                .toList();
        long total = mapPostMapper.countPins(
                gridIds, categoryIds, postType, priceMin, priceMax, communityId);
        return new PinsCompactResponse(mode, PIN_SCHEMA, pins, null, (int) total, stale);
    }

    /**
     * 校验地图价格区间（语义搜索一次性收窄）。
     *
     * <p>负数视为非法；{@code priceMin > priceMax} 视为非法（前端解析不应产出该组合，
     * 一旦出现说明上游解析有问题，直接回 {@code 40001} 而非静默交换上下限）。</p>
     *
     * @param priceMin 价格下限（元，可空）
     * @param priceMax 价格上限（元，可空）
     * @throws BizException 负数或上下限倒置 → {@code 40001}
     */
    private void validatePriceRange(BigDecimal priceMin, BigDecimal priceMax) {
        if (priceMin != null && priceMin.signum() < 0) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
        if (priceMax != null && priceMax.signum() < 0) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
        if (priceMin != null && priceMax != null && priceMin.compareTo(priceMax) > 0) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
    }

    /**
     * 列表检索（与地图同源筛选条件）。
     *
     * @param categoryIds     分类 ID 列表
     * @param postType        供需态
     * @param radius          半径档
     * @param gridId          坐标网格
     * @param categoryVersion 分类树版本号
     * @param lng             视野中心经度
     * @param lat             视野中心纬度
     * @param keyword         关键词（可空）
     * @param sort            排序方式（distance/publish_time/completeness，缺省 distance）
     * @param page            页码（从 1 起，缺省 1）
     * @param pageSize        每页条数（缺省/上限见 NfrApi）
     * @param userId          当前登录用户 ID（游客为 {@code null}；用于空圈入队）
     * @return 分页列表检索响应
     */
    public SearchPostsResponse searchPosts(List<Integer> categoryIds, List<String> postTypes,
            String radius,
            String gridId, String categoryVersion, Double lng, Double lat,
            String keyword, String sort, Integer page, Integer pageSize, Long userId) {
        return searchPosts(categoryIds, postTypes, radius, gridId, categoryVersion, lng, lat,
                keyword, sort, page, pageSize, userId, true);
    }

    /**
     * 列表检索（带「个性化排序」开关）。
     *
     * <p>开关口径（《个人信息保护法》第二十四条 / 算法推荐管理规定第十七条）：
     * 用户关闭个性化排序后，{@code sort=composite} 回落为 {@code distance}（仅按距离）；
     * 其余排序值（{@code publish_time}/{@code price_asc}/{@code price_desc}/{@code completeness}）
     * 是用户显式选择，不受开关影响。</p>
     *
     * @param categoryIds                 分类 ID 列表
     * @param postTypes                   供需态
     * @param radius                      半径档
     * @param gridId                      坐标网格
     * @param categoryVersion            分类树版本号
     * @param lng                         视野中心经度
     * @param lat                         视野中心纬度
     * @param keyword                     关键词（可空）
     * @param sort                        排序方式（缺省 distance）
     * @param page                        页码（从 1 起，缺省 1）
     * @param pageSize                    每页条数（缺省/上限见 NfrApi）
     * @param userId                      当前登录用户 ID（游客为 {@code null}）
     * @param personalizedRecommendEnabled 个性化排序是否开启（{@code false} 时 composite 回落 distance）
     * @return 分页列表检索响应
     */
    public SearchPostsResponse searchPosts(List<Integer> categoryIds, List<String> postTypes,
            String radius,
            String gridId, String categoryVersion, Double lng, Double lat,
            String keyword, String sort, Integer page, Integer pageSize, Long userId,
            boolean personalizedRecommendEnabled) {
        return searchPosts(categoryIds, postTypes, radius, gridId, categoryVersion, lng, lat,
                null, null, null, keyword, sort, page, pageSize, userId, personalizedRecommendEnabled);
    }

    /**
     * 列表检索（带价格区间与「个性化排序」开关）。
     *
     * <p>价格与地图侧同一口径：下限/上限各自可空，设置上限时面议（{@code price IS NULL}）
     * 因比较不成立而被排除。价格在本轮由「一次性收窄」变为**持久条件**，
     * 因此地图与列表必须按同一组上下限过滤，否则两页结果会对不上。</p>
     *
     * @param priceMin 价格下限（元，可空）
     * @param priceMax 价格上限（元，可空）
     * @param communityId 小区实体 ID（可空；与 `/map/pins` 同口径）
     */
    public SearchPostsResponse searchPosts(List<Integer> categoryIds, List<String> postTypes,
            String radius,
            String gridId, String categoryVersion, Double lng, Double lat,
            BigDecimal priceMin, BigDecimal priceMax, String communityId,
            String keyword, String sort, Integer page, Integer pageSize, Long userId,
            boolean personalizedRecommendEnabled) {
        validateSearchParams(categoryIds, postTypes, radius, gridId, categoryVersion, lng, lat, sort);
        validatePriceRange(priceMin, priceMax);

        List<String> gridIds = expandGridCells(gridId, radius);
        boolean stale = categoryService.isVersionStale(categoryVersion);
        String normalizedKeyword = keyword == null || keyword.isBlank() ? null : keyword.trim();
        String resolvedSort = sort == null || sort.isBlank() ? SORT_DISTANCE : sort;
        if (SORT_COMPOSITE.equals(resolvedSort) && !personalizedRecommendEnabled) {
            // 用户已关闭个性化排序：不进入加权排序，退回客观距离排序
            resolvedSort = SORT_DISTANCE;
        }
        int resolvedPage = page == null ? 1 : page;
        int resolvedPageSize = pageSize == null ? NfrApi.PAGE_SIZE_DEFAULT : pageSize;

        List<Map<String, Object>> rows = mapPostMapper.selectSearchPosts(
                gridIds, categoryIds, postTypes, priceMin, priceMax, communityId,
                normalizedKeyword);
        // 用可变 ArrayList 承载，sortCards 需原地排序（Stream.toList() 返回不可变列表）。
        List<PostCard> cards = new ArrayList<>(
                rows.stream().map(row -> toCard(row, lng, lat)).toList());
        sortCards(cards, resolvedSort);

        int total = cards.size();
        int from = (resolvedPage - 1) * resolvedPageSize;
        int to = Math.min(from + resolvedPageSize, total);
        List<PostCard> pageItems = from >= total ? List.of() : cards.subList(from, to);
        // 封面回填（U-00）：排序与分页已在内存完成，故只签「当前页」的封面 ——
        // 签名次数按每页 ≤ pageSize 张计，而不是候选集全量（候选集可能上千）。
        pageItems = withCoverUrls(pageItems);

        if (total == 0) {
            // [153] B2-5 ⑥ / PRD §6.4.4：空圈（三级兜底均无结果）→ 进「待运营跟进队列」。
            // 本工程无独立三级兜底段落（单次查询 + 网格按半径扩展），故以 total==0 为等价触发点
            // （2026-10-12 用户裁定）。入队在检索事务之外也只写队列，不影响检索响应。
            opsFollowUpService.enqueue(userId, normalizedKeyword,
                    categoryIds == null || categoryIds.isEmpty() ? null : categoryIds.get(0),
                    gridId);
        }

        return new SearchPostsResponse(pageItems, total, resolvedPage, resolvedPageSize, stale);
    }

    /**
     * 给当前页卡片回填封面 URL（U-00，2026-11-29）。
     *
     * <p>只补 {@code cover_url}，其余字段原样（{@link PostCard} 是 record，改一字段
     * 需整条重建）。无「有审封面」时<b>返回入参本身</b>：{@code cover_url} 保持 null，
     * 前端落到无图占位块 —— 本方法不做任何「补一张默认图」的视觉填充，供给真实性
     * 优先（C2）。</p>
     *
     * @param pageItems 当前页卡片（可能是 {@link List#of()} 这类不可变列表）
     * @return 回填了封面 URL 的新列表；无可补封面时返回入参本身
     */
    private List<PostCard> withCoverUrls(List<PostCard> pageItems) {
        if (pageItems.isEmpty()) {
            return pageItems;
        }
        List<Long> postIds = new ArrayList<>(pageItems.size());
        for (PostCard card : pageItems) {
            postIds.add(card.id());
        }
        Map<Long, String> covers = coverUrlAssembler.coverUrls(postIds);
        if (covers.isEmpty()) {
            return pageItems;
        }
        List<PostCard> enriched = new ArrayList<>(pageItems.size());
        for (PostCard card : pageItems) {
            String coverUrl = covers.get(card.id());
            enriched.add(coverUrl == null ? card : new PostCard(
                    card.id(),
                    card.type(),
                    card.leafCategoryId(),
                    card.l2CategoryId(),
                    card.title(),
                    card.summary(),
                    coverUrl,
                    card.price(),
                    card.priceUnit(),
                    card.lng(),
                    card.lat(),
                    card.distanceM(),
                    card.completenessLevel(),
                    card.publishAt(),
                    card.author()));
        }
        return enriched;
    }

    /**
     * 校验 /map/pins 入参：五要素 + 视野中心 + 缩放级别齐全且合法，否则回 40001。
     *
     * @param categoryIds     分类 ID 列表
     * @param postType        供需态
     * @param radius          半径档
     * @param gridId          坐标网格
     * @param categoryVersion 分类树版本号
     * @param lng             视野中心经度
     * @param lat             视野中心纬度
     * @param zoom            缩放级别
     */
    private void validatePinsParams(List<Integer> categoryIds, String postType, String radius,
            String gridId, String categoryVersion, Double lng, Double lat, Double zoom) {
        validateFiveElements(categoryIds, radius, gridId, categoryVersion);
        validatePostType(postType);
        if (lng == null || lat == null || zoom == null) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
    }

    /**
     * 校验 /posts/search 入参（与 /map/pins 共用五要素，另校验排序枚举）。
     *
     * @param categoryIds     分类 ID 列表
     * @param postTypes       供需态（1–2 个）
     * @param radius          半径档
     * @param gridId          坐标网格
     * @param categoryVersion 分类树版本号
     * @param lng             视野中心经度
     * @param lat             视野中心纬度
     * @param sort            排序方式
     */
    private void validateSearchParams(List<Integer> categoryIds, List<String> postTypes, String radius,
            String gridId, String categoryVersion, Double lng, Double lat, String sort) {
        validateFiveElements(categoryIds, radius, gridId, categoryVersion);
        validatePostTypes(postTypes);
        if (lng == null || lat == null) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
        if (sort != null && !sort.isBlank() && !SORT_VALUES.contains(sort)) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
    }

    /**
     * 校验缓存键四要素（分类 ID/半径档/坐标网格/数据版本号），任一缺失回 40001。
     *
     * <p>供需态**不在本方法内**：`/map/pins` 收单值、`/posts/search` 收 1–2 个，
     * 两者的判定不同，各自调用 {@link #validatePostType} / {@link #validatePostTypes}。</p>
     *
     * @param categoryIds     分类 ID 列表
     * @param radius          半径档
     * @param gridId          坐标网格
     * @param categoryVersion 分类树版本号
     */
    private void validateFiveElements(List<Integer> categoryIds, String radius,
            String gridId, String categoryVersion) {
        if (categoryIds == null || categoryIds.isEmpty()) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
        if (radius == null || !RADIUS_VALUES.contains(radius)) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
        if (gridId == null || !GRID_ID_PATTERN.matcher(gridId).matches()) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
        if (categoryVersion == null || categoryVersion.isBlank()) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
    }

    /**
     * 校验供需态单值（`/map/pins`）。
     *
     * @param postType 供需态
     */
    private void validatePostType(String postType) {
        if (postType == null || !POST_TYPES.contains(postType)) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
    }

    /**
     * 校验供需态集合（`/posts/search`）：1–2 个，逐个须在枚举内。
     *
     * <p>上界锁 2 而非「≥1 即可」：PRD §6.4.1 只有资源/需求两态，放行第 3 个值
     * 只可能是调用方拼错参数，而拼错的代价是**静默地少查一类**，不如入口挡住。</p>
     *
     * @param postTypes 供需态集合
     */
    private void validatePostTypes(List<String> postTypes) {
        if (postTypes == null || postTypes.isEmpty() || postTypes.size() > 2) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
        for (String postType : postTypes) {
            if (!POST_TYPES.contains(postType)) {
                throw BizException.of(ErrorCode.PARAM_INVALID);
            }
        }
    }

    /**
     * 按半径档把中心网格展开为邻域网格集合。
     *
     * <p>每向 {@code ±ceil(半径km / 网格边长km)} 格（网格边长见
     * {@link NfrCache#KEY_GRID_METERS}，约 500m）。{@code city} 返回 {@code null}，
     * 由查询跳过 {@code grid_id} 过滤（全城）。</p>
     *
     * @param gridId 中心网格 {@code "gx_gy"}
     * @param radius 半径档（1/3/5/10/city）
     * @return 邻域网格集合；全城为 {@code null}
     */
    private List<String> expandGridCells(String gridId, String radius) {
        if ("city".equals(radius)) {
            return null;
        }
        int radiusKm = Integer.parseInt(radius);
        int n = (int) Math.ceil(radiusKm * 1000.0 / NfrCache.KEY_GRID_METERS);
        String[] parts = gridId.split("_");
        long gx = Long.parseLong(parts[0]);
        long gy = Long.parseLong(parts[1]);
        List<String> cells = new ArrayList<>();
        for (long dx = -n; dx <= n; dx++) {
            for (long dy = -n; dy <= n; dy++) {
                cells.add((gx + dx) + "_" + (gy + dy));
            }
        }
        return cells;
    }

    /**
     * 由 zoom 换算 metersPerPixel 并与阈值比较，决定聚合模式。
     *
     * <p>公式（Web Mercator）：{@code metersPerPixel = 156543.03392 * cos(lat) / 2^zoom}。
     * 远景（大于阈值）→ {@code cluster}（服务端预聚合）；近景 → {@code pin}（客户端聚合）。</p>
     *
     * @param zoom 缩放级别
     * @param lat  视野中心纬度（cos 修正）
     * @return 聚合模式字面量
     */
    private String resolveMode(double zoom, double lat) {
        double metersPerPixel = METERS_PER_PIXEL_AT_ZOOM_0
                * Math.cos(Math.toRadians(lat)) / Math.pow(2, zoom);
        return metersPerPixel > NfrPerf.CLUSTER_MODE_SWITCH_METERS_PER_PIXEL
                ? MODE_CLUSTER : MODE_PIN;
    }

    /**
     * 将 Pin 查询行序列化为紧凑数组 {@code [id, lng, lat, category_id, type, completeness_level]}。
     *
     * @param row 覆盖索引查询结果行（列名：id/lng/lat/leaf_category_id/type/completeness_level）
     * @return 6 元素紧凑数组
     */
    private List<Object> toPin(Map<String, Object> row) {
        long id = ((Number) row.get("id")).longValue();
        double lng = toCoord(row.get("lng"));
        double lat = toCoord(row.get("lat"));
        int categoryId = ((Number) row.get("leaf_category_id")).intValue();
        int typeCode = "demand".equals(row.get("type")) ? 1 : 0;
        int completenessLevel = ((Number) row.get("completeness_level")).intValue();
        return List.of(id, lng, lat, categoryId, typeCode, completenessLevel);
    }

    /**
     * 将服务端预聚合查询行映射为 {@link ClusterItem}。
     *
     * @param row 聚合查询结果行（列名：lng/lat/count）
     * @return 聚合点单元
     */
    private ClusterItem toCluster(Map<String, Object> row) {
        double lng = toCoord(row.get("lng"));
        double lat = toCoord(row.get("lat"));
        int count = ((Number) row.get("count")).intValue();
        return new ClusterItem(lng, lat, count, null);
    }

    /**
     * 将列表检索查询行映射为 {@link PostCard}（作者摘要取自 JOIN 的 user 列）。
     *
     * @param row      检索结果行（列名见 mapper 注释）
     * @param lng      视野中心经度（用于计算 distance_m）
     * @param lat      视野中心纬度
     * @return 卡片项
     */
    private PostCard toCard(Map<String, Object> row, Double lng, Double lat) {
        AuthorBrief author = new AuthorBrief(
                ((Number) row.get("author_id")).longValue(),
                (String) row.get("nickname"),
                avatarUrlAssembler.toUrl((String) row.get("avatar_url")),
                (String) row.get("realname_status"),
                List.of());

        // 距离一律计算：列表卡片要展示距离（PRD §6.4.3），composite 排序也依赖它。
        // 原先仅在 distance 排序时计算，会让其它排序下的卡片缺距离（契约虽可空，
        // 但「换个排序距离就消失」在界面上是明显缺陷）。
        Integer distanceM = haversineMeters(lat, lng, toCoord(row.get("lat")), toCoord(row.get("lng")));

        return new PostCard(
                ((Number) row.get("id")).longValue(),
                (String) row.get("type"),
                ((Number) row.get("leaf_category_id")).intValue(),
                ((Number) row.get("l2_category_id")).intValue(),
                (String) row.get("title"),
                (String) row.get("summary"),
                null,
                (BigDecimal) row.get("price"),
                (String) row.get("price_unit"),
                toCoord(row.get("lng")),
                toCoord(row.get("lat")),
                distanceM,
                ((Number) row.get("completeness_level")).intValue(),
                ((LocalDateTime) row.get("publish_at")).toInstant(ZoneOffset.UTC),
                author);
    }

    /**
     * 按排序方式对卡片列表排序。
     *
     * <p>契约 {@code sort} 六值（openapi {@code /posts/search}，2026-10-08 由三值扩展）：
     * {@code distance} / {@code publish_time} / {@code completeness} /
     * {@code composite} / {@code price_asc} / {@code price_desc}。缺省与未知值走
     * {@code distance}（{@code validateSearchParams} 已挡住非法值，此处兜底只为默认档）。</p>
     *
     * @param cards 卡片列表
     * @param sort  排序方式
     */
    private void sortCards(List<PostCard> cards, String sort) {
        switch (sort) {
            case "publish_time" -> cards.sort(Comparator.comparing(PostCard::publishAt).reversed());
            case "completeness" -> cards.sort(
                    Comparator.comparing(PostCard::completenessLevel).reversed()
                            .thenComparing(PostCard::publishAt).reversed());
            case "price_asc" -> cards.sort(priceComparator(true));
            case "price_desc" -> cards.sort(priceComparator(false));
            case SORT_COMPOSITE -> cards.sort(Comparator.comparingDouble(this::compositeScore));
            default -> cards.sort(Comparator.comparingInt(c -> c.distanceM() == null
                    ? Integer.MAX_VALUE : c.distanceM()));
        }
    }

    /**
     * 价格比较器：无价格（{@code price = null}，即「面议」）**恒沉底**（与升降序无关）。
     *
     * <p>把 null 当 0 会让「面议」在升序里霸占首屏，当极大值则会在降序里霸屏 ——
     * 两个方向都沉底，才符合「不参与价格比较」的语义（与客户端 `_comparePrice` 同口径）。</p>
     *
     * @param ascending true 升序 / false 降序
     * @return 比较器
     */
    private Comparator<PostCard> priceComparator(boolean ascending) {
        return (a, b) -> {
            BigDecimal pa = a.price();
            BigDecimal pb = b.price();
            if (pa == null && pb == null) {
                return 0;
            }
            if (pa == null) {
                return 1;
            }
            if (pb == null) {
                return -1;
            }
            return ascending ? pa.compareTo(pb) : pb.compareTo(pa);
        };
    }

    /**
     * 综合排序得分：**越小越靠前**（PRD §6.11 阶段 0 规则加权，唯一口径）。
     *
     * <p>权重：时效 40% + 距离 40% + 完整度档 20%（常量真源 {@link NfrMatch}，
     * 与客户端 {@code _compositeScore} 同口径 —— 双端结果必须一致）。</p>
     *
     * <p>两者量纲不同（米 vs 分钟），直接相加会让换单位就翻转排序，故各自先按
     * 业务上界归一化到 0–1 再加权。上界取业务边界（距离 20km / 时效 7 天）而非
     * 样本极值 —— 用样本极值会让同一条信息的排名随其它信息的增删而跳动。</p>
     *
     * <p>完整度档「越高越好」，而本式「越小越靠前」，故取 {@code 1 − 系数} 作为代价项。</p>
     *
     * @param card 卡片
     * @return 0–1 的得分（越小越靠前）
     */
    private double compositeScore(PostCard card) {
        Integer distanceM = card.distanceM();
        double distancePart = Math.min(
                1.0,
                (distanceM == null ? NfrMatch.COMPOSITE_MAX_DISTANCE_M : distanceM)
                        / (double) NfrMatch.COMPOSITE_MAX_DISTANCE_M);
        long ageMinutes = Math.max(
                0, Duration.between(card.publishAt(), Instant.now()).toMinutes());
        double agePart = Math.min(
                1.0, ageMinutes / (double) NfrMatch.COMPOSITE_MAX_AGE_MINUTES);
        double completenessCost = 1 - NfrMatch.completenessFactor(card.completenessLevel());
        return distancePart * NfrMatch.COMPOSITE_WEIGHT_DISTANCE
                + agePart * NfrMatch.COMPOSITE_WEIGHT_TIME
                + completenessCost * NfrMatch.COMPOSITE_WEIGHT_COMPLETENESS;
    }

    /**
     * 将 DECIMAL 坐标截位到 {@link NfrPerf#MAP_PIN_COORD_DECIMALS} 位并转 double。
     *
     * @param value 坐标值（BigDecimal）
     * @return 截位后的 double
     */
    private double toCoord(Object value) {
        return ((BigDecimal) value).setScale(NfrPerf.MAP_PIN_COORD_DECIMALS, RoundingMode.HALF_UP)
                .doubleValue();
    }

    /**
     * Haversine 球面距离（米）。
     *
     * @param lat1 点 1 纬度
     * @param lng1 点 1 经度
     * @param lat2 点 2 纬度
     * @param lng2 点 2 经度
     * @return 两点球面距离，四舍五入到米
     */
    private int haversineMeters(double lat1, double lng1, double lat2, double lng2) {
        double dLat = Math.toRadians(lat2 - lat1);
        double dLng = Math.toRadians(lng2 - lng1);
        double a = Math.sin(dLat / 2) * Math.sin(dLat / 2)
                + Math.cos(Math.toRadians(lat1)) * Math.cos(Math.toRadians(lat2))
                * Math.sin(dLng / 2) * Math.sin(dLng / 2);
        double c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
        return (int) Math.round(EARTH_RADIUS_METERS * c);
    }
}
