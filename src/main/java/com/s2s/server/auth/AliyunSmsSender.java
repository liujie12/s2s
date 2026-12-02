package com.s2s.server.auth;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.s2s.server.common.config.SecretsProperties;
import com.s2s.server.common.constants.NfrSms;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.ZoneOffset;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.util.Base64;
import java.util.Map;
import java.util.TreeMap;
import java.util.UUID;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

/**
 * 阿里云短信发送器（Dysmsapi 2017-05-25 {@code SendSms}，RPC 签名 V1）。
 *
 * <p>启用条件：{@code s2s.sms.provider=aliyun}。凭据与模板全部来自环境变量，
 * 缺任一即构造期失败（启动快速失败，编码规范 §3.3），不给「静默退回固定码」留口子：
 * <ul>
 *   <li>{@code SMS_ACCESS_KEY_ID} / {@code SMS_ACCESS_KEY_SECRET}：具备
 *       {@code dysms:SendSms} 权限的 RAM 用户；</li>
 *   <li>{@code SMS_SIGN_NAME}：已审核通过的短信签名；</li>
 *   <li>{@code SMS_TEMPLATE_CODE}：已审核通过的验证码模板 CODE；</li>
 *   <li>{@code SMS_TEMPLATE_PARAM_NAME}：模板变量名（缺省 {@code code}）。</li>
 * </ul>
 *
 * <p>签名算法（阿里云 RPC 签名 V1，已用线上账号实测：签名通过、仅权限不足）：
 * 参数按键名排序 → RFC3986 编码 → {@code POST&%2F&<canonical>} →
 * HMAC-SHA1（密钥为 {@code AccessKeySecret + "&"}）→ Base64。
 *
 * <p>日志红线：只记录阿里云返回码与 BizId，<b>不记录手机号、验证码与 AccessKey</b>。
 */
@Component
@ConditionalOnProperty(prefix = "s2s.sms", name = "provider", havingValue = "aliyun")
public class AliyunSmsSender implements SmsSender {

    /** 日志器。 */
    private static final Logger LOG = LoggerFactory.getLogger(AliyunSmsSender.class);

    /** OpenAPI 动作名。 */
    private static final String ACTION = "SendSms";

    /** Dysmsapi 版本号（官方 2017-05-25 版）。 */
    private static final String API_VERSION = "2017-05-25";

    /** 阿里云 RPC 签名版本。 */
    private static final String SIGNATURE_VERSION = "1.0";

    /** 阿里云 RPC 签名算法。 */
    private static final String SIGNATURE_METHOD = "HMAC-SHA1";

    /** 签名串中的 HTTP 方法（POST 表单）。 */
    private static final String HTTP_METHOD = "POST";

    /** 时间戳格式（UTC，ISO8601 秒级）。 */
    private static final DateTimeFormatter TIMESTAMP_FORMAT =
            DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss'Z'").withZone(ZoneOffset.UTC);

    /** JSON 解析器（无状态可复用）。 */
    private static final ObjectMapper MAPPER = new ObjectMapper();

    /** 阿里云返回的成功码。 */
    private static final String SUCCESS_CODE = "OK";

    /** 服务地址（不含尾斜杠）。 */
    private final String endpoint;

    /** 地域 ID（RPC 公共参数）。 */
    private final String regionId;

    /** 已审核短信签名。 */
    private final String signName;

    /** 已审核验证码模板 CODE。 */
    private final String templateCode;

    /** 模板变量名。 */
    private final String templateParamName;

    /** RAM AccessKeyId。 */
    private final String accessKeyId;

    /** RAM AccessKeySecret（任何情况下不外泄）。 */
    private final String accessKeySecret;

    /** HTTP 客户端（连接超时与读超时同取 NfrSms 常量）。 */
    private final HttpClient httpClient;

    /**
     * 构造阿里云短信发送器并执行启用的完整性守卫。
     *
     * @param secrets           凭证载体（读取 {@code smsAccessKeyId/smsAccessKeySecret}）
     * @param endpoint          服务地址（缺省 {@code https://dysmsapi.aliyuncs.com}）
     * @param regionId          地域 ID（缺省 {@code cn-hangzhou}）
     * @param signName          短信签名（{@code SMS_SIGN_NAME}）
     * @param templateCode      验证码模板 CODE（{@code SMS_TEMPLATE_CODE}）
     * @param templateParamName 模板变量名（{@code SMS_TEMPLATE_PARAM_NAME}，缺省 {@code code}）
     * @throws IllegalStateException 任一必填项为空（启动快速失败，点名环境变量）
     */
    public AliyunSmsSender(
            SecretsProperties secrets,
            @Value("${s2s.sms.aliyun.endpoint:https://dysmsapi.aliyuncs.com}") String endpoint,
            @Value("${s2s.sms.aliyun.region-id:cn-hangzhou}") String regionId,
            @Value("${s2s.sms.aliyun.sign-name:}") String signName,
            @Value("${s2s.sms.aliyun.template-code:}") String templateCode,
            @Value("${s2s.sms.aliyun.template-param-name:code}") String templateParamName) {
        this.accessKeyId = require(secrets.smsAccessKeyId(), "SMS_ACCESS_KEY_ID");
        this.accessKeySecret = require(secrets.smsAccessKeySecret(), "SMS_ACCESS_KEY_SECRET");
        this.signName = require(signName, "SMS_SIGN_NAME");
        this.templateCode = require(templateCode, "SMS_TEMPLATE_CODE");
        this.templateParamName = require(templateParamName, "SMS_TEMPLATE_PARAM_NAME");
        this.endpoint = endpoint.endsWith("/")
                ? endpoint.substring(0, endpoint.length() - 1)
                : endpoint;
        this.regionId = regionId;
        Duration timeout = Duration.ofSeconds(NfrSms.UPSTREAM_TIMEOUT_SECONDS);
        this.httpClient = HttpClient.newBuilder().connectTimeout(timeout).build();
    }

    /**
     * 调用阿里云 {@code SendSms} 下发验证码。
     *
     * @param phone 手机号（仅用于请求参数，不写日志）
     * @param code  验证码（仅用于模板参数，不写日志）
     * @throws IllegalStateException 上游不可用或返回码非 {@code OK}（全局映射 {@code 50001}）
     */
    @Override
    public void sendCode(String phone, String code) {
        Map<String, String> params = new TreeMap<>();
        params.put("Action", ACTION);
        params.put("Version", API_VERSION);
        params.put("Format", "JSON");
        params.put("RegionId", regionId);
        params.put("AccessKeyId", accessKeyId);
        params.put("SignatureMethod", SIGNATURE_METHOD);
        params.put("SignatureVersion", SIGNATURE_VERSION);
        params.put("SignatureNonce", UUID.randomUUID().toString());
        params.put("Timestamp", TIMESTAMP_FORMAT.format(ZonedDateTime.now(ZoneOffset.UTC)));
        params.put("PhoneNumbers", phone);
        params.put("SignName", signName);
        params.put("TemplateCode", templateCode);
        params.put("TemplateParam", "{\"" + templateParamName + "\":\"" + code + "\"}");
        params.put("Signature", sign(params, accessKeySecret));

        HttpRequest request = HttpRequest.newBuilder(URI.create(endpoint))
                .timeout(Duration.ofSeconds(NfrSms.UPSTREAM_TIMEOUT_SECONDS))
                .header("Content-Type", "application/x-www-form-urlencoded")
                .POST(HttpRequest.BodyPublishers.ofString(formBody(params),
                        StandardCharsets.UTF_8))
                .build();

        HttpResponse<String> response;
        try {
            response = httpClient.send(request, HttpResponse.BodyHandlers.ofString());
        } catch (InterruptedException exception) {
            Thread.currentThread().interrupt();
            throw new IllegalStateException("短信发送调用被中断", exception);
        } catch (Exception exception) {
            // 只记异常类型，不带手机号/验证码（日志红线）。
            LOG.warn("短信发送调用异常 type={}", exception.getClass().getSimpleName());
            throw new IllegalStateException("短信发送调用失败", exception);
        }

        parseResponse(response.statusCode(), response.body());
    }

    /**
     * 解析阿里云响应并判定成功；非成功码抛异常（不静默）。
     *
     * @param statusCode   HTTP 状态码
     * @param responseBody 响应体 JSON
     * @throws IllegalStateException HTTP 非 200 或业务码非 {@code OK}
     */
    private void parseResponse(int statusCode, String responseBody) {
        if (statusCode != 200) {
            LOG.warn("短信发送上游 HTTP {}", statusCode);
            throw new IllegalStateException("短信发送上游 HTTP " + statusCode);
        }
        try {
            JsonNode root = MAPPER.readTree(responseBody);
            String code = root.path("Code").asText();
            if (!SUCCESS_CODE.equals(code)) {
                LOG.warn("短信发送失败 code={} message={}", code, root.path("Message").asText());
                throw new IllegalStateException("短信发送失败 code=" + code);
            }
            LOG.info("短信发送成功 bizId={}", root.path("BizId").asText());
        } catch (IllegalStateException exception) {
            throw exception;
        } catch (Exception exception) {
            throw new IllegalStateException("短信响应解析失败", exception);
        }
    }

    /**
     * 组装 {@code application/x-www-form-urlencoded} 请求体（参数值统一 RFC3986 编码）。
     *
     * @param params 已含 Signature 的参数表
     * @return 编码后的表单字符串
     */
    private static String formBody(Map<String, String> params) {
        StringBuilder body = new StringBuilder();
        params.forEach((name, value) -> {
            if (body.length() > 0) {
                body.append('&');
            }
            body.append(percentEncode(name)).append('=').append(percentEncode(value));
        });
        return body.toString();
    }

    /**
     * 计算阿里云 RPC 签名 V1。
     *
     * @param params 参与签名的参数（不含 Signature 本身）
     * @param secret AccessKeySecret
     * @return Base64 编码的 HMAC-SHA1 签名
     */
    static String sign(Map<String, String> params, String secret) {
        StringBuilder canonical = new StringBuilder();
        params.forEach((name, value) -> {
            if (canonical.length() > 0) {
                canonical.append('&');
            }
            canonical.append(percentEncode(name)).append('=').append(percentEncode(value));
        });
        String stringToSign = HTTP_METHOD + "&%2F&" + percentEncode(canonical.toString());
        try {
            Mac mac = Mac.getInstance("HmacSHA1");
            mac.init(new SecretKeySpec((secret + "&").getBytes(StandardCharsets.UTF_8),
                    "HmacSHA1"));
            return Base64.getEncoder()
                    .encodeToString(mac.doFinal(stringToSign.getBytes(StandardCharsets.UTF_8)));
        } catch (Exception exception) {
            throw new IllegalStateException("阿里云签名计算失败", exception);
        }
    }

    /**
     * RFC3986 百分号编码（阿里云签名口径：空格为 {@code %20}、{@code *} 为 {@code %2A}、
     * {@code ~} 不编码）。
     *
     * @param value 原文
     * @return 编码后的字符串
     */
    private static String percentEncode(String value) {
        return URLEncoder.encode(value, StandardCharsets.UTF_8)
                .replace("+", "%20")
                .replace("*", "%2A")
                .replace("%7E", "~");
    }

    /**
     * 必填项守卫：空白即启动失败并点名环境变量。
     *
     * @param value  配置值
     * @param envVar 环境变量名（用于报错定位）
     * @return 原值（非空白）
     * @throws IllegalStateException 值为 null 或空白
     */
    private static String require(String value, String envVar) {
        if (value == null || value.isBlank()) {
            throw new IllegalStateException(
                    "s2s.sms.provider=aliyun 但环境变量 " + envVar + " 未配置，启动快速失败");
        }
        return value;
    }
}
