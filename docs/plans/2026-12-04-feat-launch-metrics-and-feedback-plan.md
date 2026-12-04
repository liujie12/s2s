# 上架指标与意见反馈通道 — 变更方案

> **日期**：2026-12-04 　**状态**：已评审（§8 六项口径已定）；**PRD 条目 P-1…P-9 与 openapi `/feedback` 已于 2026-12-04 合并**，保留策略门禁已同步通过；**P0/P1 已实现**（后端日活采集 + 指标快照 + `POST /feedback` + 两个清理任务；Flutter 反馈页与设置页入口；隐私政策 v1.1.0；数据库设计文档 §3.30–§3.32）；**V40 已于 2026-12-04 在生产库手工执行**（`active_daily_device` / `feedback` / `metric_daily_snapshot` 三表与索引已核验；未手工伪造 Flyway 历史，下次发版 Flyway 应用同名迁移时因 `CREATE TABLE IF NOT EXISTS` 为零操作并补记 V40）
> **来源**：grill-me 三轮拷问收敛，用户已确认 8 项决策（游客服务端口径、注册数服务端真源、
> 主指标=发起对话、新增意见反馈页、留存为纲、去重用户/活跃用户、新增设备日活聚合表、
> 新建 feedback 表；活跃=任意带 `X-Device-Id` 请求；转化=日报+周报双口径）
> **纪律**：本文只出「变更条目 + 口径 + 接口 + DDL + 验收」；不修改任何已应用迁移；
> 客户端埋点 6 事件枚举保持不变。

---

## 0. 一页结论

| 项 | 结论 |
|---|---|
| 客户端埋点 | **不动**。`/track/events` 契约、6 事件枚举、DDL 全部保持现状 |
| 指标来源 | 四个指标全部服务端可得：`user` / `contact_event` / 新增日活表 / 新增 feedback 表 |
| 新增表 | `active_daily_device`、`feedback`、`metric_daily_snapshot`（V40） |
| 新增接口 | `POST /feedback`（游客可调，复用匿名幂等键） |
| 新增页面 | `feedback-screen`，入口在设置页「关于」组，不占底部 Tab |
| 最大风险 | `contact_event` 只保留 30 天（`ContactEventCleanupTask`），日指标**必须每日落快照**，断更超 30 天历史永久丢失 |

---

## 1. PRD 变更条目（可直接合并）

| 编号 | 位置 | 变更内容 | 理由 |
|---|---|---|---|
| P-1 | §3.3 概述 | 账号体系页面由「登录、注册、设置、个人中心四个页面」改为「五个页面：登录、注册、设置、个人中心、**意见反馈**」；明确意见反馈是**单页**（类目 + 文本），不含帮助中心、FAQ、工单进度查询 | 2026-08-31 删除的是「帮助与反馈」入口与超范围承诺；本次只立项最小单页，不恢复帮助中心 |
| P-2 | §3.4.2 个人中心注 | 保留 2026-08-31 裁定；补一句「意见反馈入口落在设置页『关于』组，个人中心不重复添加」 | 遵循「同一入口不在两处重复」的既有原则（§3.4.2 编辑资料同款口径） |
| P-3 | §3.4.3 设置页 | 「关于」组新增一行「意见反馈」，位于版本号与用户协议之间 | 设置页已是 P1 页面，改动面最小 |
| P-4 | §10.1 页面清单 | 新增 `feedback-screen` 意见反馈，优先级 P1，关键特征「类目单选 + 文本 + 字数计数；游客可提交；无附件、无回访联系方式」 | 页面清单是范围契约，必须先于接口立项 |
| P-5 | §12.3 业务接口清单 | 新增 `POST /feedback`（游客可调；`X-Device-Id` 必填；`Idempotency-Key` 必填） | 见本文 §3 |
| P-6 | §13.1 实体清单 | 新增 `active_daily_device`、`feedback`、`metric_daily_snapshot` 三张表（字段字典指向 V40） | 见本文 §4 / V40 |
| P-7 | §13.4 数据保留 | 新增两行：`analytics_device_daily_365d`（设备日活，365 天）、`feedback_180d`（意见反馈，180 天）；`metric_daily_snapshot` 为纯聚合，**永久保留，不纳入本表** | 保留策略键是 CI 门禁比对键，须与 `RetentionRuleRegistry` 逐值相等 |
| P-8 | §11 验收清单 | 新增「上架指标与意见反馈」一节，验收项引用本文 §7 | 否则新指标无验收归属 |
| P-9 | §12.5 错误码 | **不新增任何错误码**。反馈接口复用：`40001` 参数非法、`40101` Token 无效（带头但失效时）、`40901` 命中敏感词、`42903` 异常访问熔断（须带 `Retry-After`）、`50001` 内部错误 | 全局红线：错误码唯一口径源，代码侧禁占号 |

**配套文档变更（非 PRD）**：隐私政策按**重大变更**处理——§2.1 设备行补「去标识化统计」用途、§5 保留期表补两条（设备聚合 365 天 / 反馈 180 天）、版本号与生效日更新、客户端 privacy-gate 重弹；数据库设计文档补三表；可观测性方案 §9.1.1 与 `dashboard_queries.sql` 补指标 SQL。

---

## 2. 指标口径（唯一真源）

### 2.1 指标清单

| 指标键 | 名称 | 口径 | 数据源 |
|---|---|---|---|
| `registered_users_daily` | 注册数 | 业务日内 `user.created_at` 去重 `user_id` 计数 | `user` |
| `guest_devices_daily` | 游客设备数 | 当日 `user_id_at_day IS NULL` 的 `device_hash` 去重数 | `active_daily_device` |
| `active_users_daily` | 活跃用户数 | 当日 `user_id_at_day` 去重数 | `active_daily_device` |
| `active_devices_daily` | 活跃设备数 | 当日 `device_hash` 去重数 | `active_daily_device` |
| `conversation_users_daily` | 发起会话用户数 | 当日 `contact_event.channel_type ∈ (conversation, apply)` 的 `from_user_id` 去重数 | `contact_event` |
| `conversation_rate_daily` | 发起会话转化率（日报） | `conversation_users_daily ÷ active_users_daily`；分母为 0 时记空值，不记 0 | 上两行 |
| `conversation_rate_7d` | 发起会话转化率（周报） | 最近 7 日发起会话去重用户 ÷ 最近 7 日活跃去重用户 | 同上 |
| `contact_reveal_daily` | 获取联系方式数 | 当日 `contact_event.channel_type ∈ (phone, wechat)` 行数 | `contact_event` |
| `feedback_daily` | 建议数 | 当日 `feedback` 按 `category` 分组计数 | `feedback` |
| `retention_d1_guest_rate` / `retention_d7_guest_rate` | 游客留存 | 设备 cohort 的 D1 / D7 回访率 | `active_daily_device` |
| `retention_d1_user_rate` / `retention_d7_user_rate` | 注册用户留存 | 注册日 cohort 的 D1 / D7 回访率 | `user` + `active_daily_device` |

**对外口径**：游客指标只能叫「游客设备数」，不得写成「游客人数」——设备指纹重装即变，且 PRD §12.5 明确标注其不可信。

### 2.2 转化双口径

| 报表 | 分子 | 分母 | 说明 |
|---|---|---|---|
| 日报 | 当日发起会话去重用户 | 当日活跃去重用户 | 看即时波动 |
| 周报（滚动 7 日） | 最近 7 日发起会话去重用户 | 最近 7 日活跃去重用户 | 消除「今天看、明天聊」的滞后低估 |

两套数字必然不一致，看板必须并排标注口径，禁止互相覆盖或只留一套。

### 2.3 留存双 cohort

- **游客 cohort**：`first_seen_day = c` 且该设备首日 `user_id_at_day IS NULL`；D1 = cohort 中在 `c+1` 日存在任一日活行的设备占比。后续登录不改变已归入的 cohort。
- **注册 cohort**：`user.created_at` 落在业务日 `c` 的用户；D1 = 其中在 `c+1` 日出现于 `active_daily_device.user_id_at_day` 的用户占比。
- 快照行的 `day` 写 **cohort 日**，不写计算日；`calc_at` 记录实际计算时刻，故 `retention_d7_*` 会在 cohort 日后第 7 天补写入。

### 2.4 计算纪律

1. 业务日一律 **Asia/Shanghai**；日界由应用层算成 `[dayStart, dayEnd)` 参数传入 SQL，**禁止在 SQL 里 `CONVERT_TZ`**（`DATETIME` 无时区，依赖会话时区会静默错位）。
2. **历史不回溯**：`user_id_at_day` 只在该业务日首次登录时回填一次；已写入的日活行不得改写。
3. 日指标**全部落 `metric_daily_snapshot`**，不依赖上线后回补——`contact_event` 30 天清理、账号注销会删除原始行。
4. 比率类指标存小数（0–1，`DECIMAL(20,6)`），不存百分数；分母为 0 时该日不写快照行。
5. 活跃定义 = 当日至少一次携带 `X-Device-Id` 的业务 API 请求；**不含**健康检查、静态资源、`/admin/**`。

### 2.5 SQL 骨架

```sql
-- 活跃用户 / 游客设备（当日）
SELECT COUNT(DISTINCT user_id_at_day) AS v
FROM active_daily_device
WHERE day = #{day} AND user_id_at_day IS NOT NULL;

SELECT COUNT(*) AS v
FROM active_daily_device
WHERE day = #{day} AND user_id_at_day IS NULL;

-- 发起会话用户（当日；dayStart/dayEnd 由应用层按 Asia/Shanghai 传入）
SELECT COUNT(DISTINCT from_user_id) AS v
FROM contact_event
WHERE channel_type IN ('conversation', 'apply')
  AND created_at >= #{dayStart} AND created_at < #{dayEnd};

-- 游客 D1（cohort 为 startDay，回访日为 startDay+1）
SELECT COUNT(DISTINCT a.device_hash) AS cohort,
       COUNT(DISTINCT b.device_hash) AS retained
FROM active_daily_device a
LEFT JOIN active_daily_device b
  ON b.device_hash = a.device_hash AND b.day = #{nextDay}
WHERE a.day = #{startDay} AND a.first_seen_day = #{startDay}
  AND a.user_id_at_day IS NULL;
```

---

## 3. 接口清单：`POST /feedback`

### 3.1 openapi 片段

```yaml
  /feedback:
    post:
      tags: [common]
      summary: 提交意见反馈
      operationId: submitFeedback
      x-batch: Batch2
      x-domain: common
      security: []
      description: |
        游客与登录用户均可提交；`X-Device-Id` 必填（游客归属与设备维限频），
        `Idempotency-Key` 必填（复用匿名幂等键 `idem:dev:{deviceId}:{key}`）。

        - 无附件、无回访联系方式；正文命中敏感词回 `40901`，**不落库**
        - 设备 / IP 维限频超限复用 `42903`，按 PRD §12.5 必须同时返回 `Retry-After`
        - 处理状态由运营侧流转，接口不回传处理进度
      parameters:
        - $ref: '#/components/parameters/XInteractionId'
        - $ref: '#/components/parameters/XDeviceId'
        - $ref: '#/components/parameters/IdempotencyKey'
      requestBody:
        required: true
        content:
          application/json:
            schema:
              type: object
              required: [category, content]
              properties:
                category:
                  type: string
                  enum: [suggestion, bug, experience, other]
                  description: 反馈类目（2026-12-04 评审已定）
                content:
                  type: string
                  minLength: 10
                  maxLength: 500
                  description: 反馈正文；长度上下限由 NfrFeedback 常量承载
                app_version:
                  type: string
                  maxLength: 32
                  description: 客户端版本号，可空
      responses:
        '200':
          description: 已受理
          content:
            application/json:
              schema:
                allOf:
                  - $ref: '#/components/schemas/ApiEnvelope'
                  - type: object
                    properties:
                      data:
                        type: object
                        properties:
                          feedback_id: { type: integer, format: int64 }
                          status: { type: string, enum: [pending] }
        '400': { $ref: '#/components/responses/BadRequest' }
        '401': { $ref: '#/components/responses/Unauthorized' }
        '409': { $ref: '#/components/responses/Conflict' }
        '429': { $ref: '#/components/responses/TooManyRequests' }
        '500': { $ref: '#/components/responses/InternalError' }
```

### 3.2 错误码复用

| 场景 | 码 |
|---|---|
| 类目非法、正文长度越界、缺少设备头 | `40001` |
| 带 `Authorization` 但 Token 失效 | `40101` |
| 正文命中敏感词 | `40901`（不落库，服务端不下发命中词） |
| 设备 / IP 维提交超限 | `42903` + `Retry-After` |
| 其他 | `50001` |

**不得新增错误码。**

### 3.3 幂等与限频

- 幂等：现有 `IdempotencyInterceptor` 已支持匿名键（`idem:dev:{deviceId}:{key}`），反馈直接复用，不改拦截器。
- 限频（2026-12-04 评审已定）：设备 5 条/日、IP 20 条/日；阈值写入 `NfrFeedback` 常量，**不得在业务代码写字面量**。
- 游客提交归属：`user_id` 为 NULL、`device_hash` 必写；登录用户两者都写。

---

## 4. 数据模型

DDL 见 [V40__analytics_device_daily_and_feedback.sql](../../src/main/resources/db/migration/V40__analytics_device_daily_and_feedback.sql)。

| 表 | 作用 | 保留 |
|---|---|---|
| `active_daily_device` | 设备日活（游客 / 活跃用户 / 留存的唯一口径源） | 365 天（`analytics_device_daily_365d`） |
| `feedback` | 意见反馈工单 | 180 天（`feedback_180d`） |
| `metric_daily_snapshot` | 指标日快照（长表：day + metric_key） | 永久（纯聚合，无个人信息） |

**不新建 `device_first_seen` 表**：`first_seen_day` 随日活行冗余存储，写入时取该设备 `MIN(day)`，避免多一张表与一次 join。

---

## 5. 实现约束

### 5.1 日活采集

1. 采集点放在鉴权之后、业务之前（需要 `AuthContext` 的 `user_id`；游客无值）。
2. 只记 `URI` 以 `/api/v1/` 开头且非 `/api/v1/admin/**` 的请求；`X-Device-Id` 缺失或非法则跳过，**不报错、不计活跃**。
3. 去重顺序：进程内 Caffeine（设备哈希，短 TTL，容量有界）→ Redis `SADD act:YYYYMMDD`（TTL 2 天）→ 仅当返回 1 才写 MySQL。
4. MySQL 写入：`(day, device_hash)` 主键 `INSERT ... ON DUPLICATE KEY UPDATE user_id_at_day = COALESCE(user_id_at_day, 新值)`。
5. 采集失败只记 WARN，**不得影响业务响应**；DB 写失败不重试（下一请求会再次触发）。
6. `device_hash = HMAC-SHA256(原始 UUID, 服务端密钥)`，不可逆；禁存原始 UUID。

### 5.2 快照任务

- 每日低峰跑一次，计算 D-1 的日指标 + 到期的留存 cohort，写 `metric_daily_snapshot`。
- 断更监控：连续 2 天无新快照即告警；`contact_event` 只剩 30 天，断更超 30 天不可回补。
- 指标 SQL 追加到 [dashboard_queries.sql](../architecture/dashboard_queries.sql)，重查询走快照表，保证 T3 巡检每条 <10s。

### 5.3 反馈接口

- 只需新增 `FeedbackController` / `FeedbackService` / Mapper；不新增拦截器与错误码。
- 正文先过既有敏感词组件（与发布链路同一个实现，禁复制一份），命中即 `40901`。
- 运营侧流转复用 `audit_log` 记录处理动作（`target_type='feedback'`）。

### 5.4 常量与门禁

| 位置 | 新增 |
|---|---|
| `NfrRetention` | `ANALYTICS_DEVICE_DAILY_RETENTION_DAYS = 365`、`FEEDBACK_RETENTION_DAYS = 180` |
| `RetentionRuleRegistry` | `analytics_device_daily_365d`、`feedback_180d` 两条 + 执行任务说明 |
| `NfrFeedback` | `CONTENT_MIN_CHARS = 10`、`CONTENT_MAX_CHARS = 500`、`DEVICE_DAILY_LIMIT = 5`、`IP_DAILY_LIMIT = 20`（2026-12-04 评审已定） |
| `RetentionRuleCoverageTest` | 随 PRD §13.4 两行同步，**改一处不同步即构建失败** |
| 清理任务 | `AnalyticsDeviceCleanupTask`、`FeedbackCleanupTask`（参照 `PostViewCleanupTask` 分批删除） |

---

## 6. 前端落地

- 新增 `feedback-screen`：类目单选 + 多行文本 + 字数计数 + 提交按钮；成功 toast 后返回，失败保留输入。
- 入口：设置页「关于」组，位于版本号与用户协议之间；个人中心不重复。
- 游客可提交：不弹登录；未登录时不显示「我的反馈」类入口（本期无进度查询）。
- 埋点：**不新增事件**；反馈量从 `feedback` 表统计。

---

## 7. 验收清单

| # | 用例 | 通过判据 |
|---|---|---|
| 1 | 游客浏览 | 未登录访问首页与详情；次日日活表出现该设备行，`user_id_at_day` 为空，`guest_devices_daily` +1 |
| 2 | 游客当日登录 | 同一行回填 `user_id_at_day`；当日游客数 -1、活跃用户数 +1；**历史日期不变** |
| 3 | 发起会话 | 首条消息落 `contact_event.channel_type='conversation'`；日报分子 +1；同帖同发起人不重复 |
| 4 | 转化率 | 构造 10 活跃 / 3 发起会话 → `conversation_rate_daily=0.3`；分母 0 时该日无快照行 |
| 5 | 游客 D1 | 设备连续两日活跃 → cohort 1、retained 1、留存 1.0；第三日无活动 → D7=0 |
| 6 | 反馈-游客 | 游客提交成功，`feedback.user_id` 为 NULL；同 `Idempotency-Key` 重放返回同一 `feedback_id` |
| 7 | 反馈-敏感词 | 正文命中 → `40901`，`feedback` 无新行 |
| 8 | 反馈-限频 | 超设备日上限 → `42903` + `Retry-After` |
| 9 | 埋点不变 | `/track/events` 6 事件枚举与 DDL 未变；契约测试全绿 |
| 10 | 看板性能 | `dashboard_queries.sql` 新增条目逐条 <10s，不触发 T3 告警 |

---

## 8. 评审结论（2026-12-04，六项已闭环）

| # | 事项 | 结论 | 落地动作 |
|---|---|---|---|
| 1 | 隐私政策改动口径 | **按重大变更处理** | 政策版本号 + 生效日更新；§2.1 设备行补「去标识化统计」；§5 保留期表补两条；客户端 privacy-gate 重弹 |
| 2 | 反馈类目 / 正文长度 / 限频 | **均衡档**：`suggestion/bug/experience/other`；10–500 字；设备 5 条/日、IP 20 条/日 | 写入 `NfrFeedback` 常量；openapi 同步 `enum` 与 `minLength/maxLength` |
| 3 | `feedback` 保留期 | **180 天** | PRD §13.4 键名 `feedback_180d`；`NfrRetention.FEEDBACK_RETENTION_DAYS=180`；清理任务与门禁同步 |
| 4 | 意见反馈入口 | **设置页「关于」组**，个人中心不重复 | PRD §3.4.2 注 + §3.4.3 同步 |
| 5 | 处理责任人与 SLA | **运营负责人**统一处理；SLA **对齐举报工单**（紧急 4h 响应、一般 24h 闭环） | 复用举报工单处置流程与 `audit_log`；负责人待指定具体人 |
| 6 | P0 上线时点 | **提审前上线**（建表 + 日活采集 + 快照 + 指标 SQL） | P1（反馈页）随上架；P0 未赶上的部分首日数据不可回补 |

---

## 9. 分批

| 批次 | 内容 |
|---|---|
| **P0（提审前必须）** | V40 建表 + 日活采集 + 快照任务 + 指标 SQL + 常量/保留策略/门禁；隐私政策版本变更与重弹 |
| **P1（随上架）** | `POST /feedback` + `feedback-screen` + PRD/openapi/数据库设计正式合并 |
| **P2** | 反馈运营处理页（若需要；先复用举报工单队列） |
