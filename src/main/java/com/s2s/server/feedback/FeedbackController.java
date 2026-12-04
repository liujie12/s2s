package com.s2s.server.feedback;

import com.s2s.server.common.error.BizException;
import com.s2s.server.common.error.ErrorCode;
import com.s2s.server.common.idempotency.Idempotent;
import com.s2s.server.common.ratelimit.RateLimitKeys;
import com.s2s.server.common.web.AuthContext;
import com.s2s.server.common.web.ClientIp;
import com.s2s.server.feedback.dto.FeedbackRequest;
import com.s2s.server.feedback.dto.FeedbackResponse;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;

/**
 * 意见反馈控制器（{@code POST /feedback}；方案 §3.1）。
 *
 * <p><b>游客可调</b>：openapi 声明 {@code security: []}，故不要求登录态——
 * 取 {@link AuthContext#currentUserId(HttpServletRequest)} 即可，游客为 {@code null}。
 * 滥用面由「设备头必填 + 设备 5/日 + IP 20/日 + 匿名幂等键」四层钳制。</p>
 *
 * <p><b>幂等走匿名键</b>：{@code @Idempotent(anonymous = true)} →
 * {@code idem:dev:{X-Device-Id}:{key}}（缺/非法设备头降级 {@code idem:anon:{key}}），
 * 与短信登录同款，不改拦截器。</p>
 *
 * <p><b>入口校验</b>：设备头必须是合法 UUID v4、类目必须命中四值白名单——两者都是
 * 客户端参数错误（{@code 40001}）。设备头不合法时若继续，设备维限频轨会被跳过
 * （KTD14），等于放开设备额度；类目非法则会落到 MySQL {@code ENUM} 约束变 {@code 50001}。</p>
 */
@RestController
public class FeedbackController {

    /** X-Device-Id 请求头名（契约三头之一，详设 §3.2）。 */
    private static final String DEVICE_ID_HEADER = "X-Device-Id";

    private final FeedbackService feedbackService;

    /**
     * 构造意见反馈控制器。
     *
     * @param feedbackService 反馈提交服务（敏感词 + 日限 + 落库）
     */
    public FeedbackController(FeedbackService feedbackService) {
        this.feedbackService = feedbackService;
    }

    /**
     * 提交意见反馈（{@code POST /feedback}）。
     *
     * @param request     反馈载荷（{@code category}/{@code content} 必填；长度由 Bean Validation 校验）
     * @param httpRequest 当前请求（取设备头、客户端 IP 与可选登录态）
     * @return {@link FeedbackResponse} 反馈 ID + {@code pending}
     * @throws BizException {@code 40001} 设备头缺失/非法或类目非白名单；
     *                      {@code 40901} 命中敏感词；{@code 42903} 设备/IP 日限超限
     */
    @PostMapping("/feedback")
    @Idempotent(anonymous = true)
    public FeedbackResponse submit(@Valid @RequestBody FeedbackRequest request,
            HttpServletRequest httpRequest) {
        String deviceId = httpRequest.getHeader(DEVICE_ID_HEADER);
        if (!RateLimitKeys.isValidDeviceId(deviceId)) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
        if (!FeedbackCategory.isValid(request.category())) {
            throw BizException.of(ErrorCode.PARAM_INVALID);
        }
        return feedbackService.submit(AuthContext.currentUserId(httpRequest), deviceId,
                ClientIp.of(httpRequest), request);
    }
}
