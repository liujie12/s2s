package com.s2s.server.common.constants;

/**
 * 短信渠道 NFR 常量（登录验证码短信，阿里云 Dysmsapi）。
 *
 * <p>承载「不复制字面量」红线下的单点真源：验证码长度与上游超时。值来源：
 * <ul>
 *   <li>{@link #CODE_LENGTH}：PRD §12.2「6 位数字验证码」；前端输入框同口径；</li>
 *   <li>{@link #UPSTREAM_TIMEOUT_SECONDS}：与推送上游同档（{@code NfrPush}），
 *       短信是用户主动等待的同步动作，超时过长会把「慢」暴露成「卡死」。</li>
 * </ul>
 */
public final class NfrSms {

    /** 私有构造器：常量类禁止实例化（范式同 {@code ErrorCode}）。 */
    private NfrSms() {
        throw new AssertionError("NfrSms 是常量类，不可实例化");
    }

    /** 验证码位数（PRD §12.2 6 位数字）。 */
    public static final int CODE_LENGTH = 6;

    /** 阿里云短信上游超时（秒）。 */
    public static final int UPSTREAM_TIMEOUT_SECONDS = 5;
}
