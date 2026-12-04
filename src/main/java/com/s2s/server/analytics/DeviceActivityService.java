package com.s2s.server.analytics;

import com.github.benmanes.caffeine.cache.Cache;
import com.github.benmanes.caffeine.cache.Caffeine;
import com.s2s.server.analytics.mapper.AnalyticsMapper;
import com.s2s.server.common.constants.NfrAnalytics;
import com.s2s.server.common.crypto.DeviceFingerprint;
import com.s2s.server.common.crypto.Pepper;
import com.s2s.server.common.web.UuidV4;
import java.time.Clock;
import java.time.Duration;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.util.List;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.stereotype.Service;

/**
 * 设备日活采集（方案 §5.1；PRD §13.4 {@code analytics_device_daily_365d}）。
 *
 * <p><b>三级去重</b>：进程内 Caffeine → Redis 当日集合 → MySQL 主键。
 * 任一请求携带合法 {@code X-Device-Id} 即算活跃（用户已确认口径），但只有
 * 「该设备当日首次出现」才写一次数据库，避免高频轮询把 MySQL 打穿。</p>
 *
 * <p><b>游客归属</b>：{@code user_id_at_day} 在当日首次登录时回填一次，
 * 用 {@code COALESCE} 保证后续请求不覆盖——历史日不回溯（方案 §2.4 纪律 2）。</p>
 *
 * <p><b>失败处理</b>：Redis 或 DB 异常只记 WARN，绝不影响业务响应；
 * Redis 不可用时降级为「进程内去重 + 直接落库」，宁可多写几次也不丢活跃数据。</p>
 *
 * <p><b>隐私</b>：库中只存 {@code HMAC-SHA256(deviceId)} 的十六进制串，不存原始 UUID；
 * 日志不打印设备标识。</p>
 */
@Service
public class DeviceActivityService {

    /** 日志（独立命名，采集失败 WARN 不被业务日志级别压制）。 */
    private static final Logger log = LoggerFactory.getLogger(DeviceActivityService.class);

    /** 业务日时区：与浏览上报、指标口径一致。 */
    private static final ZoneId ZONE = ZoneId.of("Asia/Shanghai");

    /** Redis 键日期后缀格式：{@code yyyyMMdd}。 */
    private static final DateTimeFormatter KEY_DATE = DateTimeFormatter.BASIC_ISO_DATE;

    private final AnalyticsMapper analyticsMapper;
    private final StringRedisTemplate redisTemplate;
    private final List<Pepper> peppers;
    private final Clock clock;

    /** 进程内去重：设备哈希 → 已处理。容量与 TTL 见 {@link NfrAnalytics}。 */
    private final Cache<String, Boolean> localDedup;

    /**
     * 生产构造器（Spring 注入）。
     *
     * <p>必须显式 {@code @Autowired}：本类有生产 + 测试两个构造器，Spring 无法自行选定
     * （同类既有范式见 {@code PostViewCleanupTask}）。</p>
     *
     * @param analyticsMapper 指标持久层
     * @param redisTemplate   Redis 字符串模板（当日设备集合）
     * @param peppers         HMAC pepper 列表（设备指纹不可逆化）
     */
    @Autowired
    public DeviceActivityService(AnalyticsMapper analyticsMapper,
            StringRedisTemplate redisTemplate, List<Pepper> peppers) {
        this(analyticsMapper, redisTemplate, peppers, Clock.system(ZONE));
    }

    /**
     * 测试构造器（可注入固定时钟）。
     *
     * @param analyticsMapper 指标持久层
     * @param redisTemplate   Redis 字符串模板
     * @param peppers         HMAC pepper 列表
     * @param clock           业务日时钟
     */
    DeviceActivityService(AnalyticsMapper analyticsMapper, StringRedisTemplate redisTemplate,
            List<Pepper> peppers, Clock clock) {
        this.analyticsMapper = analyticsMapper;
        this.redisTemplate = redisTemplate;
        this.peppers = peppers;
        this.clock = clock;
        this.localDedup = Caffeine.newBuilder()
                .maximumSize(NfrAnalytics.ACTIVITY_LOCAL_CACHE_MAX_SIZE)
                .expireAfterWrite(Duration.ofMinutes(NfrAnalytics.ACTIVITY_LOCAL_CACHE_TTL_MINUTES))
                .build();
    }

    /**
     * 记录一次设备活跃（幂等，失败静默）。
     *
     * @param deviceId 原始设备标识（{@code X-Device-Id}）；缺失或非 UUID v4 时直接忽略
     * @param userId   当前登录用户；游客为 {@code null}
     */
    public void record(String deviceId, Long userId) {
        if (!UuidV4.isValid(deviceId)) {
            // 缺头 / 非法格式：游客轨不成立，按口径不计活跃（方案 §5.1 第 2 条）
            return;
        }
        String deviceHash;
        try {
            deviceHash = DeviceFingerprint.hashHex(deviceId, peppers);
        } catch (RuntimeException exception) {
            log.warn("设备指纹计算失败，跳过本次活跃采集", exception);
            return;
        }
        if (localDedup.getIfPresent(deviceHash) != null) {
            return;
        }
        LocalDate today = LocalDate.now(clock);
        if (!isFirstToday(deviceHash, today)) {
            localDedup.put(deviceHash, Boolean.TRUE);
            return;
        }
        localDedup.put(deviceHash, Boolean.TRUE);
        writeDailyActivity(deviceHash, userId, today);
    }

    /**
     * Redis 当日集合判定是否首次出现。
     *
     * @param deviceHash 设备哈希
     * @param today      业务日
     * @return boolean；{@code true} 表示本进程确认其为当日首次（或 Redis 不可用需落库兜底）
     */
    private boolean isFirstToday(String deviceHash, LocalDate today) {
        String key = NfrAnalytics.ACTIVITY_REDIS_KEY_PREFIX + today.format(KEY_DATE);
        try {
            Long added = redisTemplate.opsForSet().add(key, deviceHash);
            redisTemplate.expire(key, Duration.ofSeconds(NfrAnalytics.ACTIVITY_REDIS_TTL_SECONDS));
            return added != null && added > 0;
        } catch (RuntimeException exception) {
            // Redis 写失败：放行落库（去重退化为进程内），宁可多写不丢数据
            log.warn("设备日活 Redis 去重失败，降级为进程内去重并落库", exception);
            return true;
        }
    }

    /**
     * 写一条设备日活（主键幂等；异常只记 WARN）。
     *
     * @param deviceHash 设备哈希
     * @param userId     当前登录用户（可空）
     * @param today      业务日
     */
    private void writeDailyActivity(String deviceHash, Long userId, LocalDate today) {
        try {
            LocalDate firstSeenDay = analyticsMapper.selectFirstSeenDay(deviceHash);
            LocalDate firstSeen = firstSeenDay == null ? today : firstSeenDay;
            analyticsMapper.upsertDailyActivity(today, deviceHash, userId, firstSeen);
        } catch (RuntimeException exception) {
            log.warn("设备日活落库失败（下次请求会再次触发，不重试）", exception);
        }
    }
}
