-- =============================================================================
-- V41 — 会话消息支持图片与位置（2026-12-04）
--
-- 背景：会话原本只承载文本与两类服务端卡片，用户无法在站内确认物品细节或
--   约定见面地点，会把沟通推向站外。本版新增图片与 POI 级位置两类消息。
--
-- 口径（依据 docs/plans/2026-12-04-1456-feat-chat-image-and-location-plan.md）：
--   · KTD2 图片引用独立 media_id 列，不塞进 content；
--   · KTD3 位置只存 POI 载荷（名称/地址/POI ID）到 content，不存经纬度；
--   · KTD4 图片日额度在会话行锁内按「会话 + 发送者 + 类型 + 当日时间窗」计数。
--
-- 纪律：已应用迁移不可改（V30 保持原样），本文件为新增版本（继 V40 之后）。
-- EXPLAIN 结论：本迁移为纯 DDL（无 SELECT/UPDATE/DELETE 查询语句），
--   EXPLAIN 不适用（编码规范 §2.2 的「无结论视为未完成」按此注明豁免）。
-- =============================================================================

-- -----------------------------------------------------------------------------
-- message.type 扩两值：image 图片 / location 位置
-- -----------------------------------------------------------------------------
ALTER TABLE `message`
  MODIFY COLUMN `type` ENUM('text','apply','contact','image','location') NOT NULL DEFAULT 'text'
    COMMENT '消息类型：text 文本 / apply 申请卡 / contact 联系方式卡 / image 图片 / location 位置（POI 级）',
  ADD COLUMN `media_id` BIGINT NULL
    COMMENT '图片消息引用的媒体 ID（post_media.id；非图片为 NULL；账号注销后置 NULL）' AFTER `content`,
  ADD KEY `idx_message_image_quota` (`conversation_id`, `sender_id`, `type`, `created_at`)
    COMMENT '图片日额度计数（会话 + 发送者 + 类型 + 当日时间窗）';
