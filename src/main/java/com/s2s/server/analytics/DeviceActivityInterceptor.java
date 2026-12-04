package com.s2s.server.analytics;

import com.s2s.server.common.web.AuthContext;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;
import org.springframework.web.method.HandlerMethod;
import org.springframework.web.servlet.HandlerInterceptor;

/**
 * 设备活跃采集拦截器（方案 §5.1）。
 *
 * <p><b>在横切链中的位置</b>：注册在 Auth → RateLimit → Idempotency 之后，
 * 作为<b>只读观测者</b>追加在链尾，不参与鉴权、限流、幂等判定，也不改变
 * 既有三段链序。放在鉴权之后是为了拿到 {@link AuthContext} 写入的登录态。</p>
 *
 * <p><b>过滤面</b>：只处理 {@link HandlerMethod}（排除静态资源与错误派发），
 * 并显式跳过 {@code /admin/**}、{@code /error}、{@code /actuator/**}——
 * 后台请求与健康检查不应计入 C 端日活。</p>
 *
 * <p><b>失败静默</b>：采集异常不得影响业务响应，异常在此兜底为 WARN。</p>
 */
@Component
public class DeviceActivityInterceptor implements HandlerInterceptor {

    /** 日志（采集异常只记 WARN）。 */
    private static final Logger log = LoggerFactory.getLogger(DeviceActivityInterceptor.class);

    /** 设备标识请求头名（PRD §12.5；匿名幂等键与设备维限频同源）。 */
    private static final String X_DEVICE_ID_HEADER = "X-Device-Id";

    private final DeviceActivityService deviceActivityService;

    /**
     * 构建设备活跃采集拦截器。
     *
     * @param deviceActivityService 设备日活采集服务
     */
    public DeviceActivityInterceptor(DeviceActivityService deviceActivityService) {
        this.deviceActivityService = deviceActivityService;
    }

    /**
     * 请求进入控制器前采集一次活跃（幂等）。
     *
     * @param request  当前请求（读取 URI、设备头与登录态）
     * @param response 当前响应（本拦截器不写响应）
     * @param handler  目标处理器
     * @return boolean 恒为 {@code true}（观测者不阻断请求）
     */
    @Override
    public boolean preHandle(HttpServletRequest request, HttpServletResponse response,
            Object handler) {
        if (!(handler instanceof HandlerMethod)) {
            return true;
        }
        String uri = request.getRequestURI();
        if (uri.startsWith("/admin/") || uri.startsWith("/error") || uri.startsWith("/actuator")) {
            return true;
        }
        try {
            deviceActivityService.record(request.getHeader(X_DEVICE_ID_HEADER),
                    AuthContext.currentUserId(request));
        } catch (RuntimeException exception) {
            // 服务内部已分别兜底 Redis/DB 异常；此处兜住未预期异常，绝不打断业务
            log.warn("设备活跃采集未预期异常，已忽略", exception);
        }
        return true;
    }
}
