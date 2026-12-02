package com.s2s.server.auth;

import com.s2s.server.common.constants.NfrSms;
import java.security.SecureRandom;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

/**
 * 真实渠道验证码生成器：{@link NfrSms#CODE_LENGTH} 位数字，密码学随机。
 *
 * <p>启用条件：{@code s2s.sms.provider=aliyun}。与 <b>固定码</b> 互斥：
 * 真实渠道下任何固定码都等于后门，故本实现不提供任何默认值。
 */
@Component
@ConditionalOnProperty(prefix = "s2s.sms", name = "provider", havingValue = "aliyun")
public class RandomSmsCodeGenerator implements SmsCodeGenerator {

    /** 密码学随机源（进程内复用，线程安全）。 */
    private static final SecureRandom RANDOM = new SecureRandom();

    /**
     * 逐位生成数字验证码（避免依赖十进制位数的字面量上界）。
     *
     * @return 6 位数字字符串（允许前导 0，服务端按字符串比对）
     */
    @Override
    public String nextCode() {
        StringBuilder code = new StringBuilder(NfrSms.CODE_LENGTH);
        for (int i = 0; i < NfrSms.CODE_LENGTH; i++) {
            code.append(RANDOM.nextInt(10));
        }
        return code.toString();
    }
}
