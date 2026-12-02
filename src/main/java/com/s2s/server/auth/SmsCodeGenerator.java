package com.s2s.server.auth;

/**
 * 验证码生成端口：把「码的内容」从发送渠道里抽出来。
 *
 * <p>dev 桩必须固定 {@link SmsCodePolicy#DEBUG_CODE}（白名单收口）；
 * 真实渠道必须随机（否则任何人可用固定码登录任意号码）。
 */
public interface SmsCodeGenerator {

    /**
     * 生成一条新验证码。
     *
     * @return 验证码字符串；长度与字符集由实现保证（真实渠道为 6 位数字）
     */
    String nextCode();
}
