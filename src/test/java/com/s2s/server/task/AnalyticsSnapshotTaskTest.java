package com.s2s.server.task;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import com.s2s.server.analytics.mapper.AnalyticsMapper;
import java.math.BigDecimal;
import java.time.Clock;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

/**
 * 指标日快照任务测试（方案 §2 / §5.2）。
 *
 * <p>覆盖：昨日日指标逐项落快照；转化率按四舍五入保留 6 位；分母为 0 时不写比率行。</p>
 */
class AnalyticsSnapshotTaskTest {

    /** 业务日 2026-12-04 10:00（Asia/Shanghai），昨日 = 2026-12-03。 */
    private static final Clock CLOCK =
            Clock.fixed(Instant.parse("2026-12-04T02:00:00Z"), ZoneId.of("Asia/Shanghai"));

    private static final LocalDate YESTERDAY = LocalDate.of(2026, 12, 3);

    private AnalyticsMapper analyticsMapper;
    private AnalyticsSnapshotTask task;

    /**
     * 组装被测任务与 mock 持久层。
     *
     * @return void
     */
    @BeforeEach
    void setUp() {
        analyticsMapper = mock(AnalyticsMapper.class);
        task = new AnalyticsSnapshotTask(analyticsMapper, CLOCK);
    }

    /** 日指标与转化率写入；2 / 4 = 0.500000。 */
    @Test
    @DisplayName("昨日指标落快照并计算转化率")
    void snapshotWritesDailyMetricsAndRate() {
        when(analyticsMapper.countRegisteredUsers(any(), any())).thenReturn(10);
        when(analyticsMapper.countGuestDevices(any())).thenReturn(3);
        when(analyticsMapper.countActiveUsers(any())).thenReturn(4);
        when(analyticsMapper.countActiveDevices(any())).thenReturn(7);
        when(analyticsMapper.countConversationUsers(any(), any())).thenReturn(2, 6);
        when(analyticsMapper.countContactReveals(any(), any())).thenReturn(1);
        when(analyticsMapper.countFeedback(any(), any())).thenReturn(5);
        when(analyticsMapper.countActiveUsersBetween(any(), any())).thenReturn(20);

        task.snapshot();

        verify(analyticsMapper).upsertMetric(eq(YESTERDAY), eq("registered_users_daily"),
                eq(BigDecimal.valueOf(10)), any());
        verify(analyticsMapper).upsertMetric(eq(YESTERDAY), eq("conversation_rate_daily"),
                eq(new BigDecimal("0.500000")), any());
        verify(analyticsMapper).upsertMetric(eq(YESTERDAY), eq("conversation_rate_7d"),
                eq(new BigDecimal("0.300000")), any());
        // 7 个计数 + 2 个比率；留存 cohort 分母为 0 时不写
        verify(analyticsMapper, times(9)).upsertMetric(any(), anyString(), any(), any());
    }

    /** 分母为 0：不写当日转化率（不写 0 冒充指标）。 */
    @Test
    @DisplayName("分母为 0 时不写转化率")
    void zeroDenominatorSkipsRate() {
        when(analyticsMapper.countRegisteredUsers(any(), any())).thenReturn(1);
        when(analyticsMapper.countActiveUsers(any())).thenReturn(0);
        when(analyticsMapper.countActiveUsersBetween(any(), any())).thenReturn(0);

        task.snapshot();

        verify(analyticsMapper, never()).upsertMetric(any(), eq("conversation_rate_daily"),
                any(), any());
        verify(analyticsMapper, never()).upsertMetric(any(), eq("conversation_rate_7d"),
                any(), any());
    }
}
