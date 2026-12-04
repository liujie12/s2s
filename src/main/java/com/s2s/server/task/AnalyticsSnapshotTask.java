package com.s2s.server.task;

import com.s2s.server.analytics.mapper.AnalyticsMapper;
import com.s2s.server.common.constants.NfrAnalytics;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Clock;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * 指标日快照任务（方案 §2 / §5.2）。
 *
 * <p><b>为什么必须每天落快照</b>：{@code contact_event} 只保留 30 天
 * （{@code ContactEventCleanupTask}），账号注销会删除 {@code user} 行；若不落快照，
 * 历史转化率与注册数无法回看，且断更超过 30 天永久不可回补。</p>
 *
 * <p>每次运行计算：昨日日指标、滚动 7 日转化率、以及已成熟的留存 cohort
 * （D1 覆盖最近 7 个 cohort 日，D7 覆盖昨日满 7 天的 cohort）。写入幂等
 * （{@code day + metric_key} 主键），重跑只覆盖不重复。</p>
 */
@Component
public class AnalyticsSnapshotTask {

    /** 日志。 */
    private static final Logger log = LoggerFactory.getLogger(AnalyticsSnapshotTask.class);

    /** 调度表达式：每日 05:10（六段 cron；设备日活清理与其余清理任务之后）。 */
    private static final String CRON_DAILY = "0 10 5 * * *";

    /** 业务日时区。 */
    private static final ZoneId ZONE = ZoneId.of("Asia/Shanghai");

    /** 比率保留小数位（DECIMAL(20,6)）。 */
    private static final int RATE_SCALE = 6;

    /** D1 补算窗口：最近 7 个 cohort 日（任务偶发失败时仍可回补）。 */
    private static final int D1_LOOKBACK_DAYS = 7;

    /** D7 cohort 偏移：昨日向前 7 天。 */
    private static final int D7_OFFSET_DAYS = 7;

    private final AnalyticsMapper analyticsMapper;
    private final Clock clock;

    /**
     * 生产构造器（Spring 注入）。
     *
     * @param analyticsMapper 指标持久层
     */
    @Autowired
    public AnalyticsSnapshotTask(AnalyticsMapper analyticsMapper) {
        this(analyticsMapper, Clock.system(ZONE));
    }

    /**
     * 测试构造器（可注入固定时钟）。
     *
     * @param analyticsMapper 指标持久层
     * @param clock           业务日时钟
     */
    AnalyticsSnapshotTask(AnalyticsMapper analyticsMapper, Clock clock) {
        this.analyticsMapper = analyticsMapper;
        this.clock = clock;
    }

    /**
     * 每日快照入口：日指标 + 滚动 7 日转化率 + 留存 cohort。
     *
     * @return void
     */
    @Scheduled(cron = CRON_DAILY)
    public void snapshot() {
        LocalDate yesterday = LocalDate.now(clock).minusDays(1);
        snapshotDaily(yesterday);
        snapshotRollingWeekly(yesterday);
        snapshotRetention(yesterday);
    }

    /**
     * 昨日日指标与当日转化率。
     *
     * @param day 业务日（昨日）
     */
    private void snapshotDaily(LocalDate day) {
        LocalDateTime start = day.atStartOfDay();
        LocalDateTime end = day.plusDays(1).atStartOfDay();

        int registered = analyticsMapper.countRegisteredUsers(start, end);
        int guestDevices = analyticsMapper.countGuestDevices(day);
        int activeUsers = analyticsMapper.countActiveUsers(day);
        int activeDevices = analyticsMapper.countActiveDevices(day);
        int conversationUsers = analyticsMapper.countConversationUsers(start, end);
        int contactReveals = analyticsMapper.countContactReveals(start, end);
        int feedback = analyticsMapper.countFeedback(start, end);

        writeCount(day, NfrAnalytics.METRIC_REGISTERED_USERS, registered);
        writeCount(day, NfrAnalytics.METRIC_GUEST_DEVICES, guestDevices);
        writeCount(day, NfrAnalytics.METRIC_ACTIVE_USERS, activeUsers);
        writeCount(day, NfrAnalytics.METRIC_ACTIVE_DEVICES, activeDevices);
        writeCount(day, NfrAnalytics.METRIC_CONVERSATION_USERS, conversationUsers);
        writeCount(day, NfrAnalytics.METRIC_CONTACT_REVEALS, contactReveals);
        writeCount(day, NfrAnalytics.METRIC_FEEDBACK, feedback);
        writeRate(day, NfrAnalytics.METRIC_CONVERSATION_RATE_DAILY, conversationUsers, activeUsers);
    }

    /**
     * 滚动 7 日转化率（周报口径）。
     *
     * @param yesterday 最近一个完整业务日
     */
    private void snapshotRollingWeekly(LocalDate yesterday) {
        LocalDate startDay = yesterday.minusDays(D1_LOOKBACK_DAYS - 1);
        LocalDateTime start = startDay.atStartOfDay();
        LocalDateTime end = yesterday.plusDays(1).atStartOfDay();
        int conversationUsers = analyticsMapper.countConversationUsers(start, end);
        int activeUsers = analyticsMapper.countActiveUsersBetween(startDay, yesterday);
        writeRate(yesterday, NfrAnalytics.METRIC_CONVERSATION_RATE_7D,
                conversationUsers, activeUsers);
    }

    /**
     * 留存 cohort：D1 最近 7 日补算 + D7 昨日满 7 天。
     *
     * @param yesterday 最近一个完整业务日
     */
    private void snapshotRetention(LocalDate yesterday) {
        for (int daysAgo = 1; daysAgo <= D1_LOOKBACK_DAYS; daysAgo++) {
            LocalDate cohortDay = yesterday.minusDays(daysAgo);
            snapshotGuestRetention(cohortDay, cohortDay.plusDays(1),
                    NfrAnalytics.METRIC_RETENTION_D1_GUEST);
            snapshotUserRetention(cohortDay, cohortDay.plusDays(1),
                    NfrAnalytics.METRIC_RETENTION_D1_USER);
        }
        LocalDate d7Cohort = yesterday.minusDays(D7_OFFSET_DAYS);
        snapshotGuestRetention(d7Cohort, yesterday, NfrAnalytics.METRIC_RETENTION_D7_GUEST);
        snapshotUserRetention(d7Cohort, yesterday, NfrAnalytics.METRIC_RETENTION_D7_USER);
    }

    /**
     * 写游客留存率。
     *
     * @param cohortDay cohort 业务日
     * @param visitDay  回访业务日
     * @param metricKey 指标键
     */
    private void snapshotGuestRetention(LocalDate cohortDay, LocalDate visitDay,
            String metricKey) {
        int cohort = analyticsMapper.countGuestCohort(cohortDay);
        int retained = analyticsMapper.countGuestRetained(cohortDay, visitDay);
        writeRate(cohortDay, metricKey, retained, cohort);
    }

    /**
     * 写注册用户留存率。
     *
     * @param cohortDay cohort 业务日
     * @param visitDay  回访业务日
     * @param metricKey 指标键
     */
    private void snapshotUserRetention(LocalDate cohortDay, LocalDate visitDay,
            String metricKey) {
        LocalDateTime start = cohortDay.atStartOfDay();
        LocalDateTime end = cohortDay.plusDays(1).atStartOfDay();
        int cohort = analyticsMapper.countUserCohort(start, end);
        int retained = analyticsMapper.countUserRetained(start, end, visitDay);
        writeRate(cohortDay, metricKey, retained, cohort);
    }

    /**
     * 写计数类指标。
     *
     * @param day       业务日
     * @param metricKey 指标键
     * @param value     计数值
     */
    private void writeCount(LocalDate day, String metricKey, long value) {
        analyticsMapper.upsertMetric(day, metricKey, BigDecimal.valueOf(value), LocalDateTime.now(clock));
    }

    /**
     * 写比率类指标；分母为 0 时不写行（方案 §2.4 纪律 4）。
     *
     * @param day       业务日
     * @param metricKey 指标键
     * @param numerator 分子
     * @param denominator 分母
     */
    private void writeRate(LocalDate day, String metricKey, long numerator, long denominator) {
        if (denominator <= 0) {
            return;
        }
        BigDecimal value = BigDecimal.valueOf(numerator)
                .divide(BigDecimal.valueOf(denominator), RATE_SCALE, RoundingMode.HALF_UP);
        analyticsMapper.upsertMetric(day, metricKey, value, LocalDateTime.now(clock));
    }
}
