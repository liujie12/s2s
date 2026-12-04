package com.s2s.server.task;

import com.s2s.server.common.constants.NfrRetention;
import com.s2s.server.common.constants.NfrTask;
import com.s2s.server.task.mapper.TaskMapper;
import java.time.Clock;
import java.time.LocalDate;
import java.time.ZoneId;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * 设备日活清理任务（保留策略 {@code analytics_device_daily_365d}；方案 §5 / V40）。
 *
 * <p>物理删除 {@code day} 早于保留期的 {@code active_daily_device} 行。设备日活是
 * 游客 / 活跃 / 留存的唯一口径源，但历史趋势已由 {@code metric_daily_snapshot}
 * 永久固化，故过期明细可安全清理。</p>
 *
 * <p>调度与既有清理任务错峰（联系事件 03:40、审计 04:20、收藏 04:40、浏览 04:50），
 * 本任务取 04:30。</p>
 */
@Component
public class AnalyticsDeviceCleanupTask {

    /** 日志。 */
    private static final Logger log = LoggerFactory.getLogger(AnalyticsDeviceCleanupTask.class);

    /** 调度表达式：每日 04:30（六段 cron；与相邻清理任务错开 10 分钟）。 */
    private static final String CRON_DAILY = "0 30 4 * * *";

    /** 业务日时区：与日活写入口径一致。 */
    private static final ZoneId ZONE = ZoneId.of("Asia/Shanghai");

    private final TaskMapper taskMapper;
    private final Clock clock;

    /**
     * 生产构造器（Spring 注入）。
     *
     * <p>两个构造器必须显式 {@code @Autowired}（测试可注入固定时钟，
     * 范式同 {@code PostViewCleanupTask}）。</p>
     *
     * @param taskMapper 定时任务持久层
     */
    @Autowired
    public AnalyticsDeviceCleanupTask(TaskMapper taskMapper) {
        this(taskMapper, Clock.system(ZONE));
    }

    /**
     * 测试构造器。
     *
     * @param taskMapper 定时任务持久层
     * @param clock      业务日时钟
     */
    AnalyticsDeviceCleanupTask(TaskMapper taskMapper, Clock clock) {
        this.taskMapper = taskMapper;
        this.clock = clock;
    }

    /**
     * 分批删除超期设备日活直到收敛。
     *
     * @return void；无超期行时不产生日志
     */
    @Scheduled(cron = CRON_DAILY)
    public void deleteExpiredDailyDevices() {
        LocalDate threshold = LocalDate.now(clock)
                .minusDays(NfrRetention.ANALYTICS_DEVICE_DAILY_RETENTION_DAYS);
        BatchCleanupRunner.BatchResult result = BatchCleanupRunner.run(
                limit -> taskMapper.deleteActiveDailyDevicesBefore(threshold, limit));

        if (result.affectedRows() > 0) {
            log.info("设备日活清理：删除 {} 行（保留 {} 天）",
                    result.affectedRows(), NfrRetention.ANALYTICS_DEVICE_DAILY_RETENTION_DAYS);
        }
        if (!result.converged()) {
            log.warn("设备日活清理未在 {} 批内收敛，本批删除 {} 行——下次调度继续",
                    NfrTask.CLEANUP_MAX_BATCHES, result.affectedRows());
        }
    }
}
