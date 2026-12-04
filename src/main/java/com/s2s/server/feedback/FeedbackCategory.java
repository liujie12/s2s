package com.s2s.server.feedback;

/**
 * 意见反馈类目白名单（契约枚举 {@code suggestion/bug/experience/other}）。
 *
 * <p><b>为什么用枚举而不是直接透传字符串</b>：{@code feedback.category} 是 MySQL
 * {@code ENUM} 列，客户端传入契约外的值会在严格模式下被库拒成 {@code 50001}
 * （客户端按可重试处理，永远重试不成功），或在非严格模式下静默存空串。
 * 故在入口按白名单校验、非法值直接 {@code 40001}（范式同 {@code ReportReason}）。</p>
 */
public enum FeedbackCategory {

    /** 功能建议。 */
    SUGGESTION("suggestion"),

    /** 缺陷反馈。 */
    BUG("bug"),

    /** 体验问题。 */
    EXPERIENCE("experience"),

    /** 其他。 */
    OTHER("other");

    private final String dbValue;

    /**
     * 绑定库内枚举值。
     *
     * @param dbValue {@code feedback.category} 列允许的字符串值
     */
    FeedbackCategory(String dbValue) {
        this.dbValue = dbValue;
    }

    /**
     * 取库内枚举值。
     *
     * @return {@link String} 与 DDL {@code ENUM} 逐字一致的取值
     */
    public String dbValue() {
        return dbValue;
    }

    /**
     * 判断客户端传入值是否为契约内类目。
     *
     * @param value 客户端传值（可能为 {@code null}）
     * @return boolean；{@code true} 表示命中四个合法类目之一
     */
    public static boolean isValid(String value) {
        for (FeedbackCategory category : values()) {
            if (category.dbValue.equals(value)) {
                return true;
            }
        }
        return false;
    }
}
