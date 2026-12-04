package com.s2s.server.common.constants;

/**
 * 意见反馈相关常量——<b>服务端单端正源</b>（反馈提交与设备/日限频只发生在服务端，
 * Dart 端仅提示文案，不预判剩余次数，例外登记同 {@link NfrAnalytics}）。
 *
 * <p><b>为什么单独成类</b>：正文长度上下限与两维日限属于「阈值 / 上限」纪律的管辖范围
 * （编码规范 §0.2：只引用常量名，禁写死数字）。四项口径已于 2026-12-04 评审定案：
 * 类目 4 值、正文 10–500 字、设备 5 条/日、IP 20 条/日。</p>
 *
 * <p>口径来源：{@code docs/plans/2026-12-04-feat-launch-metrics-and-feedback-plan.md}
 * §3.1 / §5.4。</p>
 */
public final class NfrFeedback {

    /**
     * 私有构造器：常量类禁止实例化（范式同 {@code ErrorCode}）。
     */
    private NfrFeedback() {
    }

    /** 反馈正文最少字数（含）；不足即 {@code 40001}，与 openapi {@code minLength} 一致。 */
    public static final int CONTENT_MIN_CHARS = 10;

    /** 反馈正文最多字数（含）；超限即 {@code 40001}，与 openapi {@code maxLength} 一致。 */
    public static final int CONTENT_MAX_CHARS = 500;

    /** 设备维自然日提交上限（条/日）：超限复用 {@code 42903} 并带 {@code Retry-After}。 */
    public static final int DEVICE_DAILY_LIMIT = 5;

    /** IP 维自然日提交上限（条/日）：超限复用 {@code 42903} 并带 {@code Retry-After}。 */
    public static final int IP_DAILY_LIMIT = 20;
}
