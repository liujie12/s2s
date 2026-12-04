package com.s2s.server.feedback;

import com.s2s.server.common.crypto.DeviceFingerprint;
import com.s2s.server.common.crypto.Pepper;
import com.s2s.server.common.moderation.SensitiveWordChecker;
import com.s2s.server.common.ratelimit.RateLimitEntries;
import com.s2s.server.common.ratelimit.RateLimitTrack;
import com.s2s.server.common.ratelimit.RateLimiter;
import com.s2s.server.feedback.dto.FeedbackRequest;
import com.s2s.server.feedback.dto.FeedbackResponse;
import com.s2s.server.feedback.entity.FeedbackEntity;
import com.s2s.server.feedback.mapper.FeedbackMapper;
import java.time.Clock;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.util.ArrayList;
import java.util.List;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Service;

/**
 * 意见反馈提交服务（方案 §3 / §5.3）。
 *
 * <p><b>链路次序</b>：敏感词 → 设备/IP 日限 → 设备指纹 → 落库。
 * 敏感词先判，命中即 {@code 40901} 且<b>不推进限频计数、不落库</b>——正文非法
 * 不消耗用户当日额度；日限后判，只有合法提交才占额度。</p>
 *
 * <p><b>游客可提交</b>：{@code user_id} 可为 {@code null}，但 {@code device_hash}
 * 必写（游客归属与设备维限频的唯一维度）。设备头合法性由 controller 在入口校验。</p>
 *
 * <p><b>限频复用既有能力</b>：设备 5/日、IP 20/日两轨由 {@link RateLimitTrack#FEEDBACK_DEV}
 * / {@link RateLimitTrack#FEEDBACK_IP} 承载，超限码复用 {@code 42903} 并经
 * {@link RateLimiter} 携带 {@code Retry-After}（PRD §12.5：不新增错误码）。</p>
 */
@Service
public class FeedbackService {

    /** 新建反馈的初始状态（DDL 默认值 {@code pending}）。 */
    static final String STATUS_PENDING = "pending";

    /** 业务日时区：与限频自然日窗口一致。 */
    private static final ZoneId ZONE = ZoneId.of("Asia/Shanghai");

    /** 反馈持久层。 */
    private final FeedbackMapper feedbackMapper;

    /** 敏感词检测（与发布链路同一实现，命中抛 {@code 40901}）。 */
    private final SensitiveWordChecker sensitiveWordChecker;

    /** 限频计数唯一执行处。 */
    private final RateLimiter rateLimiter;

    /** HMAC pepper 列表（设备指纹不可逆化）。 */
    private final List<Pepper> peppers;

    /** 业务日时钟。 */
    private final Clock clock;

    /**
     * 生产构造器（Spring 注入）。
     *
     * <p>两个构造器必须显式 {@code @Autowired}（测试可注入固定时钟，
     * 范式同 {@code DeviceActivityService}）。</p>
     *
     * @param feedbackMapper      反馈持久层
     * @param sensitiveWordChecker 敏感词检测（与发布链路同一实现）
     * @param rateLimiter         限频计数唯一执行处
     * @param peppers             HMAC pepper 列表（设备指纹不可逆化）
     */
    @Autowired
    public FeedbackService(FeedbackMapper feedbackMapper, SensitiveWordChecker sensitiveWordChecker,
            RateLimiter rateLimiter, List<Pepper> peppers) {
        this(feedbackMapper, sensitiveWordChecker, rateLimiter, peppers, Clock.system(ZONE));
    }

    /**
     * 测试构造器（可注入固定时钟）。
     *
     * @param feedbackMapper      反馈持久层
     * @param sensitiveWordChecker 敏感词检测
     * @param rateLimiter         限频计数器
     * @param peppers             HMAC pepper 列表
     * @param clock               业务日时钟
     */
    FeedbackService(FeedbackMapper feedbackMapper, SensitiveWordChecker sensitiveWordChecker,
            RateLimiter rateLimiter, List<Pepper> peppers, Clock clock) {
        this.feedbackMapper = feedbackMapper;
        this.sensitiveWordChecker = sensitiveWordChecker;
        this.rateLimiter = rateLimiter;
        this.peppers = peppers;
        this.clock = clock;
    }

    /**
     * 提交一条意见反馈。
     *
     * @param userId     当前登录用户；游客为 {@code null}
     * @param deviceId   设备标识（{@code X-Device-Id}，controller 已校验为合法 UUID v4）
     * @param clientIp   客户端 IP（{@link com.s2s.server.common.web.ClientIp} 解析）
     * @param request    反馈入参（类目已由 controller 按白名单校验）
     * @return {@link FeedbackResponse} 反馈 ID + {@code pending}
     * @throws com.s2s.server.common.error.BizException 命中敏感词 {@code 40901}；
     *         设备/IP 日限超限 {@code 42903}（带 {@code Retry-After}）
     */
    public FeedbackResponse submit(Long userId, String deviceId, String clientIp,
            FeedbackRequest request) {
        sensitiveWordChecker.check(request.content());
        checkDailyLimits(userId, deviceId, clientIp);

        FeedbackEntity entity = new FeedbackEntity();
        entity.setUserId(userId);
        entity.setDeviceHash(DeviceFingerprint.hashHex(deviceId, peppers));
        entity.setCategory(request.category());
        entity.setContent(request.content());
        entity.setAppVersion(request.appVersion());
        entity.setStatus(STATUS_PENDING);
        entity.setCreatedAt(LocalDateTime.now(clock));
        feedbackMapper.insert(entity);

        return new FeedbackResponse(entity.getId(), STATUS_PENDING);
    }

    /**
     * 设备维 5 条/日 + IP 维 20 条/日（任一超限即 {@code 42903}）。
     *
     * <p>两轨一次提交给 {@link RateLimiter}：多轨同时超限时取最大剩余秒数作为
     * {@code Retry-After}，响应不区分命中维度（风控阈值不外泄）。</p>
     *
     * @param userId   当前登录用户（游客为 {@code null}；反馈两轨都不依赖账号维）
     * @param deviceId 设备标识
     * @param clientIp 客户端 IP
     */
    private void checkDailyLimits(Long userId, String deviceId, String clientIp) {
        LocalDate today = LocalDate.now(clock);
        RateLimitEntries.RateLimitDimensions dimensions =
                RateLimitEntries.RateLimitDimensions.of(userId, deviceId, clientIp, today);
        List<RateLimiter.RateLimitEntry> entries = new ArrayList<>();
        entries.addAll(RateLimitEntries.forTrack(RateLimitTrack.FEEDBACK_DEV, dimensions));
        entries.addAll(RateLimitEntries.forTrack(RateLimitTrack.FEEDBACK_IP, dimensions));
        rateLimiter.incrementAndCheck(entries);
    }
}
