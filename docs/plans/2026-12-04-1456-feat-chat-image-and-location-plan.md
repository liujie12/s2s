---
title: 会话图片与位置消息实施 - Plan
type: feat
date: 2026-12-04
origin: docs/plans/2026-12-04-feat-chat-image-and-location-plan.md
artifact_contract: ce-unified-plan/v1
artifact_readiness: implementation-ready
product_contract_source: legacy-requirements
execution: code
---

# 会话图片与位置消息实施 - Plan

## Goal Capsule

- **Objective:** 会话详情可发送、接收并展示图片与 POI 级位置消息；发送失败可安全重试；媒体读取受会话成员边界保护；契约、迁移、文档与守门测试同步落地。
- **Means:** 单发送端点三选一载荷 + 服务端派生类型 (KTD1)；新增 `message.media_id` (KTD2)；位置仅存 POI 载荷 (KTD3)；图片日额度在会话行锁内计数 (KTD4)；读取时批量现签 (KTD5)。
- **Authority:** 产品口径以 `docs/plans/2026-12-04-feat-chat-image-and-location-plan.md` 与 PRD 为准；接口以 `docs/api/openapi.yaml` 为准；阈值以 `ChatLimits` / `NfrChat` 为准；实现冲突时 R 胜产品行为、KTD 胜实现机制。
- **Execution profile:** 先 P1 图片（U1–U7），再 P2 位置（U8–U9）；后端与 V41 先落地，客户端同期发版。
- **Stop conditions:** 发现需要新增错误码、需要修改已应用的 V30 迁移、需要保存经纬度、或契约无法表达三选一时停止并回到口径确认。

---

## Product Contract

### Summary

在现有 1:1 会话中增加图片消息与 POI 级位置消息。图片复用既有 OSS 两步式直传与 Noop 审核链路；位置只保存名称、地址与可空 POI ID，不保存经纬度。发送仍走单一 `POST /conversations/{id}/messages` 端点，消息类型由服务端派生。图片不计入未回复文本额度，另有每会话每发送者每日 20 张上限。

### Problem Frame

当前会话只支持文本与两类服务端卡片，用户无法在站内确认物品细节或约定见面地点，会把沟通推向站外。图片与位置是站内完成交易前沟通的最小补充能力。项目尚未发布，因此可以一次定义正确契约，不需要承担旧客户端兼容成本。

### Key Decisions

- KD1. **图片全体可发，治理只靠举报。** (session-settled: user-directed — chosen over 接入真实审核后再开放 / 限制可发会话范围：优先保留闲鱼式体验，接受无自动鉴黄风险) Governs R7.
- KD2. **图片不计入未回复文本额度，单设每会话每发送者每日 20 张。** (session-settled: user-directed — chosen over 与文本共用额度 / 不设上限：避免正常发图被 3 条文本额度打断，同时保留防刷约束) Governs R7.
- KD3. **位置只保存 POI 级信息，不保存经纬度。** (session-settled: user-directed — chosen over 存坐标但不下发 / 存坐标并下发：与项目剥离 EXIF GPS 的隐私口径一致) Governs R2, R10.
- KD4. **本期不做分钟级限频。** (session-settled: user-directed — chosen over 新增 10 条/分钟轨 / 20 条/分钟轨：现有代码无消息发送轨道，不为非关键路径扩限频体系) Governs R9.
- KD5. **接受无自动图片审核的残余风险。** (session-settled: user-approved — 用户确认接受，真实审核列 P2) Governs R7.

### Requirements

#### 发送能力

- R1. 用户可从相册选择或拍摄一张图片发送，一条消息最多一张图。
- R2. 用户可发送 POI 级位置，载荷含名称、地址与可空 POI ID。
- R3. 消息类型、发送者与可见范围仍由服务端派生；客户端不能指定 `type` 或 `sender_id`；发送端点保持单一且带幂等键。

#### 图片数据与读取

- R4. 图片消息只引用本人已 commit 的图片 `media_id`；非本人、未 commit、非图片一律 `40001`。
- R5. 图片读取由服务端按会话成员身份现签只读 URL；URL 不落库、不进日志；媒体缺失时下发布空并由客户端显示占位。
- R6. 图片消息 `content` 为空、列表摘要为空；会话列表按类型显示「[图片]」「[位置]」。

#### 额度与失败

- R7. 每会话每发送者每日图片上限 20；图片/位置不计入未回复文本额度；未回复达上限时输入区含「+」面板整体禁用。
- R8. 图片上传失败可重传；发送失败重发复用同一 `media_id` 与同一幂等键，服务端不产生重复消息。
- R9. 本期不新增分钟级限频轨；异常访问由全局 `42903` 兜底。

#### 位置与隐私

- R10. 位置消息只保存并下发 `name` / `address` / `poi_id`，任何请求或响应都不得出现经纬度；名称与地址通过敏感词检查。

#### 展示与收尾

- R11. 已读回执覆盖我方最后一条非卡片消息；存在本地 pending 行时不显示回执。
- R12. 账号注销时消息 `media_id` 置空并删除对应 OSS 对象，消息行与 `seq` 保留。
- R13. 不新增错误码；契约、DDL、常量、PRD、数据库设计文档与守门测试同步更新。

### Scope Boundaries

- **Deferred for later:** 真实图片审核；消息级举报取证（`message_ids` 解析媒体）；一次多选 9 张；图片长按保存/转发；分钟级限频；位置地图缩略图。
- **Outside this product's identity:** 语音消息、语音/视频通话、转账、发送宝贝卡片、端内地图渲染。

### Dependencies

- 媒体两步式直传与 `commit` 已可用；`post_media.post_id` 可空，聊天图片无需帖子上下文。
- `MediaService.ensureOwnedCommittedImage`、`OssClient.signAccessUrl`、`displayKeyOf` 已存在。
- 前端 `MediaPicker`、`MediaUploadService`、`poiSearch`、`reverseGeocodeLabel`、`HighAccuracyLocator`、`url_launcher` 已存在。
- 无阻塞依赖。

### Outstanding Questions

无启动阻塞项。实现期未知项记录在 Planning Contract 的 Assumptions 与 Deferred 中。

### Sources

- 变更方案：`docs/plans/2026-12-04-feat-chat-image-and-location-plan.md`
- 契约：`docs/api/openapi.yaml`
- 数据库：`docs/database/数据库设计文档.md` §3.29
- 现有实现：`src/main/java/com/s2s/server/chat/`、`lib/features/message/`、`lib/features/media/`、`lib/features/location/`

---

## Planning Contract

### Key Technical Decisions

- KTD1. **单端点三选一载荷，服务层派生类型。** `MessageSendRequest` 只保留 `content` / `media_id` / `location` 三个可选字段；服务层校验恰好一项非空并路由到文本、图片或位置分支。替代方案是新增独立端点，但会复制幂等与成员校验，且客户端要自行判断端点。
- KTD2. **新增 `message.media_id`，不复用 `content` 存媒体引用。** 图片消息 `content=NULL`、`media_id` 非空；`ChatMessageItem` 只出 `media_url`。替代方案是 `content=media_id`，但会把正文语义与媒体引用混在一列，后续按类型查询易错。
- KTD3. **位置内容以规范化 JSON 落 `message.content`，出参转为 `location` 对象。** 服务端反序列化后丢弃未知字段并重新序列化；客户端不解析原始 JSON。
- KTD4. **图片日额度在会话行锁内 `COUNT`。** 统计条件为 `conversation_id + sender_id + type='image' + created_at ∈ [当日 00:00, 次日 00:00)`，时区取 `Asia/Shanghai`。替代方案是 Redis 计数，但会引入与消息落库不一致的窗口。
- KTD5. **读取签名按会话成员边界批量签发。** `listMessages` 已完成成员校验，签名方法只校验媒体存在、`audit_status=pass`、MIME 为图片；不做逐条归属校验，避免 N+1 与 IDOR。签名 URL 不落库。
- KTD6. **摘要由写入方显式传入。** `ChatMessageWriter` 增加按类型传 `preview` 的入口；图片与位置传 `null`，不得让位置 JSON 被通用截断逻辑写入 `last_message_preview`。
- KTD7. **媒体引用与幂等键在首次发送时确定。** 上传失败尚未产生消息，重试可换 `media_id`；发送失败重发复用同一 `media_id` 与同一幂等键。
- KTD8. **注销清理新增聊天媒体分支。** 按用户消息的 `media_id` 取媒体行、删 OSS 对象与媒体登记，再匿名化消息正文并置空 `media_id`；消息行保留。
- KTD9. **前端 pending 模型扩展为三型，发送串行化。** pending 携带 `kind`、本地字节、`media_id` 与位置载荷；上传期间禁用「+」，避免并发上传打乱 `seq`。
- KTD10. **已读回执取「我方最后一条非卡片消息」。** 文本、图片、位置参与；申请卡与联系方式卡不参与；pending 存在时全部不显示回执。
- KTD11. **签名过期用窗口重载，不整页刷新。** 新增只重取当前已加载窗口并合并的方法，保留本地 pending；图片加载失败显示可点击占位块。
- KTD12. **位置打开地图优先 POI，其次地址检索。** 有 `poi_id` 时走高德 App scheme；否则用 `https://uri.amap.com/search`；两者都失败时复制地址。Android 与 iOS 只声明实际使用的外部 scheme。
- KTD13. **守门测试补两处。** `ChatSchemaTest` 断言 `MessageType` 全集与 V41 ENUM 字符串一致；openapi 守门断言 `LocationSendPayload` 不含 `lat` / `lng` / `latitude` / `longitude`。

### High-Level Technical Design

图片发送与读取的主链路：

```mermaid
sequenceDiagram
  participant C as 客户端
  participant S as 服务端
  participant O as OSS
  participant D as MySQL
  C->>S: POST /media/upload/ticket
  S-->>C: media_id + upload_url
  C->>O: PUT 图片字节
  C->>S: POST /media/{id}/commit
  S-->>C: audit_status=pass + url
  C->>S: POST /conversations/{id}/messages (media_id, Idempotency-Key)
  S->>D: 成员/媒体/日额度校验后写 message(type=image, media_id)
  S-->>C: message_id + seq
  Note over C,S: 对方增量拉取
  C->>S: GET /conversations/{id}/messages
  S->>D: 取消息与 media_id
  S->>S: 批量现签 media_url
  S-->>C: items[].media_url
```

服务端发送门禁，图片与位置共用外层、分支不同：

```mermaid
flowchart TB
  A[发送请求] --> B{维护开关开启?}
  B -- 否 --> X[40305 维护文案]
  B -- 是 --> C{会话成员?}
  C -- 否 --> Y[40305 会话不可访问]
  C -- 是 --> D{载荷类型}
  D -- text --> E[敏感词]
  E --> F[会话行锁]
  F --> G[未回复文本额度]
  G --> H[写入 text]
  D -- image --> I[媒体归属/commit 校验]
  I --> F2[会话行锁]
  F2 --> J[图片日额度]
  J --> K[写入 image]
  D -- location --> L[字段校验]
  L --> M[敏感词 name+address]
  M --> F3[会话行锁]
  F3 --> N[写入 location]
```

前端 pending 消息状态：

```mermaid
stateDiagram-v2
  [*] --> Uploading: 选图后创建 pending
  Uploading --> Sending: 上传成功拿到 media_id
  Uploading --> Failed: 上传失败
  Sending --> Sent: 服务端确认并替换 pending
  Sending --> Failed: 发送失败
  Failed --> Uploading: 上传失败重试
  Failed --> Sending: 发送失败重试(复用 media_id 与幂等键)
  Sent --> [*]
```

### Assumptions

- 项目尚未发布，不存在旧客户端；新客户端仍对未知 `type` 渲染「[暂不支持的消息类型]」兜底。
- `commit` 当前为 Noop 审核并立即置 `pass`；图片发送不额外阻塞审核。
- Android 工程刻意未声明 `CAMERA` 权限，`image_picker` 通过系统相机 Intent 工作；相机拒绝或不可用时降级到相册。
- 高德 Web 服务 Key、定位权限缺失时沿用既有降级路径，不新增用户文案体系。
- 图片签名 URL 约 15 分钟有效；已被 `CachedNetworkImage` 缓存的图片不受影响，未缓存图片可能失败，需手动刷新。

### Implementation Constraints

- 不修改已应用的 V30；新增 V41。
- 不新增错误码；图片额度复用 `40305` + 专用文案。
- 所有阈值引用常量名：Java `ChatLimits`、Dart `NfrChat`、媒体 `NfrMedia`。
- 后端门禁次序不可调换；图片日额度必须在会话行锁之后。
- 前端不写 `for` 循环重试；用户手动重试走既有 pending 行。
- 日志不得出现消息正文、位置名称/地址、媒体签名 URL、`media_id` 与身份组合。
- 契约字段新增不进入 `required`（`media_url` / `location` 可空）。

### Sequencing

1. U1 先落地契约、V41、枚举与常量，后续单元才可编译。
2. U2、U3 依赖 U1；U4 依赖 U3 的媒体查询能力。
3. U5 依赖 U1 契约；U6 依赖 U5；U7 依赖 U5、U6，并需 U3 的出参。
4. U8 依赖 U1、U3；U9 依赖 U8 与 U6 的面板/发送框架。

### Risks and Mitigations

- **无自动图片审核。** 用户已接受残余风险；本期靠日上限、举报处置与运营巡检兜底，真实审核列 P2。
- **签名 URL 过期。** 已缓存图片不受影响；未缓存图片可能加载失败，提供占位块与窗口重载入口。
- **存储成本。** 聊天图片对象保留至账号注销；需观测 OSS 容量与 3M 带宽下的读取体验。
- **位置服务不可用。** 高德 Key 缺失或逆地理失败时禁用「当前位置」，引导改用 POI 搜索。
- **外部地图 scheme 不可用。** 以 https 搜索与复制地址两级降级，不阻断消息阅读。
- **无分钟级限频。** 短时间可连发至日上限；上线后观察举报与发送分布，必要时 P2 增加限频轨。

### Documentation and Operational Notes

- 同步 `docs/design/后端详细设计文档.md` 的 chat 域门禁、媒体签名与消息类型。
- 同步 `docs/design/前端详细设计文档.md` 的会话详情面板、pending 状态与位置选择。
- 在 `docs/architecture/编码规范.md` §9 待关闭缺口表登记 V41 与位置载荷口径。
- 发布顺序：V41 与后端先上，客户端同期发版；V41 无数据回填。
- 观测：图片日额度拒绝只记计数与错误码，不记正文、`media_id` 或签名 URL。
- 变更方案 §8.1 已补「本期不做分钟级限频」，两份文档口径一致。

---

## Implementation Units

### U1. 契约、迁移与常量基线

- **Goal:** 让消息类型、请求/响应 schema、DDL 与常量在编译期与静态守门层同时可用。
- **Requirements:** R2, R3, R6, R13 (see origin P-1, P-5, P-7, P-8, P-11).
- **Dependencies:** 无。
- **Files:**
  - `docs/api/openapi.yaml`
  - `docs/database/数据库设计文档.md`
  - `docs/PRD.md`
  - `src/main/resources/db/migration/V41__message_media_and_location.sql`
  - `src/main/java/com/s2s/server/chat/MessageType.java`
  - `src/main/java/com/s2s/server/chat/entity/MessageEntity.java`
  - `src/main/java/com/s2s/server/chat/dto/MessageSendRequest.java`
  - `src/main/java/com/s2s/server/chat/dto/MessageItem.java`
  - `src/main/java/com/s2s/server/chat/dto/LocationSendPayload.java`
  - `src/main/java/com/s2s/server/common/constants/ChatLimits.java`
  - `lib/nfr_constants.dart`
  - `src/test/java/com/s2s/server/chat/ChatSchemaTest.java`
  - `test/gates/openapi_contract_gate_test.dart`
- **Approach:**
  - V41 只做三件事：扩展 `message.type` 枚举、新增 `media_id` 列、新增图片日额度索引；不改 V30 的既有列。
  - `MessageSendRequest` 三个字段全部可选；长度约束保留在字段级，互斥校验放服务层，避免 Bean Validation 无法表达「恰好一项」。
  - 新增 `LocationSendPayload`，字段为 `name`、`address`、`poi_id`，无经纬度。
  - `ChatMessageItem` 扩两值枚举并新增 `media_url`、`location`，两者都不进入 `required`。
  - `ChatLimits` 与 `NfrChat` 同步四项：图片日上限、位置名称/地址/POI ID 长度。
  - PRD 按变更方案 P-1…P-11 合并；数据库设计文档 §3.29 补 `media_id` 与类型说明。
- **Patterns to follow:** `V30__conversation_and_message.sql` 的枚举扩展示例；`code` 中既有 `@Size` + `@JsonNaming` DTO 写法。
- **Test scenarios:**
  - `ChatSchemaTest` 读取 V41 后断言 `message.type` ENUM 含 `image` 与 `location`，且 `ChatLimits` 引用的类型集合与 ENUM 字符串逐值一致。
  - openapi 守门断言 `ChatMessageItem.type.enum` 恰为 `text/apply/contact/image/location`。
  - openapi 守门断言 `LocationSendPayload` 的属性名不含 `lat`、`lng`、`latitude`、`longitude`。
  - 服务层互斥校验：三字段全空、同时传两项、只传一项，分别得到 `40001` 与对应分支。
  - 字段边界：`content` 超 500、`name` 超 60、`address` 超 120、`poi_id` 超 32 均 `40001`。
- **Verification:** `mvn -B test` 中 chat schema 与 controller 测试通过；`flutter test test/gates/` 通过；`git diff` 中没有 V30 改动。

### U2. 后端发送图片与日额度

- **Goal:** 让图片消息可发送，且媒体归属、日额度、幂等与列表摘要符合口径。
- **Requirements:** R3, R4, R7, R8 (see origin P-1, P-3, P-4, P-9).
- **Dependencies:** U1。
- **Files:**
  - `src/main/java/com/s2s/server/chat/ChatController.java`
  - `src/main/java/com/s2s/server/chat/ChatMessageService.java`
  - `src/main/java/com/s2s/server/chat/ChatMessageWriter.java`
  - `src/main/java/com/s2s/server/chat/ChatCopy.java`
  - `src/main/java/com/s2s/server/chat/mapper/MessageMapper.java`
  - `src/main/resources/mapper/MessageMapper.xml`
  - `src/test/java/com/s2s/server/chat/ChatMessageServiceTest.java`
  - `src/test/java/com/s2s/server/chat/ChatControllerTest.java`
  - `src/test/java/com/s2s/server/chat/ChatImageMessageServiceTest.java`
- **Approach:**
  - 控制器保持单端点，服务层新增统一入口：根据非空字段路由到 `sendText` / `sendImage` / `sendLocation`；`@Idempotent` 保持在控制器层。
  - `ChatMessageService` 注入 `MediaService`；图片分支次序固定为「维护开关 → 成员 → 媒体归属/commit → 会话行锁 → 图片日额度 → 写入」。
  - 媒体校验直接复用 `ensureOwnedCommittedImage`；额度查询在行锁后执行，达到 20 抛 `40305` + `ChatCopy` 新文案。
  - `ChatMessageWriter` 新增 `mediaId` 与显式 `preview` 参数；图片 `content=NULL`、`preview=NULL`。
  - `MessageMapper` 新增图片日额度计数，`MessageMapper.xml` 三处 select 列清单补 `media_id`。
  - 推送与实时事件不变，仍只带会话 ID 与 `seq`。
- **Patterns to follow:** `ChatMessageService.sendText` 的现有门禁与事务结构；`ChatService` 中直调业务校验的写法。
- **Test scenarios:**
  - 成功发送本人的已 commit 图片 → 返回新 `seq`，消息 `type=image`、`media_id` 非空、`content` 与 `last_message_preview` 均为空。
  - 引用他人 `media_id`、未 commit 媒体、音频媒体 → `40001`，无消息落库。
  - 非成员发送 → `40305`，文案与会话不存在一致。
  - 维护开关关闭 → `40305` 维护文案，图片不落库。
  - 同会话同日第 20 张成功，第 21 张 → `40305` + 「今日图片发送已达上限」。
  - 连发 3 条文本后发图：未回复文本计数不增加；输入区禁用由前端负责，后端不因未回复额度拒绝图片。
  - 同幂等键重放 → 返回首次 `message_id` 与 `seq`，不产生第二条消息。
  - 并发两次发图：行锁内计数不突破 20。
- **Verification:** 新增服务测试全绿；`ChatMessageServiceTest` 构造器与 `new MessageSendRequest(...)` 调用已同步；`ChatControllerTest` 验证路由到图片分支。

### U3. 后端读取图片与批量签名

- **Goal:** 消息分页对图片出参 `media_url`，对位置出参结构化对象，并保持签名边界与日志纪律。
- **Requirements:** R5, R6, R10 (see origin P-5, P-7).
- **Dependencies:** U1, U2。
- **Files:**
  - `src/main/java/com/s2s/server/chat/ChatQueryService.java`
  - `src/main/java/com/s2s/server/chat/dto/MessageItem.java`
  - `src/main/java/com/s2s/server/post/MediaService.java`
  - `src/test/java/com/s2s/server/chat/ChatQueryServiceTest.java`
  - `src/test/java/com/s2s/server/post/MediaServiceTest.java`
- **Approach:**
  - `listMessages` 取到消息行后收集图片 `media_id`，一次批量签名；`MediaService` 新增聊天图片签名方法。
  - 签名方法只接受已完成成员校验的调用方传入的 ID；逐条校验媒体存在、`audit_status=pass`、MIME 为图片；不满足返回空值。
  - 位置消息解析 `content` JSON 为 `LocationSendPayload` 填入 `location`，并把 `content` 出参置空。
  - 签名 URL 只在响应体出现；不写日志、不落库。
- **Patterns to follow:** `ChatQueryService` 现有 `MessageItem` 组装；`MediaService.signPublicReadUrl` 的签名实现；`OssClient.displayKeyOf`。
- **Test scenarios:**
  - 分页含 3 条图片消息 → 只调用一次批量签名，三条都带 `media_url`。
  - 图片媒体行被删 → 该条 `media_url` 为空，其余消息不受影响。
  - 位置消息 → `content` 为空、`location` 三字段正确、无经纬度。
  - 非成员拉取 → `40305`，不返回任何媒体 URL。
  - 混合文本/图片/位置/申请卡 → 各自出参形态正确，顺序仍按 `seq`。
- **Verification:** `ChatQueryServiceTest` 与 `MediaServiceTest` 全绿；日志断言中没有 `media_url` 与位置文本。

### U4. 注销清理聊天图片

- **Goal:** 账号注销后聊天图片不再留下 OSS 孤儿，消息行与 `seq` 仍保留。
- **Requirements:** R12 (see origin P-9).
- **Dependencies:** U1, U3。
- **Files:**
  - `src/main/java/com/s2s/server/task/DeactivateCleanupTask.java`
  - `src/main/java/com/s2s/server/task/mapper/TaskMapper.java`
  - `src/main/resources/mapper/TaskMapper.xml`
  - `src/test/java/com/s2s/server/task/CleanupTaskOrchestrationTest.java`
- **Approach:**
  - 在匿名化消息前，按待注销用户查询其消息引用的聊天媒体行（`post_id IS NULL` 且 `media_id` 来自 `message`）。
  - 删除 OSS 展示对象与媒体登记；随后把 `message.content` 与 `message.media_id` 置空。
  - 删除媒体失败只记 WARN，继续匿名化，保持既有任务容错风格。
- **Patterns to follow:** `DeactivateCleanupTask` 现有的按 `postIds` 清理媒体分支；`TaskMapper.xml` 的分批更新写法。
- **Test scenarios:**
  - 用户有 2 条图片消息 → 2 个 OSS 对象删除、媒体行删除、消息行保留且 `media_id` 为空。
  - 用户只有文本消息 → 媒体删除分支不触发，正文照常匿名化。
  - OSS 删除抛错 → 任务继续，消息仍匿名化，记录 WARN。
  - 其他用户的聊天图片不受影响。
- **Verification:** 清理任务测试全绿；注销前后 `seq` 连续性断言通过。

### U5. 前端数据层：DTO、仓库、pending 与发送

- **Goal:** 前端能构造三型发送载荷、维护三型 pending，并按既有幂等语义重试。
- **Requirements:** R1, R3, R7, R8 (see origin P-3, P-4).
- **Dependencies:** U1。
- **Files:**
  - `lib/features/message/message_dto.dart`
  - `lib/features/message/message_repository.dart`
  - `lib/features/message/conversation_provider.dart`
  - `test/features/message/message_repository_test.dart`
  - `test/features/message/conversation_media_provider_test.dart`
- **Approach:**
  - `ChatMessageDto` 新增可选 `mediaUrl` 与 `location`；未知 `type` 保留原值由视图层兜底。
  - `sendMessage` 改为接收一个载荷对象或互斥参数，序列化时只写一个键；保持 `containsKey 才写` 的幂等头写法。
  - `PendingMessage` 扩为 `kind`、`content`、`localBytes`、`mediaId`、`location`、`idempotencyKey`、`status`；`retry` 按 `kind` 分支。
  - `ConversationNotifier` 新增 `sendImage`：创建 pending → 调 `MediaUploadService` → 调仓库发图；上传失败标 failed，发送失败保留 `mediaId` 供重试。
  - 新增图片额度 `40305` 文案前缀识别：命中时只提示，不置维护只读。
  - 发送串行化：上传/发送在途时拒绝新的图片/位置发送请求。
- **Patterns to follow:** 现有 `_dispatch` 的错误分支与 `keepDraft` 语义；`conversation_screen_test.dart` 的假仓库注入方式。
- **Test scenarios:**
  - 文本发送序列化只有 `content`；图片只有 `media_id`；位置只有 `location`。
  - 图片上传成功 → pending 从 sending 变 sent，消息列表出现图片消息。
  - 上传失败 → pending 标 failed；重试重新上传并生成新 `media_id`。
  - 发送失败 → pending 标 failed；重试复用同一 `media_id` 与幂等键，假仓库断言两次键相同。
  - 服务端返回图片额度 `40305` → 移除 pending、提示文案、`maintenance` 仍为 false。
  - 未回复达上限时 `isComposerDisabled` 为 true；图片发送不增加 `unrepliedTextCount`。
  - 未知 `type` 不抛解析异常。
- **Verification:** 仓库与 provider 测试全绿；无 `for` 循环重试。

### U6. 前端输入区面板与图片气泡

- **Goal:** 用户能从「+」面板发图，看到进度与失败态，并能查看全屏图片。
- **Requirements:** R1, R6, R8 (see origin P-1, P-2).
- **Dependencies:** U5。
- **Files:**
  - `lib/features/message/widgets/composer.dart`
  - `lib/features/message/widgets/image_message_bubble.dart`
  - `lib/features/message/conversation_screen.dart`
  - `lib/features/message/widgets/message_bubble.dart`
  - `test/features/message/conversation_screen_test.dart`
  - `test/features/message/conversation_media_screen_test.dart`
- **Approach:**
  - `Composer` 左侧新增「+」，面板含相册、拍摄、发送位置三项；展开时收起键盘；`disabled` 时「+」置灰。
  - 相册单张选择，拍摄单张；相机异常或取消降级到相册，不新增权限声明。
  - 图片气泡最大宽度约屏宽 60%，按图片比例展示；上传中显示不定式进度，失败显示可点击脚注。
  - 点击图片进入 `InteractiveViewer` 全屏页；已发送图片使用 `CachedNetworkImage`，加载失败显示占位块与重试入口。
  - 新增窗口重载方法：只重取当前已加载窗口并合并，保留 pending，用于签名过期后的手动刷新。
- **Patterns to follow:** `MessageBubble` 的左右气泡与脚注结构；`conversation_screen` 现有 pending 渲染；`cached_network_image` 既有用法。
- **Test scenarios:**
  - 点「+」展开面板并收起键盘；再点收起；文本输入保留。
  - 维护或未回复禁用时「+」不可点。
  - 相册选图 → 面板收起、出现上传中气泡、成功后显示图片。
  - 拍摄取消或抛平台异常 → 回退相册或提示，不崩溃。
  - 上传失败 → 气泡显示「发送失败（点击重发）」；点击后重新上传。
  - 点击已发送图片 → 打开全屏并可缩放。
  - 图片加载失败 → 显示占位块与刷新入口；刷新后保留 pending。
- **Verification:** widget 测试覆盖面板、气泡、失败与全屏；真机核对竖图与极端比例不裁切主体。

### U7. 前端列表摘要、已读回执与未知类型兜底

- **Goal:** 图片/位置在会话列表与已读回执中表现正确，未知类型不出现空气泡。
- **Requirements:** R6, R11 (see origin P-2).
- **Dependencies:** U5, U6。
- **Files:**
  - `lib/features/message/conversation_screen.dart`
  - `lib/features/message/message_list_screen.dart`
  - `lib/features/message/message_dto.dart`
  - `test/features/message/message_list_screen_test.dart`
  - `test/features/message/conversation_screen_test.dart`
- **Approach:**
  - `lastOutgoing` 改为「最后一条已落库的非卡片消息」，卡片类型不参与。
  - 列表摘要 switch 补 `image` 与 `location`；未知类型走兜底文案。
  - `ChatMessageDto` 未知类型保留原值，视图层 default 分支渲染「[暂不支持的消息类型]」。
- **Patterns to follow:** 现有 `_receiptFor` 与 `_preview` 分支结构。
- **Test scenarios:**
  - 我方最后一条为图片 → 对方已读后显示「已读」；未读显示「未读」。
  - 我方最后一条为位置 → 同上。
  - 存在 pending 图片 → 任何消息都不显示回执。
  - 会话列表 `last_message_type=image` → 摘要「[图片]」；`location` → 「[位置]」。
  - 未知类型 → 「[暂不支持的消息类型]」，不出现空气泡。
- **Verification:** 列表与会话页测试全绿。

### U8. 后端发送位置与读取映射

- **Goal:** 位置消息可按 POI 载荷发送、校验并读取，且不含坐标。
- **Requirements:** R2, R10 (see origin P-5, P-7).
- **Dependencies:** U1, U3。
- **Files:**
  - `src/main/java/com/s2s/server/chat/ChatMessageService.java`
  - `src/main/java/com/s2s/server/chat/ChatMessageWriter.java`
  - `src/main/java/com/s2s/server/chat/ChatController.java`
  - `src/test/java/com/s2s/server/chat/ChatLocationMessageServiceTest.java`
- **Approach:**
  - 位置分支次序为「维护开关 → 成员 → 字段校验 → 敏感词（名称+地址）→ 会话行锁 → 写入」。
  - 字段校验复用 `ChatLimits` 的长度常量；`poi_id` 可空；未知字段丢弃。
  - 落库前重新序列化规范化 JSON；`preview` 显式传 `null`。
  - 读取映射已在 U3 完成；本单元补服务端发送测试与控制器路由。
- **Patterns to follow:** `sendText` 的敏感词与行锁结构；`MessageType` 枚举扩展。
- **Test scenarios:**
  - 合法位置 → `type=location`、`content` 为规范化 JSON、摘要为空。
  - 缺 `name` 或缺 `address`、超长、`poi_id` 超长 → `40001`。
  - 名称命中敏感词 → `40901`，无消息落库。
  - 地址名称为空串 → `40001`。
  - 非成员/维护关闭 → `40305`。
  - 请求体含 `lat`/`lng` → 服务端丢弃，落库与出参都不含坐标。
- **Verification:** 位置服务测试全绿；读取测试断言 `location` 对象无坐标字段。

### U9. 前端位置选择、位置卡与外部地图

- **Goal:** 用户能选 POI 或当前位置发送，位置卡可打开地图，失败可降级。
- **Requirements:** R2, R10 (see origin P-5).
- **Dependencies:** U8, U6。
- **Files:**
  - `lib/features/message/location_picker_screen.dart`
  - `lib/features/message/widgets/location_message_bubble.dart`
  - `lib/features/message/conversation_screen.dart`
  - `lib/features/message/widgets/composer.dart`
  - `android/app/src/main/AndroidManifest.xml`
  - `ios/Runner/Info.plist`
  - `test/features/message/location_picker_test.dart`
  - `test/features/message/conversation_screen_test.dart`
- **Approach:**
  - 位置选择页含「发送当前位置」与 POI 搜索；当前位置走 `HighAccuracyLocator` + `reverseGeocodeLabel`。
  - 逆地理返回空串时不发送，提示改用搜索；定位权限三态复用既有引导。
  - 位置卡显示名称与地址；点击优先 `amapuri` scheme（有 `poi_id`），否则 `https://uri.amap.com/search`，都失败复制地址。
  - Android `<queries>` 增 `amapuri`；iOS `LSApplicationQueriesSchemes` 增 `amapuri` / `iosamap`。
  - 发送载荷只含名称、地址、可空 `poi_id`，不把坐标带入请求。
- **Patterns to follow:** `poi_search.dart` 的失败即空；`location_permission.dart` 的三态；`url_launcher` 在登录页的外部打开写法。
- **Test scenarios:**
  - 搜索关键词 → 候选列表展示；选择一条 → 发送载荷三字段正确且无坐标。
  - 当前位置成功 → 名称为「我的位置」、地址为逆地理结果、`poi_id` 为空。
  - 逆地理失败 → 不发送，提示改用搜索。
  - 定位权限拒绝 → 展示既有引导，不崩溃。
  - 点击位置卡 → 有 `poi_id` 时打开高德 scheme；无 `poi_id` 时打开 https 搜索；打开失败 → 复制地址。
  - 位置卡在左右气泡中布局正确，长地址不溢出。
- **Verification:** widget 测试与真机核对；Android/iOS 平台声明可被 `canLaunchUrl` 识别。

---

## Verification Contract

| 检查 | 命令 / 方式 | 适用单元 |
|---|---|---|
| 静态分析 | `flutter analyze` | U5–U9 |
| 契约守门 | `flutter test test/gates/` | U1, U3, U7 |
| 前端全量测试 | `flutter test` | U5–U9 |
| 后端全量测试 | `mvn -B test` | U1–U4, U8 |
| 迁移重放 | 空库按 V1→V41 顺序重放，V30 校验和不变 | U1 |
| 真机图片链路 | 选图 → 上传 → 落库 → 对方读取；覆盖竖图与极端比例 | U2, U3, U6 |
| 真机位置链路 | 搜索 POI / 当前位置 / 权限拒绝 / 打开地图失败降级 | U8, U9 |
| 负向守门证明 | 构造缺字段、含坐标、旧 ENUM 的输入，确认新增断言会失败 | U1, U8 |

行为验证以测试断言与真机路径为准，不以编译通过替代。

---

## Definition of Done

- R1–R13 全部满足，且每个 U 单元的 Verification 通过。
- openapi、V41、`MessageType`、Dart DTO、PRD、数据库设计文档五处枚举与字段一致。
- `flutter analyze`、`flutter test test/gates/`、`flutter test`、`mvn -B test` 全绿。
- V30 未被修改；V41 在空库重放成功。
- 无新增错误码；无业务代码裸数字；日志抽查无正文、位置文本与签名 URL。
- 图片日上限、幂等重发、非成员拒绝、注销清理、位置无坐标五条关键路径有测试证据。
- 删除所有试验性代码与临时调试分支，不留在最终 diff。
