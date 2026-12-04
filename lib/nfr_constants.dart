/// NFR 数字常量集中真源（PRD §6.10 / §6.15 / §12 / §14 + 2026-09-02 缺陷评审定案）。
///
/// **为什么需要这个文件**：PRD 的 §12/§13/§14 是结构化 Markdown 表格，人读得懂，
/// 机器读不了。从 PRD 到代码只有「照着表格手敲」一条通路，而这 21 个数字里有 18 个
/// 分布在缓存层、埋点层、接口层 —— 这三层当前尚未实现。也就是说漂移还没发生，
/// 但一旦这三层开写，同一个数字会被三处各敲一遍。本文件把它们收成一处，
/// PRD 表格标注「值以此为准」，消费方一律引用而不复制字面量。
///
/// **与 design_tokens.dart 的分工**：那份管视觉 Token（颜色/字号/间距），由
/// `prototype-figma/export-dart-tokens.js` 从 `code.js` 真源生成、`probe-token-vars.py`
/// 断言校验；本份管 NFR 数字（时延/体积/容量/阈值），**当前为手写**。
///
/// **为什么手写而不上生成脚本**：写 Markdown 表格解析器的成本，在 21 项里有 18 项
/// 还没有任何代码消费方的当下不划算。Batch2 接口面变宽（后台 7 页 + LR/GBDT +
/// 双向推送同时在做）后再照 design_tokens 那套上脚本 + 断言。
///
/// **改动纪律（2026-09-02 定案）**：本文件任一常量改动，必须同时改 PRD 对应行，
/// 缺一即视为未改。否则真源又变成两个，比没有真源更糟 —— 那时两处都"看起来是权威"。
///
/// **注释里的 PRD 行号**：截至 2026-09-02 核实。行号会随 PRD 编辑漂移，
/// 故每条同时给出章节号（§x.y），章节号比行号稳定，行号仅作快速定位用。
library;

/// §14.1 性能指标（PRD:2296-2304）。
///
/// 这些是「判定线」而非「配置项」—— 它们出现在 §14.6 NFR 验收清单里，
/// 改动等于改对外承诺，不是调参。
class NfrPerf {
  const NfrPerf._();

  /// 分类图层切换耗时上限（毫秒）。PRD §14.1 / §6.10（PRD:2298）。
  ///
  /// 口径是四段之和：本地缓存查找 → 网络请求 → Dart 侧聚合 → Pin 渲染上屏。
  /// 计时起点＝手指离开分类 Tab，终点＝Pin 首屏绘制完成（PRD:1342）。
  ///
  /// **2026-09-02 定案**：本值降为工程 SLA（§14 发布门禁 + P95 告警线），
  /// 不再作为北极星轴②的判定基准 —— 轴②改用单次布尔口径，见 [NorthStar]。
  static const double layerSwitchP95Ms = 300;

  /// 读接口服务端响应上限（毫秒）。PRD §14.1 / §6.10（PRD:2299）。
  ///
  /// 是 [layerSwitchP95Ms] 的子指标，单列上报。未命中缓存时若超此值，
  /// 整体 300ms 必然超标。
  static const double readApiRtP95Ms = 150;

  /// 冷启动预渲染：条数上限与耗时上限。PRD §6.10 第 1 层（PRD:2300）。
  ///
  /// 打开 APP 瞬间后台一次性预渲染 5 大类聚合 Marker，1000 条以内不超过 50ms。
  static const int prerenderMaxItems = 1000;
  static const double prerenderBudgetMs = 50;

  /// 单帧耗时判据线（毫秒），即 60fps。PRD §14.1（PRD:2301）。
  ///
  /// 统计量取 P95 而非平均值 —— 平均值会把偶发长帧摊平，
  /// 而用户感知的卡顿恰恰来自长帧。
  static const double frameBudgetMs = 16;

  /// 地图取数接口单次响应体积上限（字节），**口径为压缩后 over-the-wire 字节数**。
  /// PRD §14.1 / §12.1 / §6.10 第 2 层（PRD:2355）。
  ///
  /// **2026-09-02 定案（缺陷第 4 条）**：原文未定义压缩前后，且与 [renderMaxPins]
  /// 算不通 —— 6 字段对象式 JSON 实测单 Pin 约 118 字节，500 条约 57.6KB，
  /// 是 10KB 的 5.8 倍；而 10240÷500≈20.5 字节/Pin，仅六个字段名加引号冒号
  /// 就已 60 字节，预算的 3 倍还没开始装数据。
  ///
  /// 定案取「压缩后」口径：本值存在的目的是控制 300ms 里的网络段耗时，
  /// 而网络上跑的就是压缩后的字节。同时四项优化叠加把原始体积压到
  /// [mapPayloadMaxRawBytes] 以内，给弱网留余量。
  static const int mapPayloadMaxBytes = 10 * 1024;

  /// 地图取数响应**未压缩**原始体积上限（字节）。PRD §12.1（2026-09-02 新增）。
  ///
  /// 四项优化叠加后的实测目标：gzip + 数组化紧凑格式 + 坐标 5 位小数 +
  /// 枚举转 int，原始约 22KB、gzip 后约 4–5KB，对 [mapPayloadMaxBytes] 有一倍余量。
  ///
  /// 设这条原始上限而不只看压缩后，是因为压缩后体积依赖数据分布（同类目 Pin 密集
  /// 时压缩比高、稀疏时低），只卡压缩后会在最坏分布下失守。
  static const int mapPayloadMaxRawBytes = 24 * 1024;

  /// `/map/pins` 响应中坐标的小数位数。PRD §12.1 坐标行（2026-09-02 定案）。
  ///
  /// 5 位约 1m 精度，Pin 定位足够，且 §6.4.3 本就要求隐私模糊化。
  /// 详情页与发布接口仍用 6 位（那里需要精确回显用户所选点）。
  static const int mapPinCoordDecimals = 5;

  /// 单次渲染 Pin 数上限。PRD §14.1 / §6.7 / §6.8（PRD:2356）。
  ///
  /// **2026-09-02 定案（缺陷第 4 条）**：聚合切换点由「`total>500` 点数开关」
  /// 改为「按 `zoom` 缩放层级」。原开关让达标区间为空 —— 客户端聚合的前提是
  /// 拿到全部原始 Pin，而体积爆掉的临界点恰好也是 500。
  ///
  /// 远景（metersPerPixel 大于阈值）服务端预聚合只返 `clusters[]`；近景返紧凑
  /// `pins[]` 走客户端 Dart 聚合。理由：远景时用户在屏幕上分辨不出单点，
  /// 传原始 Pin 纯浪费带宽；近景时可见范围内点本就少，正好让客户端聚合的
  /// 实测优势（说明文档：5 万点聚合 4.73ms）继续生效。
  ///
  /// **2026-09-02 定案（缺陷第 10 条）**：删除「性能降级时把上限降至 500」
  /// 这个动作 —— 它等于常态值，降级等于没做，且 PRD:1389 已自我否定该方向。
  static const int renderMaxPins = 500;

  /// 服务端预聚合与客户端聚合的切换阈值（米/像素）。
  ///
  /// ⚠️ **待 §6.10.1 Batch1 POC 实测确定**。此处暂填 30，依据是初始缩放为
  /// 12 m/px（map_screen.dart）、约 2.5 倍缩出后单点已难分辨。
  /// POC 出结论后回改本行并同步 PRD §12.3。
  ///
  /// POC 证据（2026-09-10）：POC-A 复跑复现 4.73ms 基线（5 万点聚合 5.51ms，
  /// 两档线性 PASS），POC-B 开发机 CPU 基准未见超线性回潮——客户端算力不是
  /// 阈值约束，建议校准区间 10–30 m/px，推导见
  /// docs/poc/2026-09-10-cluster-poc-conclusion.md；终值真机校准见 [126]。
  static const double clusterModeSwitchMetersPerPixel = 30;

  /// 类目名称披露的「近景」上界（米/像素）。
  ///
  /// 口径（2026-11-11 计划 KTD1）：`m/px ≤ 本值` 为近景，单点保留并标**三级**类目名；
  /// `本值 < m/px ≤ clusterModeSwitchMetersPerPixel` 为中景，保留单点并在二级簇上标名；
  /// 超过 [clusterModeSwitchMetersPerPixel] 为远景，沿用服务端预聚合簇。
  ///
  /// **为什么用分辨率而不是半径档**：半径只筛数据、不控相机，用户一捏缩放就脱钩
  /// （计划 KD4）。取值 15 的依据：默认 5 km 视野适配后约 27.8 m/px 落在中景，
  /// 而初始 12 m/px（`_kInitialMetersPerPixel`）与近景一致，视觉档位不随首屏跳变。
  static const double labelDetailMetersPerPixel = 15;

  /// 中景档按二级类目聚簇的最小条数。
  ///
  /// 中景档的簇代表「这一片同属一个二级类目」，与一级大类的
  /// `clusterThreshold`（3/5/8）不同：二级桶天然更小，仍按 3 条起聚会让绝大多数
  /// 二级永远成不了簇，名称也就无从挂载。取 2 即「两条以上才值得合并成一个单元」。
  static const int labelMidTierClusterMinPoints = 2;

  /// 聚合网格边长（逻辑像素）。
  ///
  /// **2026-09-02 定案**：本值原先只存在于代码（map_screen.dart），PRD 只说
  /// 「按屏幕像素网格归并」而未给边长。经评审补入 PRD §6.15。
  ///
  /// 60 略大于单点 Marker 直径 40px：小于直径会让「聚不起来的两个点」在视觉上
  /// 依然重叠，聚合等于没做；过大则相隔很远的点也被聚成一簇。
  static const double clusterGridSizePx = 60;

  /// 拖动降级渲染的预精算余量，单位是「视口边长」。
  ///
  /// 精算一次覆盖「屏 + 每边本值×屏」，拖动中只平移不重算，位移超出余量才重算。
  /// 依据：`MapProjection.toPixel` 对经纬度是仿射的，纯拖动时每个点的像素位移是
  /// **同一常量**（见 `MapProjection.panDeltaTo`），故整层 Marker 可以只平移。
  ///
  /// **取值一律由真机实测裁定，不得凭直觉改**（中端机 Redmi 21091116C，持续拖动 30s，
  /// 详见说明文档进度记录）：
  /// - `1.0`（层 3×3 屏）→ 1 万 P95 20.8ms / 5 万 27.4ms（未达标）。加线程分解后
  ///   查出根因：**UI P50 恒定 1.5ms、光栅 P50 7.2ms** —— 成本在光栅，不在 Dart；
  /// - `0.25`（层 1.5×1.5 屏）→ **已测，假设作废**。原假设是「光栅贵因为层太大、
  ///   没进 RasterCache」，缩小层即可命中缓存。实测否掉了它：光栅几乎不动
  ///   （1 万 7.2→6.4ms、5 万 6.7→7.8ms，均在噪声量级），而重算行程缩到 1/4 使
  ///   重算帧暴增 —— **5 万 P95 由 33.4ms 恶化到 105.0ms**（超 16ms 30.2%，其中
  ///   >100ms 47 帧）。
  ///   结论：**光栅贵是「重放 Marker 图元」的固有成本，不是缓存未命中**；
  ///   `RepaintBoundary` 省的是「重录」（Dart 侧重调 paint），**不省「重放」**。
  ///   故定回 1.0：再缩小只换来更多重算，不换光栅。要降光栅只能改「画什么」。
  static const double pinDragMarginViewports = 1.0;

  /// 首屏进场分批的单批数量上限（条）。
  ///
  /// I6 定稿：按距离由近到远排序后按本值切批，批间隔复用 `motion/press`。
  /// 取 200 使最大渲染集（[renderMaxPins]）恰好落在 3 批内 —— 既避免整屏
  /// 同时闪现，又不让进场拖长到用户以为卡住。改值须同步 I6 设计稿与测试。
  static const int enterStaggerBatchMax = 200;
}

/// 重叠标点（叠点堆）的判定与图面上限。
///
/// **与 [NfrPerf.clusterGridSizePx] 的分工**：网格聚合解决「这一片很密」，
/// 本组常量解决「这几条几乎完全重合」—— 前者按 60px 格聚成一圈，后者在
/// 同格之内再把重合的点收成一枚带数量的 Pin（否则重合的几条里只有最上面
/// 那条能被点中，见 `marker_layer.dart#hitTestMarker` 的倒序命中）。
class NfrOverlap {
  const NfrOverlap._();

  /// 判定为「同一处」的屏幕距离（逻辑像素）。
  ///
  /// 18 ≈ 单点 Pin 直径 40 的一半：只收「视觉上就是一个点」的，不动那些
  /// 还分得开、值得各点一次的相邻 Pin。该值小于 [NfrPerf.clusterGridSizePx]，
  /// 故叠点堆总在聚合圈之内生效，两者互斥不重复计数。
  static const double stackTolerancePx = 18;

  /// 叠点堆最多画几层叠影（不含主层）。
  ///
  /// 超过 2 层不再加层：第 3 层起在 34px 的 Pin 上已分辨不出颜色，只是变糊；
  /// 条数继续由数量角标表达。
  static const int stackGhostMax = 2;

  /// 数量角标显示原值的上限，超过则显示「9+」。
  ///
  /// 与聚合圈的 999+ 上限刻意不同：叠点堆的条数来自「同一处」，实测上界远小于
  /// 三位数；角标要贴在一枚 34px 的 Pin 上，一位/两位数字已是可读性极限。
  static const int badgeMaxCount = 9;
}

/// §6.10 三级缓存 + §12 传输层约定。
class NfrCache {
  const NfrCache._();

  /// Pin 集合缓存 TTL（秒）。
  ///
  /// **2026-09-02 定案（缺陷第 7 条）**：原按类目层级分档 1h/15min/5min，
  /// 但缓存键五要素（PRD:1347-1355）中无任何一项随「帖子集合变化」而变 ——
  /// 版本号只随运营改分类树变。后果是新发布最长 1h 别人看不见、
  /// 已下架 Pin 最长 1h 仍在图上，与 §9.10.3「风险分≥60 自动下架 + 4h 工单 SLA」
  /// 的治理承诺直接冲突。
  ///
  /// 故 TTL 改按「内容易变性」而非「类目层级」分档：易变的 Pin 集合压到 60s，
  /// 与 PRD:1731「后台每分钟轮询 expire_at」天然对齐；静态数据保留原分档，
  /// 见 [staticL1TtlSec] 等。
  static const int pinSetTtlSec = 60;

  /// 静态数据（分类树/样式等）TTL（秒）。PRD §6.10 第 3 层（PRD:1338）。
  ///
  /// 一级 1 小时 / 二级 15 分钟 / 三级 5 分钟。这三档管的是「不随发布下架变」
  /// 的数据，故可以放长。
  static const int staticL1TtlSec = 3600;
  static const int staticL2TtlSec = 900;
  static const int staticL3TtlSec = 300;

  /// 单设备缓存键容量上限，超出按 LRU 淘汰。PRD §6.10（PRD:1358）。
  static const int maxKeys = 50;

  /// 缓存键中坐标网格的取整边长（米）。PRD §6.10 缓存键五要素（PRD:1354）。
  ///
  /// ⚠️ 注意与 [NfrPerf.clusterGridSizePx] 区分：本值是**缓存键的地理网格**
  /// （避免移动几十米就全量失效），前者是**聚合的屏幕像素网格**。
  /// 两者量纲不同、用途不同，PRD 中表述含混（2026-09-02 缺陷第 5 条），
  /// 此处按用途分开命名以防再次混淆。
  static const double keyGridMeters = 500;

  /// 运营改分类配置后客户端拉到新版本号并清缓存的时限（秒）。
  /// PRD §9.10.1 后台验收标准（PRD:2025 / :1870 / :2318）。
  static const int configPropagateSec = 3;
}

/// §12.1 接口传输层约定（PRD:1972-1984）。
class NfrApi {
  const NfrApi._();

  /// 列表分页默认页大小与上限。PRD §12.1（PRD:1981）。
  static const int pageSizeDefault = 20;
  static const int pageSizeMax = 50;

  /// 写接口幂等键的服务端记忆窗口（小时）。PRD §12.1（PRD:1978）。
  ///
  /// 所有写接口须带 `Idempotency-Key`（客户端 UUID），
  /// 服务端 24h 内重复键直接返回首次结果。
  static const int idempotencyWindowHours = 24;

  /// 埋点批量上报单次条数上限。PRD §12.4（PRD:2117）。
  ///
  /// **2026-09-02 定案（缺陷第 9 条）**：`layer_switch` 补齐四段分列
  /// （t_cache/t_net/t_agg/t_render）+ result + fail_reason + err_code 后，
  /// 单条体积约涨 60%，但**采用全量上报不采样** —— 图层切换非高频动作，
  /// 且这是北极星唯一的量化轴，采样会损失 P95 精度，而 P95 是告警依据。
  static const int trackBatchMaxEvents = 50;
}

/// §17.4 客户端埋点队列与上报参数（详设 §17.4；可观测 §4.6）。
///
/// **为什么单建这个类（2026-09-29，[130]）**：这些参数此前只存在于详设
/// §17.4 的文字表格里，没有常量承载 —— 按「不复制字面量」硬纪律（详设
/// §0.1），埋点队列（2000 上限）、上报触发（30 秒）、回灌限速（批间 ≥1 秒）
/// 一旦开写就会各敲一遍。消费方一律引用本类常量名，不得复制字面量。
///
/// **改动纪律**：任一本类常量改动，必须同时改详设 §17.4 对应行与
/// `docs/api/openapi.yaml` 的 `/track/events` 队列规则表（同步方向与
/// [NfrNetwork] 一致，只是本类口径源是详设 §17.4 而非 §14.1）。
class NfrTrack {
  const NfrTrack._();

  /// 埋点本地队列容量上限（条）。详设 §17.4「容量」行。
  ///
  /// 超出丢最旧：新事件更接近当前问题现场。丢弃计数随下批经
  /// `dropped_count` 上报，不在本地静默。
  static const int trackQueueCapacity = 2000;

  /// 上报触发间隔（秒）：距上次上报满此时长即触发。详设 §17.4「上报触发」。
  ///
  /// 与「满 [NfrApi.trackBatchMaxEvents] 条」「进后台」二者任一触发，并列关系。
  static const int trackFlushIntervalSec = 30;

  /// 回灌限速的最小批间间隔（秒）。详设 §17.4「回灌限速」行。
  ///
  /// 离线积压恢复联网后按一批、批间 ≥本值刷队列，避免自己触发服务端
  /// 42906（60 请求/min 的埋点轨）。回灌限速与重试是两套机制，禁用重试
  /// 驱动回灌（§17.4.2）。
  static const int trackReplayMinIntervalSec = 1;
}

/// §14.1 网络层超时 / 重试 / 退避参数（详设:1384-1391）。
///
/// **为什么单建这个类（2026-09-10，计划 KTD6）**：这些参数此前只存在于详设
/// §14.1 的文字表格里，没有常量承载 —— 按「不复制字面量」硬纪律（详设 §0.1），
/// 网络层（dio BaseOptions、RetryInterceptor 退避表）一旦开写就会各敲一遍。
/// 消费方一律引用本类常量名，不得复制字面量。
///
/// **改动纪律**：任一本类常量改动，必须同时改详设 §14.1 对应行（同步方向与
/// 本文件头部纪律一致，只是本类口径源是详设而非 PRD）。
class NfrNetwork {
  const NfrNetwork._();

  /// 连接超时（秒）。详设 §14.1（详设:1388）。
  static const int connectTimeoutSec = 5;

  /// 读取超时（秒）。详设 §14.1（详设:1389）。
  static const int readTimeoutSec = 10;

  /// `/map/pins` 读取超时（秒，收紧档）。详设 §14.1（详设:1390）。
  ///
  /// 收紧理由（详设原文）：`/map/pins` 承诺 P95 ≤ [NfrPerf.layerSwitchP95Ms]，
  /// 10s 才超时时用户早已离开页面。按请求 Options 覆盖，不改全局读取超时。
  static const int mapPinsReadTimeoutSec = 3;

  /// `/ai/publish/parse` 读取超时（秒，收紧档）。
  ///
  /// 收紧理由：AI 带图解析是**用户主动等待**的同步交互，客户端不应比用户有耐心 ——
  /// 骨架屏在 `kParsingSlowSeconds`（domain/ai_guess.dart）秒后已改文案为
  /// 「稍等，马上好」，再让用户干等 10s 等于把「慢」暴露成「卡死」。按请求 Options
  /// 覆盖，不改全局读取超时；后端已同步把思考档降到实测最快档
  /// （`reasoning_effort=none`）+ 给上游传缩略图，确保端到端留有余量。
  static const int aiParseReadTimeoutSec = 5;

  /// 全链路重试总次数（首发之外）。详设 §14.1（详设:1386）。
  ///
  /// 是**全链路总数**，不是每层 2 次 —— 网络层与业务层双重试会把次数放大成
  /// 4–9 次（详设 §14.2 禁止事项第 1 条）。`RetryInterceptor` 是全局唯一
  /// 重试点，本值只被它引用。
  static const int retryMaxCount = 2;

  /// 第 1 次重试的退避基数（秒）。详设 §14.1（详设:1387）。
  ///
  /// 服务端 `Retry-After` 响应头（整数秒）**优先级高于本退避表**
  /// （详设 §14.1 末行）：服务端给了秒数就用服务端的。
  static const int backoffFirstSec = 1;

  /// 第 2 次重试的退避基数（秒）。详设 §14.1（详设:1387）。
  static const int backoffSecondSec = 2;

  /// 退避抖动幅度（±百分比）。详设 §14.1（详设:1387）。
  ///
  /// 抖动防止大量客户端同时重试形成第二波冲击（详设原文）。
  static const int retryJitterPercent = 20;

  /// 自动重试路径接受 `Retry-After` 的**上界**（秒）。
  ///
  /// 取值 900 = 15 分钟，对齐 PRD §12.5 中最长已知服务端等待窗口
  /// （`40105` 登录失败锁定 15 分钟）：客户端后台无人值守的自动重试
  /// 等待不应超过「用户可感知的最长锁定」量级；超过此值的服务端/网关
  /// 指令按本值钳制，避免一次异常响应头（如 `999999999`）把重试
  /// `Timer` 挂起数年（评审 #8，validator 已实证 Dart 接受该 Timer
  /// 参数）。
  ///
  /// 边界分工：本上界**只夹自动重试 sleep 时长**（RetryInterceptor），
  /// 不夹 429 段 UI 倒计时——`42902` 等限流码不自动重试，
  /// `ApiException.retryAfterSec` 承载服务端原始指令（可能合法地为
  /// 3600s），解析纯函数不钳制。
  ///
  /// 待裁定（决策项 **DEC-01**，见《说明文档.md》§2.9 gap-register）：
  /// 详设 §14.1 与 PRD 均未明文「客户端自动等待上界」，本值为编码期防御
  /// 上限（取最长已知窗口，PRD §12.5 的 40105 锁定 15 分钟）。owner=产品/
  /// 详设维护者；触发事件=详设 §14.1 下次评审 / PRD §12.5 窗口口径变更 /
  /// 429 UI 倒计时语义变更（先到者触发）。裁定后按 §2.9 动作清单回写
  /// 本注释、详设 §14.1 表格与测试期望，三处同改。
  static const int retryAfterMaxSec = 900;
}

/// §0.2 北极星三轴 + 2026-09-02 阶梯定案。
class NorthStar {
  const NorthStar._();

  /// 全期不可跌破的乘积底线。PRD §0.2（PRD:32）。
  ///
  /// **2026-09-02 定案**：0.216 保留为全期底线不变（三份文档共 19 处引用均不动），
  /// 但「全期统一」四字作废 —— 改为分阶段目标值，见 [layerLoadTargetByPhase]。
  /// 依据是 PRD 自己已经在分阶段：BRD:240 的 Batch1 里程碑写的是
  /// 完整发布率 ≥0.75 而非 0.6。
  static const double productFloor = 0.216;

  /// 轴② 分类图层加载成功率的阶段目标。
  ///
  /// **2026-09-02 定案（缺陷第 6 条）**：原口径「P95 耗时 ≤300ms 的会话占比」
  /// 在数学上不成立 —— P95 是一批会话的分布统计量，「会话占比」要求每个会话
  /// 各自有真假值，而单个会话没有 P95。且若 P95 真 ≤300ms，按定义至少 95%
  /// 会话达标，轴② 应 ≥0.95 而非 0.6；写 0.6 实际是 P60≤300ms。
  ///
  /// 故轴② 改为**单次布尔口径**：单次切换 `duration_ms ≤ 300ms` 即成功。
  /// P95≤300ms 剥离为工程 SLA（[NfrPerf.layerSwitchP95Ms]），两者彻底分开。
  ///
  /// 阶梯依据不是拍的，是能力到位时间：Batch1 缓存全冷 + 降级开关未实施 +
  /// 高德 Key 未到位；Batch2 缓存已热且五要素键跑满一个批次；
  /// M3 预计算与 AI 移出读路径已落地。
  ///
  /// **纪律**：阶梯只升不降；各阶段值在该批次启动前锁定；批次内不得因实测
  /// 不达标而下调本批次目标，只能改下一批次 —— 这条直接堵掉 PRD:2306
  /// 「POC 不通过则按实测改写 SLA」那条后路。
  static const Map<String, double> layerLoadTargetByPhase = {
    'batch1': 0.6,
    'listing_window': 0.7,
    'batch2': 0.8,
    'm3': 0.9,
  };

  /// 轴① AI 匹配召回率目标。PRD §0.2 / BRD:242。
  ///
  /// 本轴一个字都不动 —— AI 是飞轮主轮。Batch1 未上线填 0（冷启动观察期
  /// 不考核，PRD:45），Batch2 起正式纳入考核。
  static const double aiRecallTarget = 0.6;

  /// 轴③ 完整发布率目标。BRD:240 Batch1 里程碑已定 0.75。
  static const double completePublishTarget = 0.75;

  /// 轴① 召回判定窗口（分钟）与推送广度。PRD §0.2（PRD:27）/ §14.1（PRD:2304）。
  ///
  /// 口径：需求发布后 5min 内被推送到 Top20 资源方中，
  /// 至少 1 个资源方点击查看该需求详情。
  ///
  /// **2026-09-02 定案（缺陷第 7 条附加）**：点击时该帖须**仍在架**才计成功。
  /// 否则脏 Pin 越多轴① 越高 —— 反向激励。
  static const int recallWindowMin = 5;
  static const int pushTopNResource = 20;
  static const int pushTopNDemand = 30;

  /// 轴① 分母生效门槛：同城同二级类目在库有效资源条数。PRD §0.2（PRD:28）。
  ///
  /// 不足此数的发布不计入召回率分母，单独归入「供给不足占比」。
  ///
  /// **2026-09-02 定案（缺陷第 14 条）**：本门槛按**二级类目**统计，
  /// 且 §6.12 Hard Filter 已由三级放宽为二级，**分子分母粒度自此一致**。
  /// 修改前务必确认与 [NfrMatch.hardFilterCategoryLevel] 同级 —— 两者一旦
  /// 错位，会让「二级够 20 条但三级仅数条」的发布注定填不满 Top20 却照样
  /// 占据分母，使轴① 系统性偏低且偏差在数值上不可归因。
  static const int recallDenominatorMinSupply = 20;

  /// 双向推送触达时延上限（分钟）。PRD §14.1（PRD:2304）。
  static const int pushLatencyMin = 1;
}

/// 媒体上传上限（[B2-11] 上传链路前端镜像，口径源为 openapi 与后端
/// `common/constants/NfrMedia.java`，非 PRD —— 故不在 §14.1 表内）。
///
/// 消费方一律引用本类常量名，不得复制字面量。
class NfrMedia {
  const NfrMedia._();

  /// 单帖媒体数量上限（9）。口径源：openapi `PostCreateRequest.media_ids`
  /// `maxItems: 9` + 后端 `NfrMedia.MAX_MEDIA_COUNT`。
  static const int maxMediaCount = 9;

  /// 允许上传的图片 MIME 白名单。口径源：openapi
  /// `POST /media/upload/ticket` 请求体 `content_type` 的 enum +
  /// 后端 `NfrMedia.ALLOWED_CONTENT_TYPES`。
  static const List<String> allowedContentTypes = <String>[
    'image/jpeg',
    'image/png',
    'image/webp',
  ];

  /// 单文件字节上限（20MB）。口径源：后端 `NfrMedia.MAX_SIZE_BYTES`
  /// （2026-09-23 用户裁定；与 PRD §13.2「媒体合计 ≤200MB」自洽：
  /// 9 × 20MB = 180MB < 200MB）。
  static const int maxSizeBytes = 20 * 1024 * 1024;

  /// 上传前归一化的长边上限（像素）。
  ///
  /// 详情卡约 1080×600（3x 屏），1600 足够全屏查看，又不会让单张图过大。
  /// 该值同时用于**选图时的平台侧预缩放**（`image_picker` 的 `maxWidth/maxHeight`），
  /// 让大图在原生层就缩到目标尺寸，避免 Dart 侧解码 4000px+ 原图（多选时可达分钟级）。
  static const int uploadLongEdgePx = 1600;

  /// 归一化 / 选图时的 JPEG 质量（体积与清晰度的折中）。
  static const int uploadJpegQuality = 85;

  /// 允许上传的音频 MIME 白名单（B2-4 模式② 语音零键盘）。口径源：openapi
  /// `POST /media/upload/ticket` 请求体 `content_type` enum +
  /// 后端 `NfrMedia.AUDIO_CONTENT_TYPES`。
  static const List<String> allowedAudioContentTypes = <String>[
    'audio/mpeg',
    'audio/mp4',
    'audio/aac',
    'audio/wav',
    'audio/x-m4a',
  ];

  /// 单条语音录制时长上限（秒）。
  ///
  /// **这是实现护栏、而非产品口径**：模式② 的口径是「说一句话」
  /// （PRD §5.9），无需长录音；加上限是为了防止误触后录成超长文件
  /// （上传耗时 + ASR 成本不可控）。取值 60s，后续如需调整改此处一处。
  static const int maxAudioSeconds = 60;
}

/// 举报载荷约束（口径源 `docs/api/openapi.yaml` 的
/// `POST /posts/{post_id}/report` 与 `ConversationReportRequest`）。
///
/// 消费方一律引用本类常量名，不得复制字面量。
class NfrReport {
  const NfrReport._();

  /// 补充说明长度上限（契约 `remark` 的 `maxLength: 200`）。
  ///
  /// 服务端超过即回 `40001`；输入框在此处截断，避免用户打完一段才收到失败。
  static const int remarkMaxLength = 200;

  /// 证据图片数量上限（契约 `evidence` 的 `maxItems: 3`）。
  ///
  /// 与帖子媒体的 [NfrMedia.maxMediaCount] 分开：凭证只用于人工复核，
  /// 不是内容展示位，上限按复核可读性定，不随发布媒体额度变化。
  static const int evidenceMaxCount = 3;
}

/// §6.12 T1 匹配的 Hard Filter 与精排粒度。
///
/// **2026-09-02 缺陷评审第 14 条定案**：Hard Filter 类目粒度由三级放宽为二级，
/// 三级降为精排软特征。三条理由（详见 PRD §6.12）：
/// 1. 原三级是全 PRD 唯一孤例，§0.2 分母 / 单用户冷启动 / 单类目回落三处均按二级，
///    导致分母按二级算、分子按三级筛；
/// 2. §2.4 实际 25 个二级 / 120 个三级，三级粒度永远够不到「单类目 ≥2000 条」门槛；
/// 3. 主卧/次卧、日常保洁/深度清洁高度可替代，三级硬过滤把该由模型判断的
///    相关性提前用硬条件写死。
class NfrMatch {
  const NfrMatch._();

  /// Hard Filter 的类目层级：2 = 二级类目。
  ///
  /// 硬过滤三条件为「同城 + 同二级类目 + 同供需态」，缺一即排除。
  /// **改动本值等于改动产品匹配语义**，须同步 PRD §6.12 与 §0.2 分母口径。
  static const int hardFilterCategoryLevel = 2;

  /// 三级类目相关性系数：同三级 ×1.0，同二级不同三级 ×0.7。
  ///
  /// 这是 Hard Filter 放宽后精度不下降的**唯一保障**，不得省略。
  /// 系数值待 Batch2 双轨灰度期按实际点击率校准，校准后须回写 PRD §6.12。
  static const double leafCategoryMatchBoost = 1.0;
  static const double leafCategoryMismatchBoost = 0.7;

  /// 单类目建模样本量门槛（§6.12 冷启动阶段 2）。
  ///
  /// **粒度为二级类目**（第 14 条定案后不再设「三级→二级」回落层）。
  static const int categoryModelMinSamples = 2000;

  /// 阶段 0 规则加权权重（PRD §6.11 **唯一口径**，2026-10-12 裁定）：
  /// 时效 40% + 距离 40% + 完整度档 20%。
  ///
  /// 消费方：列表页综合排序（`listing_sort.dart`）与服务端 `MapService.compositeScore`
  /// —— **双端同口径**，Java 镜像见 `common/constants/NfrMatch.java`，改动须双端同步。
  static const double compositeWeightTime = 0.40;
  static const double compositeWeightDistance = 0.40;
  static const double compositeWeightCompleteness = 0.20;

  /// 完整度档折算系数（PRD §6.11 供给分模型同源）：🟢 1.0 / 🟡 0.5 / 🔴 0.2。
  ///
  /// 注意与契约 `completeness_level`（0=🔴 / 1=🟡 / 2=🟢）**不是同一个数值**，
  /// 映射由 `CompletenessLevel.fromApi` 承担，禁止在此另建一份映射。
  static const double completenessFactorGreen = 1.0;
  static const double completenessFactorYellow = 0.5;
  static const double completenessFactorRed = 0.2;

  /// 综合排序的归一化上界：距离 20km（范围最大档 10km 的一倍余量）、时效 7 天（§6.4.4）。
  ///
  /// 取「本期业务边界」而非样本极值 —— 用样本极值会让同一条信息的排名随其他
  /// 信息的增删而跳动。
  static const double compositeMaxDistanceMeters = 20000;
  static const double compositeMaxAgeMinutes = 7 * 24 * 60;
}

/// §6.8 定位失败降级阈值（PRD §6.8「定位失败 ≥ 3 次 → 降级」）。
class NfrLocation {
  const NfrLocation._();

  /// 连续取点失败达到该次数进入 C 态（§6.4.4 C 态 / §6.8 降级终态）。
  ///
  /// 口径：本值专指「已授权但取点失败」的失败计数（§6.8 本行明示），
  /// 「从未授权」与「曾授权后被关」是权限问题不是失败问题，不计入。
  static const int locateFailThreshold = 3;

  /// 发布前单次高精度定位的超时（毫秒）。
  ///
  /// 到点即停止并返回窗口内精度最好的点；不无限等待，避免发布页卡住。
  static const int publishFixTimeoutMs = 5000;

  /// 发布定位的「足够好」精度（米）：达到即提前结束，不再等满超时。
  static const double publishGoodAccuracyMeters = 20;

  /// 逆地理查询的超时（毫秒）。
  ///
  /// 地址只用于核对选点，不能因为它拖慢选点/发布交互；超时即放弃并退回
  /// 系统逆地理或「无法获取位置名称」。
  static const int reverseGeocodeTimeoutMs = 3000;

  /// 高德逆地理的搜索半径（米）：200m 内取最近的道路/POI。
  static const int reverseGeocodeRadiusMeters = 200;

  /// 高德输入提示（POI 候选）请求的超时（毫秒）。
  ///
  /// 与逆地理同一量级：候选只是「少打几个字」的辅助，不能因其拖慢输入。
  static const int poiSearchTimeoutMs = 3000;

  /// 关键词输入的防抖间隔（毫秒）。
  ///
  /// 打字过程中每个字符都发请求会既费配额又让候选跳变；停顿这么久才发。
  static const int poiSearchDebounceMs = 350;

  /// 触发候选搜索的最短关键词长度（字符）。
  ///
  /// 空输入不发请求；单字起就允许（中文地名常以单字开头，设更高门槛会让
  /// 用户以为搜索坏了）。
  static const int poiSearchMinKeywordLength = 1;

  /// 候选列表最多展示条数。
  static const int poiSearchMaxResults = 10;

  /// 高德驾车路径规划请求的超时（毫秒）。
  ///
  /// 距离与时长只用于确认「这条路顺不顺」，失败即隐藏，不阻断发布。
  static const int drivingRouteTimeoutMs = 3000;
}

/// §6.10.1 性能降级开关触发条件（预留，本期不实施 —— PRD:2379）。
class NfrDegrade {
  const NfrDegrade._();

  /// 连续超预算帧数触发阈值。PRD §6.10.1（PRD:1403）。
  static const int consecutiveJankFrames = 3;

  /// P95 触发阈值（毫秒）。PRD §6.10.1（PRD:1403）。
  static const double p95TriggerMs = 800;
}

/// §5 发布有效期。PRD §5（PRD:898 / :963）。
class NfrPostLifecycle {
  const NfrPostLifecycle._();

  /// 默认有效期（天），可一键刷新续期。
  static const int validDays = 7;

  /// 连续未刷新即自动下架的天数。
  static const int autoArchiveDays = 14;

  /// 契约 `validity` 的默认值：7 天（服务端缺省也是此值）。
  static const String validityDays = '7d';

  /// 契约 `validity` 的常驻取值：永久提供，不自动下架。
  static const String validityPermanent = 'permanent';
}

/// §5.4.3 拼车「出发时间」控件的交互参数（chip 与滚轮）。
///
/// 这些不是 NFR 判定线而是控件行为参数；仍集中在此，是因为它们决定用户能
/// 选到什么时刻（范围与粒度），属于「产品口径」而非「UI 调参」，散落各处
/// 会与 PRD §5.4.3 的描述漂移。
class NfrPublish {
  const NfrPublish._();

  /// 滚轮可选天数上限（天）：可选取值范围为 `[当前时刻, 当前时刻 + 该值]`。
  static const int departTimeWheelMaxDays = 7;

  /// 滚轮分钟步长（分钟）。chip 值不受本步长约束（精确到分钟）。
  static const int departTimeWheelMinuteStep = 5;

  /// 「1 小时后」chip 相对点击时刻的小时偏移。
  static const int departTimeChipHourOffset = 1;

  /// 「明早 H:00」chip 的固定小时：无论当前是几点，一律取次日该整点。
  static const int departTimeMorningHour = 8;
}

/// §3.7 未实名详情额度（cert 域，[149]）。
///
/// 双端口径：后端 `NfrCert.detailQuotaLimitPerDay` 镜像，前端拼「今日 N 条」
/// 引导文案引用本值，禁写死数字（详设 §0.1「不复制字面量」）。
class NfrCert {
  const NfrCert._();

  /// 未实名用户每日详情浏览额度（条）。PRD §12.3 / DEC-30（2026-10-11 由 3 条改 5 条）。
  static const int detailQuotaLimitPerDay = 5;
}

/// §3.4.2 个人资料编辑（profile 域，2026-11-02）。
///
/// 双端口径：后端 `UpdateProfileRequest` 的 `@Size(min = 1, max = 20)`
/// 与 openapi `PATCH /users/me` 的 `nickname` 约束；前端输入框引用本值，
/// 禁写死数字（详设 §0.1「不复制字面量」）。
class NfrProfile {
  const NfrProfile._();

  /// 昵称最小长度（字符）。
  static const int nicknameMinLength = 1;

  /// 昵称最大长度（字符）。
  static const int nicknameMaxLength = 20;
}

/// §8.3.4 站内会话与消息阈值（chat 域，2026-10-31）。
///
/// 双端口径：后端镜像为 `common/constants/ChatLimits.java`（Java 侧为主源），
/// 前端只在此处承载，业务代码一律引用常量名，禁写死数字（详设 §0.1
/// 「不复制字面量」）。
///
/// **改动纪律**：任一值变更须同步后端 `ChatLimits.java` 与 PRD §8.3.4 /
/// 方案 R5 / R21 / R26 / R28，三处同改。
class NfrChat {
  const NfrChat._();

  /// 未获回复时我方连续文本消息上限（R26）：达到即拒发。
  static const int unrepliedTextLimit = 3;

  /// 每会话每发送者每日图片上限（R7）：图片与位置不计入未回复文本额度。
  static const int imageDailyLimit = 20;

  /// 会话隐藏窗口天数（R5 / KTD8）：用作查询下界，不是定时任务。
  static const int conversationHideAfterDays = 90;

  /// 申请被拒后的再次申请冷却天数（R21 / R21a）。
  static const int applyRejectCooldownDays = 7;

  /// 待审批超过该小时数后允许再提交一次（R21）。
  static const int applyPendingReapplyHours = 72;

  /// 消息正文长度上限（字符）。
  static const int messageContentMaxLength = 500;

  /// 位置名称长度上限（字符）。
  static const int locationNameMaxLength = 60;

  /// 位置地址长度上限（字符）。
  static const int locationAddressMaxLength = 120;

  /// 位置 POI ID 长度上限（字符）。
  static const int locationPoiIdMaxLength = 32;

  /// 会话列表默认分页大小。
  static const int conversationPageDefaultSize = 20;

  /// 会话列表单页上限。
  static const int conversationPageMaxSize = 50;

  /// 消息分页默认大小（翻历史 / 增量拉取）。
  static const int messagePageDefaultSize = 30;

  /// 消息分页单页上限。
  static const int messagePageMaxSize = 100;

  /// 未读角标展示上限（R9 / R11）：超过显示「99+」。
  static const int unreadBadgeMax = 99;

  /// 列表摘要保留字符数（仅展示，不改正文真源）。
  static const int listPreviewMaxLength = 40;
}

/// §3.4.3 意见反馈（feedback 域，2026-12-04）。
///
/// 双端口径：后端 `NfrFeedback.java`（`CONTENT_MIN_CHARS` / `CONTENT_MAX_CHARS`）
/// 与 openapi `POST /feedback` 的 `minLength` / `maxLength`；前端输入框引用本值，
/// 禁写死数字（详设 §0.1「不复制字面量」）。
///
/// **不含设备/IP 日限**：客户端被禁止本地预测剩余次数（编码规范 §5.4），
/// 超限一律以服务端 `42903` + `Retry-After` 为准。
class NfrFeedback {
  const NfrFeedback._();

  /// 反馈正文最少字数（含）。
  static const int contentMinChars = 10;

  /// 反馈正文最多字数（含）。
  static const int contentMaxChars = 500;
}

/// §5.8/§5.9/§5.10 AI 智能发布配额（ai 域，B2-4）。
///
/// 双端口径：后端 `NfrAi` 镜像（`common/constants/NfrAi.java`）。前端
/// `dailyAiQuota(...)` 与配额说明文案引用本组常量，禁写死数字
/// （详设 §0.1「不复制字面量」）。
///
/// **改动纪律**：任一值变更须同步后端 `NfrAi.java` 与 PRD §5.8/§5.10。
class NfrAi {
  const NfrAi._();

  /// 每日 AI 配额：实名 + 🟢 完整档（次/日）。PRD §5.8/§5.10。
  static const int quotaVerifiedGreen = 20;

  /// 每日 AI 配额：实名 + 🟡 完整档（次/日）。PRD §5.8/§5.10。
  static const int quotaVerifiedYellow = 10;

  /// 每日 AI 配额：未实名或 🔴 完整档（次/日）。PRD §5.8/§5.10。
  static const int quotaUnverifiedOrRed = 3;

  /// 高敏类目在基础配额上的加量（次/日）。PRD §5.8「高敏类目额外 +10 次」。
  static const int quotaSensitiveBonus = 10;
}

/// 实时消息通道阈值（WebSocket + Redis 总线，2026-11-01）。
///
/// 双端口径：后端镜像为 `common/constants/RealtimeLimits.java`（Java 侧为主源），
/// 连接上限、发送保护由后端执行；前端只镜像自己会判断的几项（端点、心跳、退避、
/// 合并刷新窗口）。业务代码一律引用常量名，禁写死数字。
///
/// **改动纪律**：任一值变更须同步 `RealtimeLimits.java` 与部署手册实时通道章节。
class NfrRealtime {
  const NfrRealtime._();

  /// 实时通道端点（相对 baseUrl；生产 baseUrl 不带 `/api/v1`，与既有接口一致）。
  static const String endpointPath = '/ws';

  /// 心跳发送间隔：须小于中间层（Caddy / 运营商 NAT）的空闲断连阈值。
  static const Duration heartbeatInterval = Duration(seconds: 25);

  /// 心跳判定超时：超过该时长未收到任何帧即视为假连接，主动重连。
  static const Duration heartbeatTimeout = Duration(seconds: 60);

  /// 重连退避基数（第 1 次重连等待）。
  static const Duration reconnectBaseDelay = Duration(seconds: 1);

  /// 重连退避上限（指数退避封顶）。
  static const Duration reconnectMaxDelay = Duration(seconds: 30);

  /// 重连抖动比例：在退避值上叠加 ±20%，避免服务端重启后所有客户端同时重连。
  static const double reconnectJitterRatio = 0.2;

  /// 事件合并刷新窗口：同一窗口内的多条事件只触发一次列表/未读刷新。
  static const Duration refreshDebounce = Duration(milliseconds: 150);

  /// 客户端单帧最大字符数（与后端一致）：心跳帧之外的超长帧不允许发出。
  static const int maxClientFrameChars = 64;

  /// 服务端关闭码：本端被同账号其它端的连接替换（不应自动重连，否则两端互踢）。
  static const int closeSessionReplaced = 4002;

  /// 服务端关闭码：实例连接数已满（退避后重连，可能落到其它实例）。
  static const int closeInstanceFull = 4001;
}
