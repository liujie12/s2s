package com.s2s.server.auth;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

/**
 * dev 桩验证码生成器：固定 {@link SmsCodePolicy#DEBUG_CODE}。
 *
 * <p>启用条件：{@code s2s.sms.provider} 缺省或为 {@code stub}。固定码只有在
 * {@code s2s.sms.whitelist} 收口下才可接受（部署操作手册 §4.2）。
 */
@Component
@ConditionalOnProperty(prefix = "s2s.sms", name = "provider", havingValue = "stub",
        matchIfMissing = true)
public class StubSmsCodeGenerator implements SmsCodeGenerator {

    /**
     * 返回 dev 桩固定码。
     *
     * @return {@link SmsCodePolicy#DEBUG_CODE}（888888）
     */
    @Override
    public String nextCode() {
        return SmsCodePolicy.DEBUG_CODE;
    }
}
