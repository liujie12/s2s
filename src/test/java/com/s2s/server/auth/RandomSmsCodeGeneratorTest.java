package com.s2s.server.auth;

import static org.assertj.core.api.Assertions.assertThat;

import com.s2s.server.common.constants.NfrSms;
import java.util.HashSet;
import java.util.Set;
import org.junit.jupiter.api.Test;

/**
 * {@link RandomSmsCodeGenerator} 单测：真实渠道验证码必须是 6 位数字且随机。
 */
class RandomSmsCodeGeneratorTest {

    /**
     * 生成 200 条码：均为 6 位数字，且不出现固定码（真实渠道不允许后门码）。
     *
     * @return void；断言失败即生成器位数/字符集/随机性不符
     */
    @Test
    void generatesSixDigitRandomCodes() {
        RandomSmsCodeGenerator generator = new RandomSmsCodeGenerator();
        Set<String> codes = new HashSet<>();
        for (int i = 0; i < 200; i++) {
            String code = generator.nextCode();
            assertThat(code).hasSize(NfrSms.CODE_LENGTH).containsOnlyDigits();
            codes.add(code);
        }
        assertThat(codes.size()).isGreaterThan(1);
        assertThat(codes).doesNotContain(SmsCodePolicy.DEBUG_CODE);
    }
}
