package com.s2s.server.task;

import com.s2s.server.common.constants.NfrRetention;
import com.s2s.server.common.constants.NfrTask;
import com.s2s.server.task.mapper.TaskMapper;
import java.time.Clock;
import java.time.LocalDateTime;
import java.time.ZoneId;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * 意见反馈清理任务（保留策略 {@code feedback_180d}；方案 §5.4 / V40）。
 *
 * <p>物理删除提交时间早于 180 天的 {@code feedback} 行。反馈是运营工单而非统计源：
 * 日指标已由 {@code metric_daily_snapshot} 固化，过期工单继续留存只会扩大正文（用户
 * 描述）的暴露窗口，故按 PRD §13.4 的保留承诺到期删除。</p>
 *
 * <p>调度与既有清理任务错峰（联系 03:40、审计 04:20、设备日活 04:30、收藏 04:40、
 * 浏览 04:50），本任务取 04:35。</p>
 */
@Component
public class FeedbackCleanupTask {

    /** 日志。 */
    private static final Logger log = LoggerFactory.getLogger(FeedbackCleanupTask.class);

    /** 调度表达式：每日 04:35（六段 cron；与相邻清理任务错开 5 分钟）。 */
    private static final String CRON_DAILY = "0 35 4 * * *";

    /** 业务时区：与反馈提交时刻（服务端时钟）一致。 */
    private static final ZoneId ZONE = ZoneId.of("Asia/Shanghai");

    private final TaskMapper taskMapper;
    private final Clock clock;

    /**
     * 生产构造器（Spring 注入）。
     *
     * <p>两个构造器必须显式 {@code @Autowired}（测试可注入固定时钟，
     * 范式同 {@code AnalyticsDeviceCleanupTask}）。</p>
     *
     * @param taskMapper 定时任务持久层
     */
    @Autowired
    public FeedbackCleanupTask(TaskMapper taskMapper) {
        this(taskMapper, Clock.system(ZONE));
    }

    /**
     * 测试构造器。
     *
     * @param taskMapper 定时任务持久层
     * @param clock      业务时钟
     */
    FeedbackCleanupTask(TaskMapper taskMapper, Clock clock) {
        this.taskMapper = taskMapper;
        this.clock = clock;
    }

    /**
     * 分批删除超期反馈直到收敛。
     *
     * @return void；无超期行时不产生日志
     */
    @Scheduled(cron = CRON_DAILY)
    public void deleteExpiredFeedback() {
        LocalDateTime threshold = LocalDateTime.now(clock)
                .minusDays(NfrRetention.FEEDBACK_RETENTION_DAYS);
        BatchCleanupRunner.BatchResult result = BatchCleanupRunner.run(
                limit -> taskMapper.deleteFeedbackBefore(threshold, limit));

        if (result.affectedRows() > 0) {
            log.info("意见反馈清理：删除 {} 行（保留 {} 天）",
                    result.affectedRows(), NfrRetention.FEEDBACK_RETENTION_DAYS);
        }
        if (!result.converged()) {
            log.warn("意见反馈清理未在 {} 批内收敛，本批删除 {} 行——下次调度继续",
                    NfrTask.CLEANUP_MAX_BATCHES, result.affectedRows());
        }
    }
}
