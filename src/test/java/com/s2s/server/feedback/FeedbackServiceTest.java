package com.s2s.server.feedback;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

import com.s2s.server.common.constants.NfrFeedback;
import com.s2s.server.common.crypto.Pepper;
import com.s2s.server.common.error.BizException;
import com.s2s.server.common.error.ErrorCode;
import com.s2s.server.common.moderation.SensitiveWordChecker;
import com.s2s.server.common.ratelimit.RateLimiter;
import com.s2s.server.feedback.dto.FeedbackRequest;
import com.s2s.server.feedback.dto.FeedbackResponse;
import com.s2s.server.feedback.entity.FeedbackEntity;
import com.s2s.server.feedback.mapper.FeedbackMapper;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.util.List;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

/**
 * 意见反馈提交服务测试（方案 §3 / §5.3）。
 *
 * <p>覆盖四条关键口径：游客可提交且 user_id 为空、设备指纹只存 64 位十六进制；
 * 命中敏感词不落库也不占日限额度；设备 5/日 + IP 20/日两轨同时提交计数；
 * 登录用户写入 user_id。</p>
 */
class FeedbackServiceTest {

    /** 合法 UUID v4（第三组版本位 4、第四组变体位 b）。 */
    private static final String DEVICE_ID = "6f9619ff-8b86-4d01-b42d-00c04fc964ff";

    /** 业务时刻 2026-12-04 10:00（Asia/Shanghai）。 */
    private static final Clock CLOCK =
            Clock.fixed(Instant.parse("2026-12-04T02:00:00Z"), ZoneId.of("Asia/Shanghai"));

    /** 合法正文（≥ 10 字）。 */
    private static final String CONTENT = "这里是一段满足最小长度的反馈正文";

    private FeedbackMapper feedbackMapper;
    private SensitiveWordChecker sensitiveWordChecker;
    private RateLimiter rateLimiter;
    private FeedbackService service;

    /**
     * 组装被测服务与 mock 依赖；insert 回填自增 ID。
     *
     * @return void
     */
    @BeforeEach
    void setUp() {
        feedbackMapper = mock(FeedbackMapper.class);
        sensitiveWordChecker = mock(SensitiveWordChecker.class);
        rateLimiter = mock(RateLimiter.class);
        when(feedbackMapper.insert(any(FeedbackEntity.class))).thenAnswer(invocation -> {
            FeedbackEntity entity = invocation.getArgument(0);
            entity.setId(42L);
            return 1;
        });
        Pepper pepper = new Pepper(1, "0123456789abcdef0123456789abcdef"
                .getBytes(StandardCharsets.UTF_8));
        service = new FeedbackService(feedbackMapper, sensitiveWordChecker, rateLimiter,
                List.of(pepper), CLOCK);
    }

    /** 游客提交：user_id 为空、设备指纹不可逆、状态 pending。 */
    @Test
    @DisplayName("游客提交写入空 user_id 与设备指纹")
    void guestSubmitWritesDeviceHashOnly() {
        FeedbackResponse response = service.submit(null, DEVICE_ID, "1.2.3.4",
                new FeedbackRequest("bug", CONTENT, "1.0.0"));

        FeedbackEntity saved = capturedEntity();
        assertThat(saved.getUserId()).isNull();
        assertThat(saved.getDeviceHash()).hasSize(64).matches("[0-9a-f]{64}");
        assertThat(saved.getCategory()).isEqualTo("bug");
        assertThat(saved.getContent()).isEqualTo(CONTENT);
        assertThat(saved.getAppVersion()).isEqualTo("1.0.0");
        assertThat(saved.getStatus()).isEqualTo("pending");
        assertThat(saved.getCreatedAt()).isEqualTo(LocalDateTime.of(2026, 12, 4, 10, 0));
        assertThat(response.feedbackId()).isEqualTo(42L);
        assertThat(response.status()).isEqualTo("pending");
    }

    /** 登录用户提交：user_id 写入，设备指纹照写（两维都归因）。 */
    @Test
    @DisplayName("登录用户提交写入 user_id")
    void loggedInSubmitWritesUserId() {
        service.submit(7L, DEVICE_ID, "1.2.3.4",
                new FeedbackRequest("suggestion", CONTENT, null));

        FeedbackEntity saved = capturedEntity();
        assertThat(saved.getUserId()).isEqualTo(7L);
        assertThat(saved.getDeviceHash()).hasSize(64);
    }

    /** 敏感词命中：抛 40901，且既不计日限也不落库。 */
    @Test
    @DisplayName("敏感词命中不占额度也不落库")
    void sensitiveWordRejectedWithoutSideEffects() {
        doThrow(BizException.of(ErrorCode.SENSITIVE_WORD))
                .when(sensitiveWordChecker).check(CONTENT);

        assertThatThrownBy(() -> service.submit(null, DEVICE_ID, "1.2.3.4",
                new FeedbackRequest("other", CONTENT, null)))
                .isInstanceOf(BizException.class)
                .extracting(exception -> ((BizException) exception).getErrorCode())
                .isEqualTo(ErrorCode.SENSITIVE_WORD);

        verifyNoInteractions(rateLimiter);
        verify(feedbackMapper, never()).insert(any(FeedbackEntity.class));
    }

    /** 限频两轨：设备维 5/日 + IP 维 20/日同时提交，键前缀各自独立。 */
    @Test
    @DisplayName("提交时同送设备与 IP 两轨日限")
    void submitsDeviceAndIpDailyLimits() {
        service.submit(null, DEVICE_ID, "1.2.3.4",
                new FeedbackRequest("experience", CONTENT, null));

        @SuppressWarnings("unchecked")
        ArgumentCaptor<List<RateLimiter.RateLimitEntry>> captor =
                ArgumentCaptor.forClass(List.class);
        verify(rateLimiter).incrementAndCheck(captor.capture());
        List<RateLimiter.RateLimitEntry> entries = captor.getValue();

        assertThat(entries).hasSize(2);
        assertThat(entries.get(0).key()).startsWith("rl:feedback:dev:").contains(DEVICE_ID);
        assertThat(entries.get(0).limit()).isEqualTo(NfrFeedback.DEVICE_DAILY_LIMIT);
        assertThat(entries.get(1).key()).isEqualTo("rl:feedback:ip:1.2.3.4:1d:20261204");
        assertThat(entries.get(1).limit()).isEqualTo(NfrFeedback.IP_DAILY_LIMIT);
        assertThat(entries).allSatisfy(entry ->
                assertThat(entry.overflowCode()).isEqualTo(ErrorCode.CIRCUIT_BROKEN));
    }

    /**
     * 取出落库实体（断言 feedbackMapper.insert 的实参）。
     *
     * @return {@link FeedbackEntity} 实际传入持久层的实体
     */
    private FeedbackEntity capturedEntity() {
        ArgumentCaptor<FeedbackEntity> captor = ArgumentCaptor.forClass(FeedbackEntity.class);
        verify(feedbackMapper).insert(captor.capture());
        return captor.getValue();
    }
}
