package com.s2s.server.common.retention;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;
import java.util.stream.Collectors;

/**
 * 数据保留策略注册表（Batch1 R17；《数据库设计文档》§5 + PRD §13.4 + DevSecOps 接入方案 §6）。
 *
 * <p><b>存在理由</b>：《数据库设计文档》§5 明写「每一行都必须在架构 §8 定时任务表里有对应的
 * 执行者，否则保留期只是文档承诺而不是系统行为」（架构 §8 同义）。本类把这 13 条保留策略键
 * 从文档搬进代码，使「哪条策略由谁执行」成为可被门禁比对的实体——{@link #keys()} 与
 * PRD §13.4 表格的「保留策略键」列由 {@code RetentionRuleCoverageTest} 断言逐值相等，
 * 任一侧改动而另一侧未跟进即构建失败。</p>
 *
 * <p><b>为什么值不是「Spring bean 名」</b>：各条策略的执行者形态不同 —— 有的是定时任务
 * （清理类），有的由<b>域内既有代码路径</b>承载（如 EXIF 剥离在上传链路、位置不采集在
 * 写入前断言），有的仅是「状态流转、无清理任务」，还有尚未落地项。若把值强制为 bean 名，
 * 就得为不存在的东西编造 bean；故值统一为「执行者说明」文本（任务类名 / 域内方法 /
 * 未落地标注），并允许 {@link #PENDING} 标注未落地项。</p>
 *
 * <p><b>当前 13 条的落地状态</b>（2026-12-04 更新）：</p>
 * <ul>
 *   <li>已实现：{@code favorite_deleted_30d}、{@code deactivate_7d}、{@code audit_log_180d}、
 *       {@code transit_log_30d}（联系事件清理任务）、{@code message_body_until_deactivate}
 *       （随 V30 落地：注销时匿名化正文，列表侧只隐藏不删除）、
 *       {@code analytics_device_daily_365d}（2026-12-04 随设备日活采集落地）、
 *       {@code feedback_180d}（2026-12-04 随意见反馈接口落地）；</li>
 *   <li>非任务型执行者（既有代码路径）：{@code exif_strip}、{@code location_no_collect}、
 *       {@code post_archived_keep}、{@code cert_image_keep}（2026-10-28：取消审核后证照原件改为
 *       随用户删除资质一并删除，原 {@code ocr_image_7d} 定时清理任务已下线）；</li>
 *   <li>仍未落地：{@code publish_memory_180d}（发布记忆功能未开发，随该功能交付）。</li>
 * </ul>
 */
public final class RetentionRuleRegistry {

    /** 未落地项的标注文案前缀：出现在值里即表示该条尚无执行实现（门禁据此可统计）。 */
    public static final String PENDING = "待落地：";

    /**
     * 保留策略键 → 执行者说明（13 条，逐行对回《数据库设计文档》§5 矩阵）。
     *
     * <p>用 {@link LinkedHashMap} 保持与文档表格同序，便于人工逐行核对。</p>
     */
    private static final Map<String, String> RULES = new LinkedHashMap<>();

    static {
        RULES.put("cert_image_keep",
                "cert 域删除流程（随用户删除该资质一并删 OSS 原件与引用，无定时清理）");
        RULES.put("transit_log_30d",
                "task.ContactEventCleanupTask（删 contact_event 过期行；载体 = 联系事件表）");
        RULES.put("favorite_deleted_30d", "task.FavoriteCleanupTask（软删满 30 天物理删除）");
        RULES.put("publish_memory_180d", PENDING + "Batch2 随发布记忆功能交付");
        RULES.put("deactivate_7d",
                "task.DeactivateCleanupTask（按 user_id 删全部身份行 + 清实名结果与手机号掩码）");
        RULES.put("post_archived_keep", "无清理任务：仅 status 流转归档，不物理删除（post 域状态机）");
        RULES.put("audit_log_180d", "task.AuditLogCleanupTask（删除超过 180 天的审计行）");
        RULES.put("exif_strip", "post 域媒体上传链路（上传时服务端强制剥离 EXIF，非定时任务）");
        RULES.put("location_no_collect", "post 域写入前断言（只存发布点经纬度，不采集轨迹）");
        RULES.put("post_view_detail_30d",
                "task.PostViewCleanupTask（删 post_view 明细；post_view_daily 永久保留）");
        RULES.put("message_body_until_deactivate",
                "task.DeactivateCleanupTask（注销时把正文置空匿名化）+ chat 域查询条件（90 天隐藏不物理删除）");
        RULES.put("analytics_device_daily_365d",
                "task.AnalyticsDeviceCleanupTask（按 day 分批删除超期设备日活；历史趋势由 metric_daily_snapshot 固化）");
        RULES.put("feedback_180d",
                "task.FeedbackCleanupTask（按 created_at 分批删除超期反馈）");
    }

    /**
     * 私有构造器：注册表为静态数据 + 纯查询，无实例状态。
     */
    private RetentionRuleRegistry() {
    }

    /**
     * 取全部保留策略键（与 PRD §13.4 表格逐值比对的比对面）。
     *
     * @return {@link Set} 13 条保留策略键（不可变视图）
     */
    public static Set<String> keys() {
        return Set.copyOf(RULES.keySet());
    }

    /**
     * 取「保留策略键 → 执行者说明」的全部映射（保持文档表格顺序）。
     *
     * @return {@link Map} 键 → 执行者说明（不可变视图）
     */
    public static Map<String, String> rules() {
        return Map.copyOf(RULES);
    }

    /**
     * 取尚未落地的保留策略键（值以 {@link #PENDING} 开头者）。
     *
     * @return {@link Set} 待落地键集合；全部落地时为空集
     */
    public static Set<String> pendingKeys() {
        return RULES.entrySet().stream()
                .filter(entry -> entry.getValue().startsWith(PENDING))
                .map(Map.Entry::getKey)
                .collect(Collectors.toUnmodifiableSet());
    }
}
