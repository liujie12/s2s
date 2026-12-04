-- =============================================================================
-- V40__analytics_device_daily_and_feedback.sql
-- 上架指标（游客 / 活跃 / 留存）与意见反馈通道
-- =============================================================================
-- 出处口径：2026-12-04 grill-me 三轮拷问收敛，方案见
--   docs/plans/2026-12-04-feat-launch-metrics-and-feedback-plan.md
--
-- 为什么另建日活表而不扩 device 表：
--   `device.user_id` 为 NOT NULL，只能承载「已登录用户绑定的设备」；游客在
--   device 表中没有行，无法统计游客与设备留存的 cohort。
--
-- 口径纪律：
--   1. 业务日一律 Asia/Shanghai，由应用层算好 day 后写入，DDL/SQL 内不做时区转换；
--   2. `device_hash` = HMAC-SHA256(客户端 UUID, 服务端密钥)，不可逆；禁存原始 UUID；
--   3. 历史行不回溯：`user_id_at_day` 只在该业务日首次登录时回填一次；
--   4. `first_seen_day` 取该设备 `MIN(day)`，写入后不变，作为留存 cohort 起点；
--   5. 保留期（设备日活 365 天 / 意见反馈 180 天）由 NfrRetention +
--      RetentionRuleRegistry + 清理任务驱动，DDL 内不写 TTL（与既有
--      post_view / favorite 清理任务同款做法）。
--
-- 回滚：三张表均为新增、无外部引用，DROP TABLE 即可；不影响既有表与数据。
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 表：active_daily_device — 设备日活
-- 口径源：PRD §13.4 `analytics_device_daily_365d`；本文方案 §2.1 / §2.3
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `active_daily_device` (
  `day`               DATE        NOT NULL                        COMMENT '业务日（Asia/Shanghai）',
  `device_hash`       CHAR(64)    NOT NULL                        COMMENT '设备指纹 HMAC-SHA256（不可逆，禁存原始 UUID）',
  `user_id_at_day`    BIGINT      NULL                            COMMENT '当日首次登录的 user_id；游客为 NULL，当日回填一次后不再变更',
  `first_seen_day`    DATE        NOT NULL                        COMMENT '该设备首次出现业务日（留存 cohort 起点，写入后不变）',
  `created_at`        DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '本行首次写入时刻',
  PRIMARY KEY (`day`, `device_hash`),
  KEY `idx_device_day` (`device_hash`, `day`)                     COMMENT '按设备取首次日 / 留存回访判定',
  KEY `idx_first_seen_day` (`first_seen_day`)                     COMMENT '留存 cohort 聚合',
  KEY `idx_user_day` (`user_id_at_day`, `day`)                    COMMENT '活跃用户去重与注册用户留存',
  KEY `idx_day` (`day`)                                           COMMENT '保留期清理扫描'
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci
  COMMENT = '设备日活—游客/活跃/留存唯一口径源；365 天清理；设备指纹不可信，对外只称设备数';

-- -----------------------------------------------------------------------------
-- 表：feedback — 意见反馈
-- 口径源：PRD §13.4 `feedback_180d`；本文方案 §3 / §5.3
-- 红线：无附件、无回访联系方式；正文命中敏感词不落库（40901）
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `feedback` (
  `id`                BIGINT       NOT NULL AUTO_INCREMENT         COMMENT '反馈 ID',
  `user_id`           BIGINT       NULL                            COMMENT '提交者 user_id；游客为 NULL',
  `device_hash`       CHAR(64)     NOT NULL                        COMMENT '设备指纹 HMAC-SHA256（设备维限频与游客归属，不可逆）',
  `category`          ENUM('suggestion','bug','experience','other') NOT NULL COMMENT '反馈类目（2026-12-04 评审已定）',
  `content`           VARCHAR(1000) NOT NULL                       COMMENT '反馈正文；10–500 字由 NfrFeedback 常量约束',
  `app_version`       VARCHAR(32)  NULL                            COMMENT '客户端版本号',
  `status`            ENUM('pending','handled','dismissed') NOT NULL DEFAULT 'pending' COMMENT '处理状态',
  `handler_id`        BIGINT       NULL                            COMMENT '处理人 user_id',
  `handled_at`        DATETIME     NULL                            COMMENT '处理时间',
  `created_at`        DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '提交时刻',
  PRIMARY KEY (`id`),
  KEY `idx_status_created` (`status`, `created_at`)               COMMENT '运营待处理队列',
  KEY `idx_user_created` (`user_id`, `created_at`)                COMMENT '按用户查反馈',
  KEY `idx_device_created` (`device_hash`, `created_at`)          COMMENT '设备维限频与保留期清理'
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci
  COMMENT = '意见反馈—游客可提交；无附件无回访；180 天清理';

-- -----------------------------------------------------------------------------
-- 表：metric_daily_snapshot — 指标日快照
-- 口径源：本文方案 §2.1 / §5.2
-- 存在理由：contact_event 仅保留 30 天、账号注销会删 user 行，日指标不落快照
--           就无法回看历史；本表纯聚合、无个人信息，永久保留。
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `metric_daily_snapshot` (
  `day`               DATE          NOT NULL                      COMMENT '业务日（Asia/Shanghai）；留存类写 cohort 日',
  `metric_key`        VARCHAR(64)   NOT NULL                      COMMENT '指标键（见方案 §2.1 指标清单）',
  `metric_value`      DECIMAL(20,6) NOT NULL                      COMMENT '指标值；比率类为 0–1 小数；分母为 0 时不写行',
  `calc_at`           DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '快照计算时刻（留存类可能晚于 day）',
  PRIMARY KEY (`day`, `metric_key`),
  KEY `idx_metric_day` (`metric_key`, `day`)                      COMMENT '按指标看时间序列'
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci
  COMMENT = '指标日快照—永久保留（纯聚合，无个人信息）';
