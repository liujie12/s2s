# 会话图片与位置消息 — 变更方案

> **日期**：2026-12-04　**状态**：口径已定（§8.1 七项，2026-12-04 用户确认）；实现未开始
> **来源**：用户以闲鱼会话窗口为参考，提出在当前消息窗口增加「相册」与「发送位置」；
> 本文只覆盖这两项 + 输入区「+」面板，不含语音/视频通话、转账、发送宝贝。
> **纪律**：契约先行；不新增错误码（唯一口径源 PRD §12.5）；阈值只引用常量名；
> 不改已应用的 V30 迁移，新增 V41。

---

## 0. 一页结论

| 项 | 结论 |
|---|---|
| 技术可行性 | **可行**。媒体直传、选图压缩、POI 搜索、系统定位均已存在，可直接复用 |
| 本期范围 | 图片消息（相册 + 拍摄，**单条 1 张**）、位置消息（**仅 POI 级**）、输入区「+」三项面板 |
| 契约变更 | `MessageSendRequest` 扩为 `content` / `media_id` / `location` 三选一；`ChatMessageItem.type` 扩两值并新增 `media_url` / `location` |
| DDL | V41：`message.type` 扩枚举 + 新增 `message.media_id` + 图片日额度计数索引 |
| 最大风险 | 用户已裁定「全体可发 + 仅留举报」并**接受**无自动审核的残余风险；图片审核仍是 Noop pass，真实审核列 P2 |
| 兼容风险 | **无历史客户端**（项目尚未发布），不做强制升级与灰度兼容；新客户端仍保留未知类型兜底文案 |
| 改动面 | 契约 2 个 schema + 1 个枚举；DB 1 个迁移；后端约 8 个文件；前端约 10 个文件；测试 6 个文件 |

---

## 1. PRD 变更条目（可直接合并）

| 编号 | 位置 | 变更内容 | 理由 |
|---|---|---|---|
| P-1 | §8.3.4 会话详情 | 消息类型由「文本气泡 + 申请卡 + 联系方式卡」扩为「文本 / **图片** / **位置** / 申请卡 / 联系方式卡」；输入区左侧新增「+」，展开面板含三项：相册、拍摄、发送位置 | 范围契约先行；对齐参考截图的交互骨架 |
| P-2 | §8.3.4 已读回执 | 「我发出的**最后一条消息**」参与已读判定，不再限定 `type=text`；本地未落库行仍不参与 | 现行实现只认文本，图片/位置会永远不显示已读 |
| P-3 | §8.3.4 输入区三态 | 未回复额度仍只统计**文本**；图片/位置不计入。未回复达上限时输入区（含「+」面板）整体禁用，保持现状 | 防止把「不计入」误解为「可绕过限制继续骚扰」 |
| P-4 | §8.3.4 图片治理 | 新增：每会话每发送者**每日图片张数上限 20 张**；**本期不设分钟级限频**；举报处置复用现有会话举报与 `audit_log` | 用户裁定「全体可发 + 仅留举报」后的兜底约束 |
| P-5 | §8.3.4 位置口径 | 位置消息只保存 **POI 名称 + 地址 + 高德 POI ID（可空）**，**不保存经纬度**；「当前位置」先逆地理为可读地址 | 与项目剥离 EXIF GPS 的隐私口径保持一致 |
| P-6 | §10.1 页面清单 | `conversation-screen` 关键特征补「图片/位置气泡 + 发图面板」；新增 `location-picker`（模态，不占独立页面优先级） | 页面清单是范围契约 |
| P-7 | §12.3 接口清单 | `POST /conversations/{id}/messages` 入参改为三选一；`GET /conversations/{id}/messages` 出参补 `media_url` / `location` | 见本文 §3 |
| P-8 | §13.1 实体清单 | `message` 增 `media_id`；`type` 扩 `image` / `location` | 见本文 §4 / V41 |
| P-9 | §13.4 数据保留 | 图片媒体沿用 `post_media` 的既有保留口径；账号注销时 `message.media_id` 置空并清理 OSS 对象 | 与「会话正文保留至账号注销」一致 |
| P-10 | §11 验收清单 | 新增「会话图片与位置」一节，验收项引用本文 §7 | 新能力需有验收归属 |
| P-11 | §12.5 错误码 | **不新增任何错误码**；复用 `40001` / `40305` / `40901` / `40902` / `42903` / `50001` | 全局红线：错误码唯一口径源，代码侧禁占号 |

**配套文档变更**：`openapi.yaml`、`数据库设计文档.md` §3.29、`前端详细设计文档.md` 会话详情节、
`后端详细设计文档.md` chat 域、`docs/architecture/编码规范.md` §9 待关闭缺口表。

---

## 2. 口径（唯一真源）

### 2.1 消息类型与载荷

| type | 请求载荷 | 落库 | 出参 | 列表摘要 |
|---|---|---|---|---|
| `text` | `content` | `content` | `content` | 正文截断 |
| `image` | `media_id` | `media_id`，`content=NULL` | `media_url`（现签） | `[图片]` |
| `location` | `location{name,address,poi_id?}` | `content` 存规范化 JSON | `location` 对象 | `[位置]` |
| `apply` / `contact` | 服务端写入 | 不变 | 不变 | 不变 |

- 三项**恰好一项**非空；同时传多项或全空 → `40001`。
- `type` 仍由服务端派生，客户端不允许指定（保留「防伪造联系方式卡」的既有约束）。
- `location` 的 JSON 只允许契约字段，服务端按 `LocationSendPayload` 反序列化后重新序列化落库，
  不接受客户端透传未知字段。

### 2.2 图片审核口径（2026-12-04 用户裁定）

**全体可发 + 仅留举报**：

- `POST /media/{id}/commit` 维持现状（Noop 审核立即 `pass`），图片消息发送不做审核阻塞。
- 兜底约束：
  1. **每会话每发送者每日图片张数上限**（`ChatLimits.IMAGE_DAILY_LIMIT = 20`，2026-12-04 已定）；
  2. **本期不设分钟级限频**（2026-12-04 已定）；异常访问仍由全局 `42903` 熔断兜底；
  3. 举报复用 `POST /conversations/{id}/report`，处置动作写 `audit_log`。
- **残余风险已由用户接受（2026-12-04）**：当前无自动鉴黄/鉴暴，存在被用作骚扰或违规内容
  通道的可能；真实审核（阿里云内容安全或等价服务）列为 P2，本期不阻塞上线。
- 发送时仍强制 `MediaService.ensureOwnedCommittedImage`：阻止引用他人媒体、未 commit 媒体、音频媒体。

### 2.3 额度口径（2026-12-04 用户裁定）

- 未回复额度**只统计文本**，`MessageMapper.countUnrepliedText` 不改。
- 图片/位置不计入未回复额度，但：
  - 未回复达上限时输入区（含「+」面板）整体禁用，保持现有三态；
  - 图片另受每日张数上限约束，计数在**会话行锁内**完成，防并发突破。
- 位置消息不设单独日上限，沿用全局限频。

### 2.4 位置精度（2026-12-04 用户裁定）

- **仅 POI 级**：`name`（≤60）、`address`（≤120）、`poi_id`（≤32，可空）。
- **不保存、不下发经纬度**。
- 「发送当前位置」：系统定位 → 高德逆地理取 `formatted_address`，`name` 固定为「我的位置」，
  `poi_id=NULL`。
- 打开地图：有 `poi_id` 按 POI 打开；无 `poi_id` 按「名称 + 地址」检索打开；均失败降级复制地址。

### 2.5 会话列表摘要

`conversation.last_message_preview` 对图片/位置写 `NULL`，客户端按 `last_message_type` 映射：

| last_message_type | 摘要 |
|---|---|
| `image` | `[图片]` |
| `location` | `[位置]` |

### 2.6 已读回执

- 取「我方最后一条已落库消息」（不限类型）作为判定对象；
- 存在本地 pending 行时不显示任何已读回执；
- 服务端 `peer_last_read_seq` 口径不变。

### 2.7 媒体读取与签名

- 消息接口已做会话成员校验；基于该结果批量签发**只读签名 URL**，不做逐条归属校验（避免 IDOR 与 N+1）。
- 签名 URL **不落库**（约 15 分钟过期），每次拉消息现签；不得进应用日志、访问日志、崩溃上报。
- 媒体行不存在或已删除：`media_url=NULL`，客户端渲染占位块，不阻断整页。

### 2.8 日志与隐私

- 禁止打印：图片签名 URL、位置名称/地址、消息正文、`media_id` 与用户身份的组合。
- 位置名称/地址属于消息正文，纳入「日志禁出现正文」红线。

---

## 3. 接口清单

### 3.1 openapi 片段

```yaml
MessageSendRequest:
  type: object
  description: |
    三选一：`content`（文本）/ `media_id`（图片）/ `location`（位置）。
    恰好一项非空；同时传多项或全空回 `40001`。消息类型由服务端按命中字段派生，
    客户端传 `type` / `sender_id` 一律忽略。
  properties:
    content:
      type: string
      maxLength: 500
      description: 文本正文（与 `message.content` 列宽一致）
    media_id:
      type: string
      maxLength: 32
      description: 已 commit 且属于本人的图片 media_id
    location:
      $ref: '#/components/schemas/LocationSendPayload'

LocationSendPayload:
  type: object
  required: [name, address]
  properties:
    name:
      type: string
      maxLength: 60
      description: POI 名称；「当前位置」固定为「我的位置」
    address:
      type: string
      maxLength: 120
      description: 可读地址（逆地理 formatted_address 或 POI 地址）
    poi_id:
      type: string
      maxLength: 32
      nullable: true
      description: 高德 POI ID；「当前位置」可为空。本载荷不含经纬度

ChatMessageItem:
  type: object
  required: [message_id, seq, sender_id, type, created_at]
  properties:
    message_id: { type: integer, format: int64 }
    seq: { type: integer, format: int32 }
    sender_id: { type: integer, format: int64 }
    type:
      type: string
      enum: [text, apply, contact, image, location]
    content:
      type: string
      nullable: true
      description: 文本正文；图片/卡片为 null；位置为 null（改由 location 下发）
    media_url:
      type: string
      nullable: true
      description: 图片消息的只读签名 URL（响应时现签，约 15 分钟有效）；非图片恒为 null
    location:
      $ref: '#/components/schemas/LocationSendPayload'
    created_at: { type: string, format: date-time }
```

### 3.2 错误码复用

| 场景 | 码 |
|---|---|
| 三选一不满足、字段超长、位置 JSON 非法、`media_id` 非本人/未 commit/非图片 | `40001` |
| 非成员 / 维护只读 / **图片日上限用尽** | `40305` + 场景文案（新增「今日图片发送已达上限，请明天再试」） |
| 位置名称/地址命中敏感词 | `40901`（不落库，不下发命中词） |
| 图片未过审（当前 Noop 不触发，预留真实审核） | `40902` |
| 全局熔断 / 异常访问（非本功能新增） | `42903` + `Retry-After` |
| 其他 | `50001` |

**不得新增错误码。**`40305` 继续按文案区分场景，客户端新增图片额度文案前缀识别；
识别不到的场景不得擅自置为「维护只读」。

### 3.3 幂等与重试

- 沿用 `Idempotency-Key`：同一键重放返回首次 `message_id` / `seq`。
- 图片发送：`media_id` 与幂等键在**首次发送时确定**；上传成功但发送失败时，重发复用同一
  `media_id` + 同一幂等键，不重复上传。
- 上传本身失败：尚未产生消息，重试可重新取票并生成新的 `media_id`；幂等键保持不变。
- 幂等键生成点仍在客户端 `ConversationNotifier`，沿用 `Uuid.v4()`。

---

## 4. 数据模型

### 4.1 V41 迁移

```sql
ALTER TABLE `message`
  MODIFY COLUMN `type` ENUM('text','apply','contact','image','location')
    NOT NULL DEFAULT 'text'
    COMMENT '消息类型：text 文本 / apply 申请卡 / contact 联系方式卡 / image 图片 / location 位置',
  ADD COLUMN `media_id` VARCHAR(32) NULL
    COMMENT '图片消息引用的 media_id；其余类型为 NULL'
    AFTER `content`,
  ADD KEY `idx_message_image_daily` (`conversation_id`, `sender_id`, `type`, `created_at`);
```

- 不新增表：图片复用 `post_media`（`post_id` 可空，commit 不要求帖子上下文，已核验）。
- 不新增列存经纬度（位置只落 `content` JSON）。
- 图片日额度计数走 `idx_message_image_daily`，避免扫会话全部消息。

### 4.2 实体与枚举

- `MessageEntity` 增 `mediaId`。
- `MessageType` 增 `IMAGE` / `LOCATION`。
- `MessageItem` 增 `mediaUrl` 与 `location`（`LocationSendPayload`）。
- `ChatMessageItem` 前端 DTO 同步。

### 4.3 注销与清理

`DeactivateCleanupTask` 现有「正文置空匿名化」需扩展：

1. `message.media_id` 置空；
2. 对应 OSS 展示对象按既有媒体清理口径删除；
3. 保留消息行以维持 `seq` 连续与举报取证结构。

> 该项必须与 §13.4 保留策略同步，否则注销后图片对象成为永久孤儿。

---

## 5. 后端实现约束

### 5.1 发图片（`ChatMessageService.sendImage`）

门禁次序（不可换序）：

```
维护开关 → 成员校验 → 媒体归属/commit 校验 → 会话行锁 → 图片日额度 → 写入
```

- 媒体校验用 `MediaService.ensureOwnedCommittedImage`（复用现有方法，勿新写一套）。
- 图片日额度在行锁内 `COUNT`，达到上限抛 `40305` + 专用文案；常量引用
  `ChatLimits.IMAGE_DAILY_LIMIT`，业务代码禁写字面量。
- 写入走 `ChatMessageWriter.appendLocked`，新增 `mediaId` 参数；图片 `content=NULL`、
  `last_message_preview=NULL`。
- 推送与实时事件复用现有逻辑，载荷仍只含会话 ID 与 seq，不新增字段。

### 5.2 发位置（`ChatMessageService.sendLocation`）

门禁次序：

```
维护开关 → 成员校验 → 位置字段校验（长度/枚举）→ 敏感词（name+address）→ 会话行锁 → 写入
```

- 服务端重新序列化规范化 JSON 落 `content`，不信任客户端透传。
- 未知字段直接丢弃；`name` / `address` 为空或超长 → `40001`。
- 写入 `ChatMessageWriter.appendLocked`，`content=JSON`、`last_message_preview=NULL`。

### 5.3 读消息与签名（`ChatQueryService` + `MediaService`）

- `listMessages` 组装 `MessageItem` 时：
  - `type=image`：收集 `media_id` → 批量签名 → 填 `mediaUrl`；
  - `type=location`：解析 `content` JSON → 填 `location` 对象，`content` 出参置 `null`。
- 新增 `MediaService.signChatImageUrls(Collection<String> mediaIds)`：
  - 入参来自**已完成成员校验**的消息行，方法内不做逐条归属校验；
  - 媒体不存在/非图片 → 返回 null；
  - 禁止在方法内打印 media_id 或 URL。
- 会话列表 `last_message_type` 透传即可（`VARCHAR(16)` 容得下 `location`）。

### 5.4 常量

| 位置 | 新增 |
|---|---|
| `ChatLimits` | `IMAGE_DAILY_LIMIT=20`（2026-12-04 已定）、`LOCATION_NAME_MAX_LENGTH=60`、`LOCATION_ADDRESS_MAX_LENGTH=120`、`LOCATION_POI_ID_MAX_LENGTH=32` |
| `NfrChat`（Dart 镜像） | 同名四项，与后端逐值一致 |
| 前端文案常量 | 图片额度 `40305` 文案前缀「今日图片发送已达上限」 |

---

## 6. 前端落地

### 6.1 输入区「+」面板

- `Composer` 左侧新增「+」按钮（`ValueKey('composer-more')`），点击时收起键盘并展开面板；
  再次点击或点击消息区收起。
- 面板按参考截图布局，但**只放三项**：相册、拍摄、发送位置。
- 三态联动：`disabled`（维护 / 未回复达上限）时「+」一并置灰，不展开面板。
- 面板与输入框互斥：展开面板不影响已输入文本，文本仍保留。

### 6.2 图片发送

- 复用 `mediaPickerProvider` 与 `mediaUploadServiceProvider`，不新建上传链路。
- **P1 单条 1 张**：相册 `pickImages(limit: 1)`、拍摄 `pickFromCamera()`；多选列为 P2。
- `PendingMessage` 扩展：

| 字段 | 说明 |
|---|---|
| `kind` | `text` / `image` / `location` |
| `localBytes` | 图片本地字节，用于上传期与失败态的缩略预览 |
| `mediaId` | 上传成功后的 media_id；发送失败重试复用 |
| `location` | 位置载荷（名称/地址/poi_id） |

- 流程：创建 pending（含本地缩略图 + 幂等键）→ 上传（显示进度态）→ 发送 → 用服务端消息替换 pending。
- 失败：
  - 上传失败 → 标失败，重试重新上传；
  - 发送失败 → 标失败，重试复用同一 `mediaId` + 同一幂等键。
- 重复点击「+」或连续选图：按现有串行队列逐条发送，不并发打乱 `seq`。

### 6.3 图片气泡与查看

- 我方/对方气泡最大宽度约为屏宽 60%，按图片宽高比裁切，圆角与现有气泡一致。
- 发送中显示半透明遮罩 + 进度指示；失败显示「发送失败（点击重发）」。
- 点击进入全屏查看（`InteractiveViewer`，支持双指缩放），点击返回。
- 已发送图片用 `CachedNetworkImage`；加载失败显示占位块，不阻断消息流。
- 已知限制：签名 URL 约 15 分钟过期。重新进入会话会重新拉取并重签；**长时间停留在会话页**
  后回滚查看旧图可能失败，页面需提供一次手动刷新入口（下拉或点击占位块）。

### 6.4 位置发送

- 新增 `location-picker` 模态：
  - 「发送当前位置」：`geolocator` 取点 → `reverseGeocodeLabel` 得到地址；
  - 搜索：复用 `poiSearch`（高德 inputtips）候选列表；
  - 选中后构造 `{name, address, poi_id?}` 发送。
- 位置气泡：定位图标 + POI 名称 + 地址，点击按 §2.4 打开地图；失败降级复制地址。
- 高德 Key 缺失或降级：复用 `amap_degrade` 既有提示，不新造降级文案。
- 平台声明：
  - Android `<queries>` 增加 `amapuri` scheme；
  - iOS `Info.plist` 的 `LSApplicationQueriesSchemes` 增加 `amapuri` / `iosamap`。
- 定位权限流程复用现有实现；相册/相机权限已在发布页配置，无需新增。

### 6.5 会话列表与已读

- 列表摘要补 `image → [图片]`、`location → [位置]`。
- 已读回执判定从「最后一条文本」改为「最后一条已落库的我方消息」；
  本地 pending 存在时仍不显示回执。

### 6.6 兼容与上线

- **无历史客户端**：项目尚未发布，不存在旧版本兼容问题，**不做强制升级与灰度兼容**。
- 新客户端仍保留兜底：default 分支对未知 `type` 渲染「[暂不支持的消息类型]」，
  防止后续再扩类型时出现空气泡。
- 上线顺序：后端 + V41 先上（此时无人能发出新类型）→ 客户端同期发版；无需分批灰度。
- 维护开关沿用 `MESSAGE_ENABLED`，图片/位置与文本同受控。

---

## 7. 验收清单

| # | 用例 | 通过判据 |
|---|---|---|
| 1 | 发图成功 | 相册选 1 张 → 气泡先显示进度后显示图片；`message.type=image`、`media_id` 非空、`content` 为 NULL |
| 2 | 收图成功 | 对方会话增量拉取后看到图片；`media_url` 可访问；非成员拉取返回 `40305` |
| 3 | 发图幂等 | 发送超时后点击重发，沿用同一 `media_id` 与幂等键，服务端只产生 1 条消息 |
| 4 | 上传失败重试 | 断网选图 → 标失败；恢复网络重试 → 重新上传并发送成功，不产生重复消息 |
| 5 | 图片日上限 | 同一会话同日发到第 21 张 → `40305` + 「今日图片发送已达上限」；客户端不置为维护只读 |
| 6 | 引用他人媒体 | 用他人 `media_id` 发图 → `40001`，无消息落库 |
| 7 | 发位置 | 选择 POI → 气泡显示名称 + 地址；`content` JSON 无经纬度字段 |
| 8 | 当前位置 | 定位 → 逆地理 → 名称为「我的位置」、`poi_id` 为空；无 Key/超时走既有降级提示 |
| 9 | 位置敏感词 | 名称/地址命中 → `40901`，无消息落库 |
| 10 | 已读回执 | 我方最后一条为图片时，对方读后显示「已读」；存在 pending 时不显示回执 |
| 11 | 列表摘要 | 图片/位置会话在消息列表显示 `[图片]` / `[位置]`，不显示空白 |
| 12 | 未回复额度 | 连发 3 条文本后输入区与「+」同时禁用；发图不增加未回复文本计数 |
| 13 | 注销清理 | 账号注销后 `message.media_id` 为空、图片对象被删除、消息行与 `seq` 保留 |
| 14 | 维护只读 | 全局开关关闭 → 文本与图片/位置均拒发 `40305`，面板置灰、横幅展示 |
| 15 | 契约门禁 | openapi 枚举、DTO、仓库测试三方一致；未知类型客户端有兜底文案 |

---

## 8. 评审结论与待定项

### 8.1 已定（2026-12-04 用户裁定）

| # | 事项 | 结论 |
|---|---|---|
| 1 | 图片审核 | **全体可发 + 仅留举报**；不阻塞发送，靠日上限、频次限流与举报处置兜底 |
| 2 | 额度口径 | **图片/位置不计入未回复文本额度**；图片单设每会话每日张数上限 |
| 3 | 位置精度 | **仅 POI 级**（名称 + 地址 + 可空 POI ID），不保存/不下发经纬度 |
| 4 | 图片日上限 | **20 张/会话/发送者/日**，写入 `ChatLimits.IMAGE_DAILY_LIMIT` |
| 5 | 旧客户端兼容 | **项目尚未发布，无历史客户端**；不做强制升级与灰度兼容，新客户端保留未知类型兜底 |
| 6 | 无自动审核残余风险 | **接受**；真实审核列 P2，不阻塞本期上线 |
| 7 | 分钟级限频 | **本期不做**：`RateLimitThresholds` 无消息发送轨道，不为本功能新增轨道；异常访问由全局熔断兜底 |

### 8.2 待定

无。原「发图/发位置每分钟频次」待定项已由 2026-12-04 裁定取消。

---

## 9. 分批

| 批次 | 内容 |
|---|---|
| **P1（图片）** | 契约 + V41 + `IMAGE_DAILY_LIMIT=20` + 后端 `sendImage` / 读消息签名 + 前端「+」面板与图片气泡 + 已读/列表摘要连带改动 |
| **P2（位置）** | `LocationSendPayload` + 后端 `sendLocation` + 前端选点模态与位置气泡 + 外部地图降级 |
| **P3（治理增强）** | 真实图片审核接入、消息级举报取证、多选图片（一次最多 9 张）、图片长按保存/转发 |

> 先 P1 后 P2 的原因：媒体链路已就绪，图片能最快形成闭环；位置是独立类型，复用 P1 的面板与
> 消息卡框架，增量成本低，但依赖隐私口径与外部地图跳转的联调。
