package com.s2s.server.analytics;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

import com.s2s.server.analytics.mapper.AnalyticsMapper;
import com.s2s.server.common.crypto.Pepper;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.util.List;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.data.redis.core.SetOperations;
import org.springframework.data.redis.core.StringRedisTemplate;

/**
 * 设备日活采集服务测试（方案 §5.1）。
 *
 * <p>覆盖四条关键口径：非法设备头不计活跃；首次出现才落库；进程内去重不重复触达 Redis；
 * Redis 故障时降级落库不丢数据。</p>
 */
class DeviceActivityServiceTest {

    /** 合法 UUID v4（第三组版本位 4、第四组变体位 b）。 */
    private static final String DEVICE_ID = "6f9619ff-8b86-4d01-b42d-00c04fc964ff";

    /** 业务日 2026-12-04 10:00（Asia/Shanghai）。 */
    private static final Clock CLOCK =
            Clock.fixed(Instant.parse("2026-12-04T02:00:00Z"), ZoneId.of("Asia/Shanghai"));

    private AnalyticsMapper analyticsMapper;
    private StringRedisTemplate redisTemplate;
    private SetOperations<String, String> setOperations;
    private DeviceActivityService service;

    /**
     * 组装被测服务与 mock 依赖。
     *
     * @return void
     */
    @BeforeEach
    @SuppressWarnings("unchecked")
    void setUp() {
        analyticsMapper = mock(AnalyticsMapper.class);
        redisTemplate = mock(StringRedisTemplate.class);
        setOperations = mock(SetOperations.class);
        when(redisTemplate.opsForSet()).thenReturn(setOperations);
        Pepper pepper = new Pepper(1, "0123456789abcdef0123456789abcdef"
                .getBytes(StandardCharsets.UTF_8));
        service = new DeviceActivityService(analyticsMapper, redisTemplate,
                List.of(pepper), CLOCK);
    }

    /** 非法设备头：不触达 Redis 与 DB。 */
    @Test
    @DisplayName("非法设备头不计活跃")
    void invalidDeviceIdIgnored() {
        service.record("not-a-uuid", 1L);
        verifyNoInteractions(redisTemplate, analyticsMapper);
    }

    /** 当日首次出现：落库一次，first_seen_day 取当日。 */
    @Test
    @DisplayName("首次出现写入设备日活")
    void firstAppearanceWritesRow() {
        when(setOperations.add(anyString(), anyString())).thenReturn(1L);
        when(analyticsMapper.selectFirstSeenDay(anyString())).thenReturn(null);

        service.record(DEVICE_ID, 9L);

        verify(analyticsMapper).upsertDailyActivity(
                eq(LocalDate.of(2026, 12, 4)), anyString(), eq(9L), eq(LocalDate.of(2026, 12, 4)));
    }

    /** 历史设备：first_seen_day 沿用首次日期，不重置。 */
    @Test
    @DisplayName("历史设备沿用首次日期")
    void existingDeviceKeepsFirstSeen() {
        when(setOperations.add(anyString(), anyString())).thenReturn(1L);
        when(analyticsMapper.selectFirstSeenDay(anyString())).thenReturn(LocalDate.of(2026, 11, 1));

        service.record(DEVICE_ID, null);

        verify(analyticsMapper).upsertDailyActivity(
                eq(LocalDate.of(2026, 12, 4)), anyString(), isNull(),
                eq(LocalDate.of(2026, 11, 1)));
    }

    /** 进程内去重：同一设备连续两次只在第一次触达 Redis。 */
    @Test
    @DisplayName("进程内去重不重复触达 Redis")
    void localDedupSkipsRedis() {
        when(setOperations.add(anyString(), anyString())).thenReturn(1L);

        service.record(DEVICE_ID, null);
        service.record(DEVICE_ID, null);

        verify(setOperations, times(1)).add(anyString(), anyString());
    }

    /** Redis 故障：降级为进程内去重并继续落库。 */
    @Test
    @DisplayName("Redis 故障时仍落库")
    void redisFailureStillWrites() {
        when(setOperations.add(anyString(), anyString()))
                .thenThrow(new IllegalStateException("redis down"));

        service.record(DEVICE_ID, null);

        verify(analyticsMapper).upsertDailyActivity(any(), anyString(), isNull(), any());
    }

    /** Redis 判定为当日重复：不落库。 */
    @Test
    @DisplayName("Redis 判定重复时不落库")
    void duplicateInRedisSkipsDatabase() {
        when(setOperations.add(anyString(), anyString())).thenReturn(0L);

        service.record(DEVICE_ID, null);

        verify(analyticsMapper, never()).upsertDailyActivity(any(), anyString(), any(), any());
    }
}
