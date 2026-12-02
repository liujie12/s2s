package com.s2s.server.auth;

/**
 * 短信发送端口（登录验证码渠道）。
 *
 * <p>把「生成验证码」与「把码送到用户手机」解耦：{@link SmsService} 只依赖本接口，
 * dev 桩与真实阿里云渠道各出一个实现，由 {@code s2s.sms.provider} 选择。
 * 新增渠道只需实现本接口，不动验证码生成、限频、白名单与 Redis 存储。
 */
public interface SmsSender {

    /**
     * 把验证码发送到指定手机号。
     *
     * @param phone 中国大陆手机号（11 位，已通过白名单与限频校验）
     * @param code  验证码（stub 固定码或真实随机码，由 {@link SmsCodeGenerator} 产出）
     * @throws IllegalStateException 上游不可用/返回失败；由全局异常处理映射 {@code 50001}
     */
    void sendCode(String phone, String code);
}
