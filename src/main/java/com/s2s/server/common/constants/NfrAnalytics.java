package com.s2s.server.common.constants;

/**
 * 上架指标相关常量——<b>服务端单端正源</b>（指标聚合与设备日活只发生在服务端，
 * Dart 端无消费方，例外登记同 {@link NfrObs}）。
 *
 * <p><b>为什么单独成类</b>：Redis 去重 TTL、进程内去重容量、指标键名都属于
 * 「阈值 / TTL / 上限 / 键名」纪律的管辖范围（编码规范 §0.2：只引用常量名，禁写死）。
 * 指标键名同时被快照任务与看板 SQL 消费，集中一处避免两侧拼写漂移。</p>
 *
 * <p>口径来源：{@code docs/plans/2026-12-04-feat-launch-metrics-and-feedback-plan.md}
 * §2 指标清单与 §5.1 日活采集。</p>
 */
public final class NfrAnalytics {

    /**
     * 私有构造器：常量类禁止实例化（范式同 {@code ErrorCode}）。
     */
    private NfrAnalytics() {
    }

    /** 设备日活 Redis 去重键前缀；完整键形 {@code act:yyyyMMdd}。 */
    public static final String ACTIVITY_REDIS_KEY_PREFIX = "act:";

    /** 设备日活 Redis 去重键 TTL（秒）：2 天，覆盖跨日查询且不留长期明细。 */
    public static final long ACTIVITY_REDIS_TTL_SECONDS = 2L * 24 * 60 * 60;

    /** 进程内去重缓存容量上限：按设备哈希计，超出后由 Caffeine 淘汰最旧项。 */
    public static final int ACTIVITY_LOCAL_CACHE_MAX_SIZE = 20_000;

    /** 进程内去重缓存写入后有效期（分钟）：窗口内同设备不再触达 Redis。 */
    public static final int ACTIVITY_LOCAL_CACHE_TTL_MINUTES = 10;

    /** 注册数（业务日新增 user 去重）。 */
    public static final String METRIC_REGISTERED_USERS = "registered_users_daily";

    /** 游客设备数（当日未登录设备去重）。 */
    public static final String METRIC_GUEST_DEVICES = "guest_devices_daily";

    /** 活跃用户数（当日登录用户去重）。 */
    public static final String METRIC_ACTIVE_USERS = "active_users_daily";

    /** 活跃设备数（当日设备去重）。 */
    public static final String METRIC_ACTIVE_DEVICES = "active_devices_daily";

    /** 发起会话用户数（当日）。 */
    public static final String METRIC_CONVERSATION_USERS = "conversation_users_daily";

    /** 发起会话转化率（日报，当日口径）。 */
    public static final String METRIC_CONVERSATION_RATE_DAILY = "conversation_rate_daily";

    /** 发起会话转化率（周报，滚动 7 日口径）。 */
    public static final String METRIC_CONVERSATION_RATE_7D = "conversation_rate_7d";

    /** 获取联系方式数（当日电话/微信取号）。 */
    public static final String METRIC_CONTACT_REVEALS = "contact_reveal_daily";

    /** 意见反馈数（当日提交）。 */
    public static final String METRIC_FEEDBACK = "feedback_daily";

    /** 游客 D1 留存率。 */
    public static final String METRIC_RETENTION_D1_GUEST = "retention_d1_guest_rate";

    /** 游客 D7 留存率。 */
    public static final String METRIC_RETENTION_D7_GUEST = "retention_d7_guest_rate";

    /** 注册用户 D1 留存率。 */
    public static final String METRIC_RETENTION_D1_USER = "retention_d1_user_rate";

    /** 注册用户 D7 留存率。 */
    public static final String METRIC_RETENTION_D7_USER = "retention_d7_user_rate";
}
