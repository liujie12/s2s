package com.s2s.server.auth;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.s2s.server.common.config.SecretsProperties;
import com.sun.net.httpserver.HttpServer;
import java.net.InetSocketAddress;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.TreeMap;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.Test;

/**
 * {@link AliyunSmsSender} 单测：签名正确性、启用守卫、请求参数与失败传播。
 *
 * <p>签名算法已用生产账号实测（签名通过、仅 RAM 权限不足），本测试用固定输入向量
 * 锁定算法实现不漂移；HTTP 层用 JDK 自带 {@link HttpServer} 本地桩，不出外网。
 */
class AliyunSmsSenderTest {

    /**
     * 构造测试用凭证载体。
     *
     * @param smsAccessKeyId     短信 AK ID（可为 null，用于启用地守测试）
     * @param smsAccessKeySecret 短信 AK Secret
     * @return {@link SecretsProperties} 其余字段填测试假值
     */
    private static SecretsProperties secrets(String smsAccessKeyId, String smsAccessKeySecret) {
        return new SecretsProperties(
                "db-pass", "redis-pass", "{}", "{}", "oss-id", "oss-secret",
                "j".repeat(32), smsAccessKeyId, smsAccessKeySecret, null, null, null, null);
    }

    /**
     * 签名向量：固定参数下必须得到固定签名（算法漂移即失败）。
     *
     * @return void；断言失败即签名实现与阿里云口径不一致
     */
    @Test
    void signMatchesKnownVector() {
        Map<String, String> params = new TreeMap<>();
        params.put("Action", "SendSms");
        params.put("Version", "2017-05-25");
        params.put("AccessKeyId", "test");
        params.put("SignatureNonce", "abc");
        params.put("Timestamp", "2026-12-02T00:00:00Z");

        assertThat(AliyunSmsSender.sign(params, "secret"))
                .isEqualTo("j5nOoKyGfq76wRDDup75ig68hJo=");
    }

    /**
     * 启用 aliyun 但缺 AK ID → 构造期快速失败并点名环境变量。
     *
     * @return void；断言失败即缺凭据仍能启动
     */
    @Test
    void constructorRejectsMissingAccessKeyId() {
        assertThatThrownBy(() -> new AliyunSmsSender(
                secrets(null, "sk"), "https://example.com", "cn-hangzhou", "签名", "SMS_1", "code"))
                .isInstanceOf(IllegalStateException.class)
                .hasMessageContaining("SMS_ACCESS_KEY_ID");
    }

    /**
     * 缺短信签名 → 构造期快速失败并点名环境变量。
     *
     * @return void；断言失败即空签名仍能启动
     */
    @Test
    void constructorRejectsBlankSignName() {
        assertThatThrownBy(() -> new AliyunSmsSender(
                secrets("ak", "sk"), "https://example.com", "cn-hangzhou", "", "SMS_1", "code"))
                .isInstanceOf(IllegalStateException.class)
                .hasMessageContaining("SMS_SIGN_NAME");
    }

    /**
     * 发送请求参数：Action/Phone/SignName/TemplateCode/TemplateParam/Signature 均按契约拼装。
     *
     * @return void；断言失败即请求参数或编码不符合阿里云 SendSms 口径
     */
    @Test
    void sendPostsExpectedFormParams() throws Exception {
        AtomicReference<String> captured = new AtomicReference<>();
        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/", exchange -> {
            captured.set(new String(exchange.getRequestBody().readAllBytes(),
                    StandardCharsets.UTF_8));
            byte[] body = "{\"Code\":\"OK\",\"BizId\":\"biz-1\"}"
                    .getBytes(StandardCharsets.UTF_8);
            exchange.sendResponseHeaders(200, body.length);
            exchange.getResponseBody().write(body);
            exchange.close();
        });
        server.start();
        try {
            String endpoint = "http://127.0.0.1:" + server.getAddress().getPort();
            AliyunSmsSender sender = new AliyunSmsSender(
                    secrets("ak", "sk"), endpoint, "cn-hangzhou", "找丫找", "SMS_1", "code");

            sender.sendCode("13800138000", "123456");
        } finally {
            server.stop(0);
        }

        Map<String, String> form = parseForm(captured.get());
        assertThat(form.get("Action")).isEqualTo("SendSms");
        assertThat(form.get("PhoneNumbers")).isEqualTo("13800138000");
        assertThat(form.get("SignName")).isEqualTo("找丫找");
        assertThat(form.get("TemplateCode")).isEqualTo("SMS_1");
        assertThat(form.get("TemplateParam")).isEqualTo("{\"code\":\"123456\"}");
        assertThat(form.get("Signature")).isNotBlank();
    }

    /**
     * 阿里云业务码非 OK → 抛异常（不静默吞，由全局映射 50001）。
     *
     * @return void；断言失败即失败响应被当成成功
     */
    @Test
    void sendThrowsWhenUpstreamReturnsErrorCode() throws Exception {
        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/", exchange -> {
            byte[] body = "{\"Code\":\"isv.BUSINESS_LIMIT_CONTROL\",\"Message\":\"限流\"}"
                    .getBytes(StandardCharsets.UTF_8);
            exchange.sendResponseHeaders(200, body.length);
            exchange.getResponseBody().write(body);
            exchange.close();
        });
        server.start();
        try {
            String endpoint = "http://127.0.0.1:" + server.getAddress().getPort();
            AliyunSmsSender sender = new AliyunSmsSender(
                    secrets("ak", "sk"), endpoint, "cn-hangzhou", "找丫找", "SMS_1", "code");

            assertThatThrownBy(() -> sender.sendCode("13800138000", "123456"))
                    .isInstanceOf(IllegalStateException.class)
                    .hasMessageContaining("isv.BUSINESS_LIMIT_CONTROL");
        } finally {
            server.stop(0);
        }
    }

    /**
     * 解析表单编码请求体。
     *
     * @param body 原始请求体
     * @return 参数名到解码后值的映射
     */
    private static Map<String, String> parseForm(String body) {
        Map<String, String> parsed = new TreeMap<>();
        for (String pair : body.split("&")) {
            int idx = pair.indexOf('=');
            parsed.put(URLDecoder.decode(pair.substring(0, idx), StandardCharsets.UTF_8),
                    URLDecoder.decode(pair.substring(idx + 1), StandardCharsets.UTF_8));
        }
        return parsed;
    }
}
