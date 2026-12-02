package com.s2s.server.auth;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

/**
 * dev 桩短信发送器：不调用任何真实渠道，仅让验证码链路可端到端跑通。
 *
 * <p>启用条件：{@code s2s.sms.provider} 缺省或为 {@code stub}。验证码由
 * {@link StubSmsCodeGenerator} 固定为 {@link SmsCodePolicy#DEBUG_CODE}，
 * 配合内测白名单把可登录范围收敛到名单内号码。
 */
@Component
@ConditionalOnProperty(prefix = "s2s.sms", name = "provider", havingValue = "stub",
        matchIfMissing = true)
public class StubSmsSender implements SmsSender {

    /**
     * dev 桩不发送短信（验证码固定，联调时直接输入固定码）。
     *
     * @param phone 手机号（本实现不消费）
     * @param code  验证码（本实现不消费）
     */
    @Override
    public void sendCode(String phone, String code) {
        // 刻意空实现：dev/staging 无短信服务商，固定码即可完成登录联调。
    }
}
