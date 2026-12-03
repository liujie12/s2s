# 找丫找 · UI/UX 差距优化迭代方案（B 方案）

> 版本：v1.1（2026-11-27，补入 I0 方向定稿、I2a 视觉基座、G5 面积预演与竞品采样；删除「并列大厂」类表述）
> 定位：**I0 方向定稿 + 7 个主迭代 + I1b 叶子图标 + I2a 视觉基座，共 10 个可独立交付的小切片**。每个切片**先出 UI 设计稿、评审通过后才允许编码**，交付完成即为一次可上线的完整增量（I0 为例外：交付物是定稿方向与基线，不出代码）。
> 权威边界：目标值、验收口径、条目编号仍由 [UI/UX 整体优化方案](file:///d:/developer/code/aicoding/s2s/docs/plans/2026-11-16-UIUX整体优化方案.md)（G1～G6、Q1～Q11、U 条目）与 [PRD](file:///d:/developer/code/aicoding/s2s/docs/PRD.md) 拥有。本文件只拥有**切片、顺序、每片的设计门禁与交付定义**，不产生第二口径。
> 承接关系：本文件是 [设计稿优先计划](file:///d:/developer/code/aicoding/s2s/docs/plans/2026-11-17-1859-feat-uiux-figma-design-first-plan.md) 中 F2（获批后实施）的工程切片。**逐迭代以「该片设计评审通过」作为该片的编码授权**，未评审的迭代不得开工。

---

## 0. 五条硬规则

1. **无设计稿不编码**：任何迭代在 Gate D（设计定稿）签字前，不得创建改 `lib/` 的分支。
2. **每片可独立上线**：迭代之间不共享未完成状态；不允许「先上线一半，等下一迭代补齐」。
3. **不改口径**：五类分类、供需双态、完整度三档、零商业化等既有口径不动；不新增品类、不新增错误码、阈值只引用 Token 名与 `NfrXxx`。
4. **只用能力库**：所有迭代的设计、评审、验收必须走设计能力库（见 §0a）；未运行或库未覆盖的项必须显式登记，不得自创判据、不得手写图标/插画/色值。
5. **不出「并列大厂」结论**：本方案只输出 G1～G6 的达标 / 不达标二分；「未验证」视同未达标。竞品只作差距参照，不做分数估算，不在任何验收文件里写「追平 / 并列」。

---

## 0a. 设计能力库使用规范（强制，适用于所有迭代）

> 依据：设计能力库 0.2.0（`ds.js`）。设计、评审、验收只用库里的方法与判据，**不自行发明标准**。

### A. 四道库门禁（每迭代必跑）

| 时点 | 必跑命令 | 产物 | 失败处理 |
| --- | --- | --- | --- |
| **D0 开工前** | `doctor` → `bench` → `scan-dart` | 环境自检、能力对标、硬编码基线（初始 164 处：color 100 / spacing 47 / font-size 14 / credential 3；2026-11-28 修复凭证日志后 **161，credential 0**） | 环境不过不得开工；`scan-dart` 作为只减不增的基线 |
| **D1 设计稿** | 按迭代类型调用：`visual palette` / `visual rhythm`（视觉）、`icon_*` MCP（图标）、`visual illustrate` 或 `hero`（插画）、`photos`（授权图） | 设计稿 + 生成 manifest + 校验报告 | 生成物 `passed=false` 不得进入评审 |
| **D2 评审** | `check` / `visual audit` / `icon_review` / `icon_set_report` / `illustrate-verify` / `content-audit` / `a11y-audit` / `state-check` | 报告文件 + 逐条判据号 | 任一硬违规即不通过；不能跑的写「未运行 + 原因」，不得写「通过」 |
| **D4 验收** | `scan-dart` + 可跑的 `check` / `gate` + 真机截图 | 前后对比、退出码 | 硬编码增量 >0 或 `check` 回退即验收不通过 |

### B. 六条「不许自行发散」

1. **结论必须落到判据**：每条结论 = 页面 + J 号（J1–J49）或库脚本输出；库没覆盖 → 按库 §7 回流，不得自创判据。
2. **图标不手写**：必须走 `icon_generate → icon_validate → icon_render → icon_review → icon_set_report`；`validation.ok=false` 最多回填重生成 2 次，仍失败就停并报告（库 §4.5）。
3. **插画不新画风**：必须走 `visual illustrate` / `visual hero`，由 `scenes.json` 与风格板派生出图（库 §4.10 / §4.11）。
4. **色值 / 字阶 / 间距不手挑**：视觉稿由 `visual palette` → `visual rhythm` 生成；组件层禁止字面色值（库 §5）。
5. **照片必须可核验**：过 `photos verify`（许可 / 署名 / 哈希），页面每张内容图带 `data-photo-id`（库 §4.9）。
6. **评审不得只写感受**：结论必须是「页面 + 判据号 + 可观察证据」，禁用「整体感觉不错」（库 §3.4）。

### C. 当前可运行性（2026-11-27 实测）

| 能力 | 状态 | 说明 |
| --- | --- | --- |
| `doctor` / `bench` / `scan-dart` / `ledger` / `index` | 可跑 | 已实测 |
| `icon_*` MCP 五件套 | **可用** | `mcp_antling-icon` 提供 generate / validate / render / review / batch / set_report；I1 / I1b 必须走该链路，不得手写 SVG |
| `visual` / `illustrate` / `hero` / `photos` / `colored` | 可跑 | 产物在插件 `out/`，需复制到项目评审目录并登记路径 |
| `check` / `gate` | **可跑（评审页）** | 2026-11-27 已把 `pages` 改为 `prototype-figma/home-search-redesign.html`；实跑 15 条，3 处硬违规（J15×1 / J30×26 / J34×10），详见 D0 记录 |
| `prototype-figma` Token 链 | **可跑，存在既有红** | `probe-token-vars` 124 PASS / 1 FAIL；`probe-layout-offline` 307 PASS / 4 FAIL；I2a 前须分诊 |
| `visual audit` / `a11y-audit` / `motion-check` / `state-check` / `content-audit` / `density-check` / `theme-audit` / `perf-check` / `i18n-check` / `rtl-check` | **依赖 HTML/Web 页面** | Flutter 未桥接：设计稿阶段可对评审 HTML 跑；编码后须标「未运行」，直至 Flutter 桥接完成 |
| 竞品实机采样 | **已完成 3/3（2026-11-28）** | 58 13.62.2 / 闲鱼 7.29.10 / 高德 17.03.0.2008，同机型 21091116C；见 [采样记录](file:///d:/developer/code/aicoding/s2s/docs/design/benchmark/2026-11/README.md)。含第三方卖家昵称头像，仅内部对标，禁止外发 |
| G5 面积预演 | **未完成** | 用 390×844 的真实卡片骨架量首屏非文字视觉块占比：`visual capacity` + `visual audit` + 人工几何复核；结果写入 I0 定稿记录 |
| 真机读屏、帧率、手势 | 库外 | 用项目既有 `NfrPerf` 口径与 TalkBack / VoiceOver 实机验收 |

### D. 评审记录格式（每次评审必填）

| 字段 | 要求 |
| --- | --- |
| 命令 | `node ds.js <cmd> --...` 原文，不得省略参数 |
| 退出码 / 结论 | 退出码 + `passed` 真值 |
| 报告路径 | 报告文件相对路径 |
| 判据映射 | 覆盖的 J 号 / G 号 |
| 未运行项 | 命令 + 原因（无页面 / 无 MCP / 未桥接） |

---

## 1. 每个迭代的统一流程（六步门禁）

| 步骤 | 产物 | 通过标准 | 谁签 |
| --- | --- | --- | --- |
| **D0 库自检** | `doctor` / `bench` / `scan-dart` 三份输出 | 环境全 ✓；硬编码基线已记录（见 §0a-A） | 研发 |
| **D1 设计稿** | 基于真实界面（`real-ui-baseline`）与脱敏真实数据的 Figma / 评审 HTML 稿 | 覆盖本迭代全部状态，标注尺寸/Token 引用，不新造画风；生成物 `passed=true` | 设计 |
| **D2 设计评审** | 评审记录（逐条判据号 + 可观察证据 + 库命令与退出码） | 本迭代列出的判据全部有证据；无「未验证 / 未运行」项 | 产品 + 设计 |
| **D3 编码准入** | 评审结论文档 + 分支 | D2 通过；涉及 Token 的先把真源改好并同步探针 | 研发 |
| **D4 验收** | 真机截图与设计稿逐屏对比、`flutter analyze` / `flutter test` 结果 | 7 条「完整交付」全部成立（见 §2） | 研发 + 产品 |
| **D5 回填** | 《说明文档》§3、原方案对应 U 条目状态 | 记录交付范围、判据结果、回滚方式 | 研发 |

---

## 2. 「完整交付」的 7 条定义

一个迭代只有同时满足以下 7 条，才算完成：

1. 用户可在真机上看到本迭代承诺的**可见变化**；
2. 不存在依赖下一次迭代才完整的「半成品态」；
3. 有明确回滚边界（组件或开关），可单独回退；
4. `flutter analyze` 0 issue、`flutter test` 全绿；
5. 真机截图与评审通过的设计稿逐屏一致（差异需登记并复评）；
6. 能力库证据齐备：D0/D2/D4 的命令、退出码、报告路径可追溯；未运行项已登记；
7. D5 回填完成。

> **I0 例外**：I0 不产出代码，它的「完整交付」按 I0 卡的交付判据执行（方向签字 + 竞品采样 3/3 + G5 面积预演结论），第 1、4 条不适用。

---

## 3. 四条泳道与顺序

| 泳道 | 顺序 | 为什么这样排 |
| --- | --- | --- |
| **基座泳道** | I0 → I2a | I0 用同一组数据定唯一方向与基线（含 G5 面积预演）；I2a 把 U-20 的字阶 / 字体栈 / 光影 / 主色面积规格落进真源，后面所有切片共用 |
| **图形泳道** | I1 → I1b → I5 | I1 建立资产接入机制（SVG 或 CustomPaint 二选一），I1b 补齐三级叶子，I5 的插画与彩色锚点直接复用该通道 |
| **结构泳道** | I2 → I3 → I7 | I2a 先落 Token，I2 再定图片位与卡片骨架，I3 接真图；I7 收口「我的 / 详情」的同类问题 |
| **反馈泳道** | I4 → I6 | I4 先产出 `AppMotion` 六档，I6 的地图过渡直接引用，不写字面量 |

执行顺序：**I0 → I1 → I1b → I2a → I2 → I3 → I4 → I5 → I6 → I7**。I1 与 I2a 可并行做设计稿；I3 的后端封面链路（U-00）可在 I0 阶段并行启动，但 I3 编码必须等 U-00 可联调。

---

## 4. 迭代卡

### 4.0 每迭代的能力库绑定（不得跳用）

| 迭代 | 设计阶段必用 | 评审必用 | 验收必用 |
| --- | --- | --- | --- |
| I0 | `visual palette` → `visual rhythm` → `visual illustrate` 生成候选方向；`bench` 取能力参照 | `visual audit`（候选稿六维）+ `visual capacity`（G5 面积）+ 竞品采样 3/3 | 定稿签字 + 面积预演结论（不涉及代码） |
| I1 / I1b | `icon_generate → validate → render → review → set_report`；`index` 查 J2 / J10 / J11 / J20 / J29 | `icon_set_report`（成套 std ≤8pp）+ 18px / 24px 可辨渲染 + 评审 HTML 跑 `visual audit` | `scan-dart` 增量 0 + 真机截图 |
| I2a | `visual palette` / `visual rhythm` 固化为 Token 板 | `check`（J5 / J28 / J32 / J34）+ 对比度重算 | 五处一致 + `scan-dart` |
| I2 | `visual rhythm`（层级与字阶）+ `visual capacity`（卡片容量与退化档） | `check`（J15 / J32 / J34 / J38）+ `state-check`（加载 / 空 / 错 / 离线） | `scan-dart` + 真机对比 |
| I3 | `content-audit` C2 字段口径 + `photos verify`（若使用授权摄影） | `visual audit` 的 C2 + 判据 J38 / J39 | 列表 P95（含签名开销）+ 真机 |
| I4 | `motion-check` 的规格表 + Token 六档表 | `motion-check`（转场 / 弹层 / reduced-motion） | `motion-check` + 真机帧时间 |
| I5 | `visual illustrate` / `hero` + `illustrate-verify` / `hero-verify`；**不调用 `colored`**（B 方案不加服务入口） | `illustrate-verify --fixtures` 反例 + `visual audit` 的 C1 / C2 | 同上 + G5 首屏 8% 实测 |
| I6 | `motion-check`（图层过渡）+ 地图帧评审稿 | `check`（J2 / J30）+ 压测报告 | `NfrPerf.layerSwitchP95Ms` 口径 |
| I7 | `a11y-audit` / `density-check` / `theme-audit` 的规格约束 | `a11y-audit` + `state-check` | 真机读屏 + `scan-dart` |

> 标注为 HTML / Web 的脚本只对**评审页面**运行；Flutter 侧在桥接前一律以 `scan-dart` + 真机 + 项目自有门禁验收，未运行项按 §0a-C 登记，**不得宣称通过**。

### I0 · 方向定稿（设计门禁，不出代码）

| 项 | 内容 |
| --- | --- |
| 交付物 | 唯一视觉方向 + 六维盲评记录 + 竞品采样集 + G5 面积预演结论；**不产出代码** |
| 为什么单独成片 | 后面 9 个切片都基于同一方向。没有定稿，每片都会各自发散，最后只是「逐片修补」，无法形成系统一致 |
| 对应条目 | U-19（原方案 Phase 0 硬前置） |
| 设计稿 | 2 个候选方向 × 5 核心屏（首页 / 列表 / 详情 / 发布 / 零结果）× 关键状态（有图 / 无图 / 长标题 / 失败）；同一组脱敏数据、同一 390×844 视口 |
| 竞品采样 | 58 / 闲鱼 / 高德 各 ≥1 张同机型（Xiaomi 21091116C）、当期版本的核心屏实机截图；登记版本号、采集时间与来源；公开商店素材只作方向参考 |
| G5 面积预演 | 用真实卡片骨架量首屏非文字视觉块，有图 / 无图两版各出一张计算表；**若不达 8%，候选方向必须含能达标的版式备选**（大图占位 / 分组头图 / 图例带），并在定稿时选定 |
| 评审门禁 | 六维（风格 / 配色 / 版式 / 图形语言 / 内容观感 / 界面活力）逐维排序计分；样本量、评分者一致率、总分与分差规则按 Q8 预登记；无「未验证」项 |
| 编码范围 | 无。I0 期间不得改 `lib/`、`prototype-figma/code.js` 与 Dart Token |
| 交付判据 | 唯一方向签字；竞品采样 3/3 可追溯；G5 预演有结论（达标，或已选定备选版式）；每维结论附判据号与证据 |
| 回滚 / 停止 | 方向未定稿不得进入 I1；样本不足或分差低于预登记阈值时只补样本，不得强行定稿 |
| 边界 | B 方案的入口取舍已定（不加彩色服务入口行），I0 的两个候选只在视觉语言 / 版式 / 图形语言上不同，**不得改动入口层、业务口径与五类分类** |
| 依赖 | 脱敏数据集；竞品采样；P1 基线 |

### I1 · 图形语言打底：分类图标统一

| 项 | 内容 |
| --- | --- |
| 可见变化 | 列表徽标、地图 Pin、筛选面板、详情、发布选择器统一为**同一套自有字形**，不再出现 Material 原厂图标 |
| 对应条目 | 新增 **U-25 分类图标体系**；复用 U-22 的资产接入前置 |
| 设计稿 | ① 一级 5 + 二级 25 共 30 枚主链图标，24 / 48 双档；② 五类灰度对照页；③ 4 处贴合稿（44 徽标、Pin 三态、筛选 chip、选择器行）；④ **三级叶子**：现树共 123 个叶子、122 个图标名，其中 28 个已被引用的自绘字形收敛到同一网格与母题，其余 94 个**回落所属二级字形**，不新增自由图形（理由见下方「I1 的范围说明」） |
| 评审门禁 | 设计库 `icon-spec-v2`：24 网格 / 0.5px 栅格 / 线宽 1.8–2.0 / 主图形 ≤4 / 光学尺寸 19–21 / 留白 ≥1.5 / 48px 覆盖率 10–36%；成套重量差 ≤8pp；24px 可辨；灰度可辨（J2）；可命名（J20）；去色后五类可区分（J29） |
| 编码范围 | 资产接入机制定稿（`flutter_svg` 或转 `CustomPainter`，二选一后全库只走一种）；`CategoryGlyph` 收口到 `_CategoryBadge`、`marker_layer`、`filter_panel`、`detail_screen`、`category_selector_screen` |
| 交付判据 | 5 处全部走同一入口；**全树 122 个图标名不再落回 Material 原厂字形**（服务端新增且未登记的新叶子除外，按中性图标显性降级）；真机 5 屏截图 vs 设计稿一致 |
| 回滚边界 | 组件内保留「字形名 → Material」映射表，可一键回退 |
| 依赖 | 无外部阻塞，纯前端 |

#### I1 变更记录（2026-11-29，用户授权）

手绘线稿与库内彩色图标均未通过用户验收（原话：「视觉效果差、语义表达一般」「手绘的不够形象」「高德的图标设计非常好」「达不到这个标准，图标不建议修改」）。据此改判：

| 项 | 原方案 | 现方案 |
| --- | --- | --- |
| 字形来源 | `icon_*` MCP 生成，禁止手写 SVG | **Phosphor Icons（MIT，经 Iconify 拉取）fill 档**；用户明确要求「重新画 / 在高德基础上微调 / 从图标网站拉取」 |
| 视觉结构 | 24 网格线性、`currentColor` 描边 | **高德式：单色圆盘 + 白色实心字形 + 2px 白环 + 标签同色** |
| 覆盖范围 | 一级 5 + 二级 25 | 一级 5 + 二级 25 + **叶子 122 全部出图** |
| 彩色入口 | §7 记为不做 | **改为做**：金刚区上排 5 个彩色、其余单色；地图 POI 彩色 |
| 评审口径 | `icon-spec-v2`（24 网格 / 线宽 1.8–2.0 / 48px 覆盖 10–36%） | 新结构不在该 spec 覆盖内：改按「盘径 44–56 / 字形占盘 54–58% / 122 枚 fill 覆盖率均值 40.6%」+ 人工对标高德 |
| 已知判据盲区 | — | 库 C1 只统计「单个 SVG 内 ≥2 种高饱和填充」，看不到「CSS 圆盘 + 单白字形」，实跑记 0；需人工判定 |

产物：[I1 图标方案 v3](file:///d:/developer/code/aicoding/s2s/docs/design/i1/I1-图标方案-2026-11-29.html)、[I1b 叶子验收](file:///d:/developer/code/aicoding/s2s/docs/design/i1/I1b-叶子图标验收-2026-11-29.html)、[高德对标图](file:///d:/developer/code/aicoding/s2s/docs/design/i1/reference/amap/)。

**实施结果（2026-11-29）**：资产通道按 P2 定为 `flutter_svg` + `assets/icons/category/{类目id}.svg`（152 枚）；`CategoryGlyph` 收口到 `_CategoryBadge`、`marker_layer`、`map_screen` 详情卡、`filter_panel`、`category_selector_screen`（另连带 `my_publish_screen` / `overlap_list_sheet` / `condition_band` 三处同源消费点）。地图层因单个 `CustomPaint` 无法放 Widget，改用 `CategoryIconPictures` 预解析矢量 `Picture` + 2px 白环。验证见 [说明文档](file:///d:/developer/code/aicoding/s2s/说明文档.md) 2026-11-29 条目；`flutter analyze` 0 issue、`ds.js check` 15/15。**复用已在同日清零**：19 枚形近叶子换新字形（含 5 枚原与所属二级同形者），122 叶子对应 122 个不同图形，仅余 2 条表意备注（50402 / 50403）。**第二轮语义修正（2026-11-29）**：用户复看 [I1b 叶子验收](file:///d:/developer/code/aicoding/s2s/docs/design/i1/I1b-叶子图标验收-2026-11-29.html) 后指出 12 枚语义偏弱/形近的叶子，按「先在 iconfont.cn 按语义检索、检索不到才手绘」的原则重选单色字形：快递分拣=包裹箱、玻璃/窗户清洗=窗格、保姆=护理、上门美容=化妆刷、邻里互助=握手心、招领失物=失物箱、以租代购=签约合同、上下班拼车=拼车、主卧出租=双人床、次卧出租=床（应要求与主卧互换）、床位出租=上下铺、短租床位=宿舍楼、网络销售=喇叭。全部归一化到 256 坐标系（与全仓 152 枚一致），双写 `assets/icons/category/` 与验收页取图目录；内容哈希扫描确认 122 叶子仍 0 重复、assets 与取图目录逐字节一致；来源标注改为 `iconfont-*`；另修正 2 枚语义错配：二手房求购=房+价格徽章（原购物车）、车位租售=停车 P（原车库）；另按评审为 20201 个人求租、20202 合租求租 补充房屋元素：20201=iconfont「房+放大镜」，20202=「房+放大镜+双人」负空间镂空（手绘组合）；再补 203 短租/日租语义——短租民宿=带窗民宿房、日租公寓=双塔公寓楼、短租床位=床+时钟角标（手绘组合）；再重做 7 枚车辆语义：周末拼车=车+太阳、机场/车站接送=候机楼+车、长期拼车=车+循环箭头、私家车出租=车+钥匙、婚车租赁=车+盘花、以租代购=车+￥、货车/工程车转让=自卸车（iconfont）；再按评审把 5 枚小角标改为「车 + 双字文案」（周末/长期/出租/婚车/代购，黑体转 SVG 路径，不依赖字体），28px 可辨。**剩余**：真机 5 屏截图比对未做（无设备）。

#### I1 的范围说明：三级分类怎么算

| 层级 | 规模 | 在 I1 的处理 | 出现在哪 |
| --- | --- | --- | --- |
| 一级 | 5 | 重绘 | 底栏分类入口、筛选大类、详情面包屑、地图图例 |
| 二级 | 25 | 重绘 | 列表 44 徽标、地图 Pin、筛选 chip、详情面包屑 |
| 三级（叶子） | 123（122 个图标名） | 28 个已引用自绘**收敛**到同网格同母题；其余 94 个**回落所属二级字形** | 仅发布页三列选择器的叶子列（18px） |

结论：**三级需要重绘，但要分两片。** I1 先保证全树不出现 Material（28 枚自绘收敛 + 94 枚回落二级）；I1b 再逐叶派生，做到「同二级可辨、语义准确」。不逐枚自由创作，是因为 18px 下 94 个独立造型必然失控（现有代码已有 0.9–1.4 半径细部在 22px 糊成噪点的证据）；做法是「25 个二级母题 + 每叶 1 个差异元素」，车辆族现有 `车 + 楼/环/飞机/人/日历` 已验证 18px 可辨。

### I1b · 三级叶子图标（全量，正式迭代）

| 项 | 内容 |
| --- | --- |
| 可见变化 | 发布分类选择器三级列不再出现 Material 原厂图标；每个叶子有与所属二级同源、可区分、语义准确的字形 |
| 对应条目 | U-25 续 |
| 设计稿 | ① 122 个叶子图标名的**语义审计表**（叶子名 / 现图标名 / 语义判定 / 新母题 + 差异元素 / 18px 与 24px 可辨）；② 25 个二级母题 × 叶子差异元素派生稿；③ 叶子列 18px 贴合稿；④ 语义冲突清单（同二级多叶同形、泛化图标、名不副实） |
| 已确认的语义错配（审计起点） | 顺风车/拼车用 `airport_shuttle`（机场巴士）、二手闲置用 `inventory_2`（纸箱）、求购/求助用 `campaign`（喇叭）、寻物启事用 `search`（放大镜）、借物/互助用 `volunteer_activism`（手托心） |
| 评审门禁 | 同 `icon-spec-v2`；**同一二级下任意两叶在 18px 灰度下必须可区分**；每叶差异元素恰 1 个；语义审计逐行签字，结论须能回溯到类目名 |
| 编码范围 | 扩展 `customGlyphNames` 与 `CategoryGlyphPainter`；若 18px 下差异元素不可辨，叶子列图标尺寸上调并同步行高与热区（视觉尺寸可调，命中区仍 ≥44） |
| 交付判据 | 122 个叶子图标名 0 个落回 Material；同二级内无同形碰撞；选择器叶子列真机截图逐行核对 |
| 回滚边界 | 按字形名回退所属二级图标 |
| 依赖 | I1 的母题与资产通道；**I1 交付后才开工**，两片各自完整 |

### I2a · 视觉基座：Token 升级（U-20）

| 项 | 内容 |
| --- | --- |
| 可见变化 | 全局字阶更细、行高与间距更稳、卡片有统一光影、主色面积受控，整屏气质变化（不是局部改版） |
| 对应条目 | U-20 视觉规格、U-01 elevation（Token 部分） |
| 设计稿 | Token 板：7 档字阶 **11 / 12 / 13 / 15 / 17 / 22 / 28**（库 J34 取值；字重 ≤4、行高落 4px 基线）、间距与圆角、字体栈（Inter → 系统中文，显式登记）、主色 / 分类色面积上限、`elevation/card` 与 `elevation/float` 两档（环境冷灰，不用纯黑）、全部文字色对比度重算表；占位文案改用 `text-secondary` |
| 评审门禁 | J34 字阶恰 7 档；J5 字体族显式含中文回退；J28 主色面积（内容帧 ≤24% / 地图帧 ≤36%）；J32 间距 4 倍；新增文字色对比 ≥4.5:1 |
| 编码范围 | `prototype-figma/code.js` 真源 → `export-dart-tokens.js` → `export-spec-doc.js` → 两个 probe **同提交**；`main.dart` 主题层挂 `fontFamily` 与 elevation |
| 交付判据 | 真源 / Dart / 规范 / PRD 设计规格表 / 两个 probe **五处一致**；`design_tokens.dart` 无手改；analyze/test 全绿；真机前后对比 |
| 回滚边界 | Token 版本整体回退（生成物可重跑） |
| 依赖 | I0 方向定稿；**未定稿不得锁 Token**；不引入中文字体包 |

### I2 · 卡片与首屏节奏

| 项 | 内容 |
| --- | --- |
| 可见变化 | 卡片有层次（阴影/描边/槽位），价格与标题拉开层级，首屏用骨架代替转圈，列表卡与主 CTA 有按压反馈 |
| 对应条目 | U-06 层级与裁撤顺序、U-09 骨架（无图版）、U-10 按压；U-01 的卡片应用（Token 由 I2a 提供） |
| 设计稿 | 列表卡 5 态（无图 / 面议 / 长标题 / 极端比例占位 / 断网）、骨架 3 卡、按压帧、无图占位块（与 I1 字形同源）；**同时冻结图片位规格**供 I3 使用 |
| 评审门禁 | G3 字号比 ≥1.5；J15 槽位固定；J42 首屏不跳动；J9 层次不足换通道；J38 图片位比例与安全区 |
| 编码范围 | `_ListingCard`、`list_states.dart`、卡片主题 elevation；**不动数据层与状态层** |
| 交付判据 | 有图/无图混排不塌陷；首屏无「白屏→内容」跳变；列表卡 / 主 CTA / 底栏 100% 有按压反馈；**且满足 [I0 定稿](file:///d:/developer/code/aicoding/s2s/docs/design/i0/I0-定稿-2026-11-28.md) §4 的补偿项 C-1 / C-2：无图态与有图态首屏非文字视觉块均 ≥8%**（未达标不予验收，方向回退补做盲评） |
| 回滚边界 | 以卡片组件为界 |
| 依赖 | 图片位规格需与 I3 设计稿同批确认 |

#### I2 变更记录（2026-11-29）

| 门禁 | 结果 |
| --- | --- |
| D1 设计稿 | [I2-卡片与首屏-2026-11-29.html](file:///d:/developer/code/aicoding/s2s/docs/design/i2/I2-卡片与首屏-2026-11-29.html) 6 帧 + 规格板（图位 358×201、五槽位、G5 43.7%）；`ds.js check` **15/15** |
| D2 评审 | 用户签字接受 **D-1**（C-1 的 120px 头图 → 201px）与 **D-5**（C-2「≥2:1」→ 16:9）——J38 只允许 1:1 / 4:3 / 16:9 |
| D3 编码 | `list_screen.dart`：16:9 图位通栏 + 44 圆盘 + 定高五槽位（40/32/16/16/44）、价格 22 ÷ 元信息 11 = 2.0、无图头图（主色浅底 + 4px 顶边 + 56 字形 + 「待补封面」）、骨架 3 卡、44px 重试条、整卡 4% 按压；`AppElevation` 由导出脚本增出 |
| D4 验收 | `flutter analyze` 0 issue；`flutter test` 1222 通过 / 13 跳过 / 0 失败；`scan-dart` 161（基线持平，`list_screen.dart` 0 命中）；真机 release 包取证 **4 帧**（地图 / 列表混排 / 无图+面议 / 骨架），见 [说明文档](file:///d:/developer/code/aicoding/s2s/说明文档.md) 2026-11-29 I2 条 |
| 未取得 | 帧③ 极端比例（无 1:1 / 4:3 样本）、帧④ 断网保留列表（列表页无下拉刷新，纯 adb 无法触达 `_StaleBanner`）、帧⑥ 按压帧（静态截屏不可拍，归 I4）；**不计为通过** |
| 新登记差异 | **D-6**：真机徽标（房屋）为类目色圆盘，D1 演示帧为主色填充 —— 属既有类目配色口径，不改语义 |
| 附带发现（已修） | `release-gate.sh` 有注入，但裸 `flutter build apk --release` 漏传 `S2S_IS_RELEASE` 时旧实现默认 false → TLS 强校验静默关闭。已改 `NetworkConfig.production` 缺省跟随 `kReleaseMode`（fail-closed）+ 单测固定；本机连 http 桩须显式 `S2S_IS_RELEASE=false` |

### I3 · 内容锚点：封面链路

| 项 | 内容 |
| --- | --- |
| 可见变化 | 列表、详情、收藏、我的发布出现**真实缩略图**；无图有占位、失败可指认 |
| 对应条目 | U-00 后端批量签名、U-05 图片位与四态、U-23 封面治理三态 |
| 设计稿 | 有图 / 无图 / 极端 1:3 / 加载中 / 加载失败 / 换签失败 6 态；角标规则；详情首图与轮播页码 |
| 评审门禁 | G1「有审封面卡占比」达到 Phase 0 锁定门槛（数值以基线登记为准，不在本文件写死）；J38 三种比例 + 60% 安全区；J39 四态；C2 内容真实性 |
| 编码范围 | 后端 `MapService.toCard` 批量回填（仅 `audit_status=pass`）、`OssClient.signAccessUrl(key, imageProcess)` 一并签名；前端图片位与失败态 |
| 交付判据 | 真实图可见；非 pass 不公开；无 `403 SignatureDoesNotMatch`；签名 URL 不入日志 |
| 回滚边界 | 仅当 `cover_url != null` 才请求，可整体关闭图片来源 |
| 依赖 | **U-00 后端可联调**；未就绪则本迭代只做设计稿，不进入编码 |

**U-00 状态（2026-11-29）：后端已落地，待联调。** `PostMediaMapper.selectPassImageCovers`（新 XML，整页一次 `IN`）+ `CoverUrlAssembler`（`display/` 副本 + `image/resize,w_1080` 现签）+ `MapService.withCoverUrls`（只签当前页）。封面口径 = 该帖 `audit_status=pass` 图片里 id 最小的一张（`post_media` 无封面列）；音频媒体排除。无封面保持 `null`，不补默认图。`mvn -o test` 786 通过 / 0 失败；`openapi.yaml` 零 diff、无 DDL。**I3 前端仍待**：换签失败重试、角标规则、真机联调（需库内存在 pass 媒体）。

#### I3 D1 设计稿（2026-11-29）

| 项 | 内容 |
| --- | --- |
| 产物 | [I3-封面链路-2026-11-29.html](file:///d:/developer/code/aicoding/s2s/docs/design/i3/I3-封面链路-2026-11-29.html)：7 帧（有图 / 无图 / 极端比例 3:4 / 加载中 / 加载失败 / 换签失败 / 详情首图与页码）+ 8 节规格板 |
| D1 门禁 | `ds.js check` **15/15**；债务未升（J27 16/6、J32 39/196、J37 1/1）。首跑 J38 报 1 处（详情帧 `contain` 首图按原图 2.241 计），改图片盒与媒体块同框后复跑全绿 |
| 定稿① | **列表卡不设任何图片角标**（含多图计数 `1/26`）：契约 `PostCard` 无 `media_count`，硬做要么改契约要么列表页 N+1；「1 / N」只在详情轮播（有真数据）。将来只有「内容真实性」类标识可作角标（左上、圆角 4、深色 72% 底、白字 11/16），且须先有契约字段 |
| 定稿② | **⑤ 与 ② 文案必须分开**：「封面加载失败」（红浅底）vs「待补封面」（主色浅底）—— 网络坏与没图是两回事，混写会让用户误判供给质量或反复刷新 |
| 定稿③ | **⑥ 换签失败**：403 `SignatureDoesNotMatch` → 对当前条件静默重取一次（顶部 2px 进度条 + 旧图保留），**每个条件最多 1 次**防 403 循环；不给卡面局部重试按钮（避免与整卡点击抢命中区） |
| 未运行 | G1「有审封面卡占比」需真库统计（未产出数值）；`state-check` / `visual audit` 依赖 Web 页面，Flutter 未桥接，仅对评审 HTML 可跑 |
| D2 签字 | **2026-11-29 用户签字通过**（含角标「列表卡不设」、⑤②文案区分、⑥ 403 静默重签一次三条定稿） |
| D3 编码 | `list_screen.dart`：`_CardCover` 改为有状态（失败自动重试 1 次，靠换 `ValueKey` 重建，不改 URL 参数以免破坏 OSS 签名）+ `_CoverFailedPlaceholder`（error 派生浅红底 + 破图字形 + 「封面加载失败」）+ 403 识别（`NetworkImageLoadException.statusCode == 403` → postFrame 回调上层）；`discovery_providers.dart`：新增 `CoverResignNotifier` / `coverResignProvider`，按 `SearchQuery` 值相等去重，同一条件只重取一次 |
| D3 验证 | `flutter analyze` 0 issue；`flutter test` **1225 通过 / 13 跳过 / 0 失败**（+2 条 `cover_resign_test`）；`ds.js scan-dart` **161 处**（基线持平） |
| D4 结果 | 后端已上生产（`s2s-app:20261130-075120`）；造 1 条演示供给（`post.id=9`，58 详情首图裁切落 OSS，`audit_status=pass`）后真机取证：**① 有图** 与 **⑤ 加载失败** 均通过（`d4-06/07/08-*.png`，⑤ 用临时删展示副本复现并已恢复），**② 无图** 见 I2 帧，**③ 骨架** 见 I2 帧；**⑥ 403 换签已取证（2026-11-30 补验）**：桩注入错误签名（OSS 实测 403 `SignatureDoesNotMatch`）→ 首次响应坏签名、第二次返回真实 URL，真机两帧 `d4-11-cover-resign-403.png` / `d4-12-cover-resign-recovered.png`，桩日志同一条件恰好 2 次请求；**过程中发现并修复真实缺陷**：`invalidate` 触发 `onDispose` 后 Riverpod 复用同一 Notifier 重跑 build，`SearchPager._disposed` 未复位导致刷新结果被静默丢弃（重取成功但 UI 不更新），已在 `build()` 开头复位并加回归单测；全量 `flutter test` 1226 通过 / 13 跳过。G1 有审封面卡占比需真实供给，登记为上线后复测。分类树版本不一致已修（152/152 逐节点一致后追平 `2026-11-14.1`）。演示数据清理 SQL 见《说明文档》同日条目 |

### I4 · 动效与反馈

| 项 | 内容 |
| --- | --- |
| 可见变化 | 页面转场、筛选弹层、按压、骨架淡入、图层切换都有动效，点击不再「没反应」 |
| 对应条目 | U-03 `AppMotion` Token、U-04 `page`/`sheet`/`mask`、U-09 `fade`、U-12 `layer`（实际过渡归 I6，见 D-7）；**U-13 于 2026-12-01 移出 I4、随 I6 实现（D-10）** |
| 设计稿 | 六档规格表（时长与缓动**只写 Token 名**）+ 4 段关键帧（转场 / 筛选弹层 / 按压 / 图层切换）+ 减弱动态终态帧 |
| 评审门禁 | 只动 `opacity` / `transform`，不动布局；J42；系统「减弱动态」开启时归零并直接落终态 |
| 编码范围 | `prototype-figma` 真源 → 导出脚本 → 探针同提交；`app_router.dart`、`filter_panel.dart`、`ai_entry_sheet.dart`、`overlap_list_sheet.dart`、公共 `Pressable` |
| 交付判据 | 六档均有实现与测试证据；`page` / `press` 默认可见；`layer` 未通过性能开闸则保持默认关 |
| 回滚边界 | 全局动效开关 |
| 依赖 | U-03 生成链；`layer` 需压测开闸 |

#### I4-1 地图 Pin 尺寸下调（2026-11-30）

| 项 | 内容 |
| --- | --- |
| 起因 | 用户反馈「图标太大了，当图标太多的时候影响查看」——密集区域 Pin 相互叠压，可读性下降 |
| 范围 | 仅地图 Pin 与聚合簇的数值档位，不改版式、配色、字形映射与叠点逻辑 |
| 定稿 | 用户在选项确认中直接选定：单点 **40→34**、选中 **48→42**、簇三档 **32/40/48 → 28/34/40**；**点击热区透明补偿到 44**（只扩大命中半径，不放大图形） |
| 未出 HTML 对照帧 | 属数值档位标定而非版式变更，按「不新增设计稿」处理；**如实登记，不补签** |
| D3 编码 | `marker_builder.dart`：三档改 28/34/40、`kSinglePointMarkerDiameter = 34`、`kSelectedMarkerDiameter = 42`、新增 `kMarkerMinTouchDiameter = 44`；`marker_layer.dart#hitTestMarker` 命中半径取 `max(视觉半径, 22)`；簇数字字号阈值 48→40，大档 16→15（40 圆内径约 37，`999+` 在 16 号下顶白环）；字形仍取盘的 60%（34→20.4 / 42→25.2），2px 白环不变 |
| D3 验证 | `flutter analyze`（5 个相关路径）0 issue；`flutter test` **1225 通过 / 13 跳过 / 0 失败**；`ds.js scan-dart` **161 处**（基线持平） |
| D4 真机取证 | 2026-11-30 设备 `s8t4wgsww479inif`（1080×2400）：临时数据桩 [dense_stub.py](file:///d:/developer/code/aicoding/s2s/.tmp/dense_stub.py) 回两处定位中心共 144 枚图钉（叠点堆/小簇/大簇/单点混排），仅 `--dart-define` + `adb reverse` 指向，未改 `lib/`。证据：[d4-09-dense-initial.png](file:///d:/developer/code/aicoding/s2s/docs/design/i4/d4-09-dense-initial.png) / [d4-10-dense-zoom.png](file:///d:/developer/code/aicoding/s2s/docs/design/i4/d4-10-dense-zoom.png)。桩不按 `post_type` 过滤，右下「288 条」为两次请求之和的桩口径，非产品缺陷 |

#### I4 D1 设计稿（2026-11-30）

| 项 | 内容 |
| --- | --- |
| 产物 | [I4-动效与反馈-2026-11-30.html](file:///d:/developer/code/aicoding/s2s/docs/design/i4/I4-动效与反馈-2026-11-30.html)：6 帧（转场 / 筛选弹层 / 按压 / 图层切换 / 减弱动态终态 / AI 入口弹层遮罩）+ 六档规格表 + 6 节规格板；每帧带「重播」按钮，按真实时长与缓动播放 |
| D0 基线 | `doctor` 全 ✓；`scan-dart` **161 处**（font 14 / color 100 / spacing 47，与基线持平） |
| D1 门禁 | `ds.js check` **15/15**（首跑 J30 27 处 / J34 5 处 / J38 1 处：命中区抬到 44、字号回 17/28、详情首图改 358×201 后复跑全绿）；`motion-check --url` **无布局属性过渡**；`motion-check` 全量 **50 条 / 11 组**全过（库内 fixtures，仅作库基线证据，不替代本项目页面断言） |
| 本轮定稿（2026-12-01 已签） | ① 六档只引用 `motion/*`，不写数值到业务代码；② `layer` 默认关、压测开闸归 I6；③ 减弱动态六档归零直接落终态；④ 回滚 = 单一 `AppMotion.enabled` 开关；⑤ **筛选弹层保留透明遮罩**（用户 2026-11-30 裁定，不改现有「不压暗背后结果」体验），`mask` 档由 AI 入口弹层等本来就有遮罩的弹层承载 |
| 设计稿边界 | 帧内文案与数据为示意（沿用 I2/I3 演示数据），**不构成版式或内容变更**；D3 以真实界面为准，只挂动效，不改字段、分类树、筛选逻辑、卡片槽位与 Pin 口径 |
| 未运行 | 真机帧时间与低端机掉帧属 D4 证据，设计稿不预填；`state-check` / `a11y-audit` 依赖 Flutter 桥接，D4 前标「未运行」 |

#### I4 D3 编码（2026-12-01）

| 项 | 内容 |
| --- | --- |
| Token 链 | `export-dart-tokens.js` 增出 `AppMotionDuration`（六档 ms）与 `AppMotionEase`（PRD 原词），产物仍不 import Flutter、不落 Curve；`probe-token-vars.py` 原「动效不得导出」断言改写为「六档时长/原词与 MOTION 逐项一致 + 不出现 Curve/Cubic/SpringSimulation」，探针 **129 通过 / 1 失败**（失败项为既有 D-01，非本次引入）；`build-delivery.js` 同步交付副本 |
| 映射层 | 新增 `lib/app_motion.dart`：`spring` = `Cubic(0.2,1.12,0.32,1)`（约 3% 过冲，避免整屏弹层「窜一下」）、`ease-out` = `Curves.easeOut`；`AppMotion.enabled` 全局开关、`shouldAnimate` 同时看系统「减弱动态」、`layerEnabled` 默认 false |
| 组件 | 新增 `lib/widgets/app_sheet.dart`（`showGeneralDialog` 自绘：sheet 240ms spring + mask 180ms ease-out 同时起步，遮罩默认主色 40%，点遮罩关闭、值回传、减弱动态 0ms）、`lib/widgets/pressable.dart`（0.97 缩放 + 4% 冷灰、减弱动态只留覆盖层）、`lib/widgets/fade_in.dart`（180ms 淡入） |
| 接线 | `main.dart` 全平台注册 `AppPageTransitionsBuilder`（260ms，右滑入/左滑出）；`list_screen.dart` 筛选弹层换 `showAppSheet`、骨架→内容与分页追加淡入、卡片换 `Pressable`；`ai_entry_sheet.dart` / `overlap_list_sheet.dart` 换 `showAppSheet`；`home_shell.dart` 四键换 `Pressable`；`detail_screen.dart` 主 CTA、`publish_screen.dart` 提交键包 `Pressable` |
| D3 验证 | `flutter analyze` **0 issue**；`flutter test` **1240 通过 / 13 跳过 / 0 失败**（+14：app_motion 7 / pressable 2 / app_sheet 3 / fade_in 2；`home_nav_bar_test` 由 `InkWell` 改判 `Pressable`）；`ds.js scan-dart` **161 处**（font 14 / color 100 / spacing 47，基线持平） |
| 差异登记 | **D-7**：`layer` 只落 Token 与默认关开关，实际图层过渡按 2026-11-17 口径归 U-12 / I6；**D-8**：页面转场从 Material 平台默认改为全平台右滑 260ms（全局可见变化，属 U-04 范围）；**D-9**：弹层路由由 `showModalBottomSheet` 改为自绘 `showGeneralDialog`，换取 240/180 分档时长与减弱动态归零，三处调用点已全部迁移并有用例覆盖；**D-10**：U-13 进场 stagger 移出 I4 —— I6 泳道本就包含 U-11/U-12/U-13，I4 六档规格不含 stagger，且 `marker_layer` 将被 I6 的 U-12 重写，先做会返工并缺帧时间基线；U-13 随 I6 与 U-12 一并落地 |
| D4 真机取证 | 2026-12-01 设备 `s8t4wgsww479inif`（1080×2400）：release 正式包（`S2S_IS_RELEASE=true` + `S2S_API_BASE_URL=https://s2s.build110.com` + 正式签名，126.4MB）装机。证据：[d4-13-release-home.png](file:///d:/developer/code/aicoding/s2s/docs/design/i4/d4-13-release-home.png)（地图首屏）、[d4-14-release-list.png](file:///d:/developer/code/aicoding/s2s/docs/design/i4/d4-14-release-list.png)（列表 0 结果空态）、[d4-15-release-filter-sheet.png](file:///d:/developer/code/aicoding/s2s/docs/design/i4/d4-15-release-filter-sheet.png)（筛选弹层，**无遮罩、背后结果可见**）、[d4-16-release-ai-sheet-mask.png](file:///d:/developer/code/aicoding/s2s/docs/design/i4/d4-16-release-ai-sheet-mask.png)（AI 入口弹层，**40% 遮罩**）、[d4-17-release-city-list.png](file:///d:/developer/code/aicoding/s2s/docs/design/i4/d4-17-release-city-list.png)（扩大到全城仍 0 条）、[d4-18-release-publish-transition.png](file:///d:/developer/code/aicoding/s2s/docs/design/i4/d4-18-release-publish-transition.png)（页面转场终态：发布页）。**未取得**：按压中间帧（静态截屏不可拍）、分页追加淡入（正式库该区域无供给，无法翻页）、减弱动态实机对比（与终态同图）—— 三者分别由 `pressable_test` / `fade_in_test` / 减弱动态单测覆盖，**不计为真机通过**。正式库 5km/全城均 0 条，卡片与详情帧需真实供给，登记为上线后复测。**补充真机（debug + 本机桩，2026-12-01）**：桩扩到 40 条并支持分页后，取证 [骨架帧](file:///d:/developer/code/aicoding/s2s/docs/design/i4/d4-22-debug-list.png) 与 [内容帧](file:///d:/developer/code/aicoding/s2s/docs/design/i4/d4-23-debug-list-content.png)，分页追加到 40 条（底部「没有更多了」）。**按压中间帧已取证**（用户手动按住 + `screenrecord` + ffmpeg 抽帧）：[按下前](file:///d:/developer/code/aicoding/s2s/docs/design/i4/d4-24-press-before.png) / [按住中](file:///d:/developer/code/aicoding/s2s/docs/design/i4/d4-25-press-mid.png) / [释放后](file:///d:/developer/code/aicoding/s2s/docs/design/i4/d4-26-press-after.png)，卡面亮度 255 → 245（4% 冷灰覆盖，逐帧量化可复核），按压段约 1.0–4.0s。**分页已验证**：取证时临时把桩的第 2 页延迟 2s（已恢复原样），真机触发 page=2 请求并 200 返回，列表追加到 40 条，[终态帧](file:///d:/developer/code/aicoding/s2s/docs/design/i4/d4-27-pagination-end.png) 显示「没有更多了」；**180ms 淡入中间态仍未截到**——新卡片从列表底部之外追加，淡入发生在可视区外，静态帧无法取证，由 `fade_in_test` 覆盖。减弱动态对比同样未取证。两项均不计真机通过 |



#### I4 D5 回填（2026-12-01）

| 项 | 内容 |
| --- | --- |
| 回填范围 | 《说明文档》§三 I4 条目、本卡「对应条目 / 差异登记 / 本行」、[原方案](file:///d:/developer/code/aicoding/s2s/docs/plans/2026-11-16-UIUX整体优化方案.md) §5 W2/W3 的 U 条目状态 |
| 回滚边界 | 单一 `AppMotion.enabled` 开关，关闭后六档归零、直接落终态 |
| 收口结论 | I4 范围内交付完成；U-12 实际图层过渡随 I6（D-7），U-13 随 I6（D-10） |
| 残留缺口 | 分页 180ms 淡入中间态（新卡在可视区外追加，`fade_in_test` 覆盖）、减弱动态实机对比、真机帧时间 / 低端机掉帧（I6 压测时补） |
| 签字 | 2026-12-01 用户按现状签字：接受 U-12 / U-13 随 I6、三项真机缺口与既有 D-01；7 条 DoD 中第 2、5 条为条件成立，不作全绿宣称 |

### I5 · 图形进入信息层（B 方案）

| 项 | 内容 |
| --- | --- |
| 可见变化 | 空态、错误态、图例、发布成功卡出现成套插画与彩色锚点，首屏不再纯文字 |
| 对应条目 | U-08 空态插画、U-22 资产扩展、U-15 供需符号、新增 **U-26 彩色锚点（B 方案）** |
| 设计稿 | 6 个空态（列表空 / 零结果 / 收藏空 / 消息空 / 无网络 / 权限）、地图图例、发布成功卡、彩色徽标一致性校准稿（现为资源实色 / 需求浅底，只校准不改语义） |
| 评审门禁 | G5 三条件同时成立：390×844 首屏非文字视觉块 ≥8%、首屏至少一张真实内容图（无图用同骨架大字形）、插画/IP/分类字形同源同画风；J7 / J11 / J25 / J26 / J27 / J40；C2 |
| 编码范围 | 空态组件、图例、发布成功卡；沿用 I1 的资产机制 |
| 交付判据 | 每屏至少一处 ≥8% 图形且落在卡片/图例/信息区/空态内部；插画至少在 3 处复用 |
| 边界 | **不加首页彩色入口行**（A 方案不做）；C1 仍为 0，验收表必须写「策略性不适用」，不得写「通过」 |
| 回滚边界 | 插画按场景独立资产，可单屏回退 |
| 依赖 | I0 的 G5 面积预演结论；预演不达 8% 时必须按 I0 选定的备选版式执行，**不得下调门槛** |

#### I5 变更记录（2026-12-01，用户裁定）

| 项 | 原口径 | 现口径 |
| --- | --- | --- |
| 插画来源 | 必须走 `visual illustrate` / `hero`，由 `scenes.json` + 能力库角色常量派生；J40 管「不新增画风」 | **改为 Storyset（Rafiki）7 张 + 品牌改色**：`no-data / search / empty / envelope / no-connection / security / uploading`；`#407BFF → #0B7C8C`、`#FF8B7B → #DE9A5A`，肤色与深色不动；能力库产物只作参照，**不作为交付** |
| 许可 | — | Storyset 免费许可**可商用但必须署名**：D3 在 App「关于/设置」页加 `Illustrations by Storyset` 并链接 storyset.com；未加署名不得发布。iconfont 因页脚禁止直接商用，不采用 |
| 评审判据 | J40「插画来自骨架与动作库」 | **J40 由用户裁定覆盖**；J11 / J25 / J26 仍成立；**J7 如实记为「部分成立」**（插画为通用素材，独有性由品牌改色 + 五类字形 + Pin 体系承担） |
| 选型经过 | — | 能力库人物（否决）→ 品牌 IP 两批（否决）→ 信息波（否决「不好看」）→ Storyset 首轮（否决收藏/列表/权限/消息语义）→ **Storyset 语义修正 + 品牌色（用户逐张确认）** |
| 不变 | — | 6 个空态 / 地图图例 / 发布成功卡 / 彩色锚点校准；不加首页彩色入口行；C1 仍为 0（策略性不适用） |
| 回滚 | — | 插画按场景独立 SVG，可单屏回退；空态组件保留文字降级；署名行只在「关于」页，不影响回滚 |
| 证据调整 | `illustrate/hero` 的 verify 作为 D1 证据 | 交付证据改为 `storyset/brand/manifest.json`（7 张来源 URL / viewBox 500×500 / SHA-256 / 品牌青残留 0）+ 署名检查；`illustrate/hero` 仅保留为配色参照 |

#### I5 D4 真机验收（2026-12-02）

| 项 | 结果 |
| --- | --- |
| 包 / 设备 | release 正式签名包（`S2S_API_BASE_URL=https://api.zhaoyazhaoapp.com`）；Xiaomi 21091116C / Android 13 / 1080×2400 |
| 已取证（8 张） | `10-home-granted`（地图图例「资源/需求」）、`11-list-empty`（no-data）、`12-zero-result`（search）、`14-messages`（envelope）、`19-favorites-empty`（empty）、`25-offline`（no-connection + 重试）、`26-permission`（security）、`17-settings-attribution`（Illustrations by Storyset） |
| G5 面积实测 | 空态带 342×242dp ÷ 360×800dp = **28.7%**；错误/权限态 220×155.6dp = **11.9%**；均 ≥8% |
| 插画复用 | 7 张中 6 张已在真机出现；同一 `EmptyIllustration` 组件在列表 / 收藏 / 消息 / 错误 / 权限 5 处复用 |
| 未取证（1 张） | **发布成功页**：发布闸要求「绑定手机号」，`18674750845` 已归属另一账号且手机号登录已下线 → **外部阻塞，不计通过** |
| 遗留 | 发布成功页当前 `maxWidth=160`（6.3% < 8%）；因无法真机取证，先保持测试可绿（190dp 会使测试视口下按钮不可见）。补拍前需把 CTA 移出滚动区或改版式，再提到 ≥190dp |
| 结论 | D4 **部分通过（2026-12-02 用户裁定按 A 方案关闭 I5）**：8/9 张取证完成，G5 在已取证屏成立；发布成功页与 G5 剩余缺口作为遗留登记，明确不写「通过」，待账号/资质条件具备后补拍并按「CTA 移出滚动区 + 插画 ≥190dp」修版 |

### I6 · 地图叠层视觉语言

| 项 | 内容 |
| --- | --- |
| 可见变化 | Pin 选中态可辨、有图例、进场有节奏、切换图层有过渡 |
| 对应条目 | U-11 选中态、U-12 图层过渡、U-13 进场 |
| 设计稿 | Pin 三态（默认 / 选中 / 叠点）+ halo、图例、进场分批规则、5 万点压测画面 |
| 评审门禁 | 命中区 ≥44（J30）；灰度下双通道可辨（J2）；性能口径引用 `NfrPerf.layerSwitchP95Ms` |
| 编码范围 | `marker_layer.dart`；动效时长引用 I4 的 `AppMotion` |
| 交付判据 | 选中与未选中一眼可辨；动效关闭态 P95 ≤ 阈值；开启态单独判定，未过则保持默认关 |
| 回滚边界 | 动效开关 |
| 依赖 | I4 的 `AppMotion`；压测基线 |
| D1 设计稿 | [I6-地图叠层-2026-12-02.html](file:///d:/developer/code/aicoding/s2s/docs/design/i6/I6-地图叠层-2026-12-02.html)：6 帧（Pin 三态 + halo / 图例与灰度双通道 / 图层过渡 / 进场分批 / 5 万点压测画面 / 减弱动态终态）+ 6 节规格板；`gates.config.json` 已登记评审页 |
| D1 门禁 | `ds.js check` **15/15**；`motion-check --url` **无布局属性过渡**；J32 债务 **46/196**，I6 页面离网间距探针复测 **0 条**（较基线未升） |
| D1 定稿（2026-12-02 已签） | ① U-11 以 **42** 为准（沿用 2026-11-30 I4-1 档位，非原文 48），补 halo 约 64 与 0.97→1.02 回弹（两段 `motion/press` + `spring`）；② U-12 整层 opacity 200ms（旧 100ms 淡出 + 新 100ms 淡入），新选择到达即取消旧过渡；③ U-13 仅首帧、按距离分批，单批 `motion/fade` 180ms，批间隔复用 `motion/press` 80ms，单批上限待新增 `NfrPerf.enterStaggerBatchMax`；④ 压测用 `.tmp/` 临时桩造 5 万点；⑤ `layerEnabled` 默认关，压测通过才开闸 |
| D1 未运行 | 真机帧时间与 5 万点压测属 D4，设计稿不预填；`state-check` / `a11y-audit` 依赖 Flutter 桥接，D4 前标「未运行」 |
| D3 编码 | `marker_layer.dart`：U-11 选中 halo（约 64）+ 0.97→1.02→1 回弹（两段 `motion/press` + `spring`），命中仍取 `kMarkerMinTouchDiameter`；U-12 整层 `Opacity` 200ms（旧 100ms 淡出 + 新 100ms 淡入），过渡中再切换则取消旧过渡、从当前不透明度淡入最新点集；U-13 仅首帧、按距离分批（`NfrPerf.enterStaggerBatchMax`）+ 单批 `motion/fade` 180ms + 批间隔 `motion/press`，按批 `saveLayer` 避免图标/文字缓存按帧膨胀；`AppMotion.layerEnabled` 仍默认关 |
| D3 验证 | `flutter analyze` **0 issue**；`flutter test` **1246 通过 / 13 跳过 / 0 失败**（+6：分批 3 / 图层 2 / 减弱动态 1）；`ds.js scan-dart` **162 处**，本迭代改动文件 **0 命中**（+1 为 I5 已提交改动，非本轮引入） |
| D4 压测（2026-12-03，profile 包 + `.tmp/i6_pressure_stub.py`，设备 `s8t4wgsww479inif` / 1080×2400） | 场景：供需各 25,000 原始点（合计 **50,000**，面板计数 `50000 条`）；口径：筛选面板选 3km 后连续切换 **20 组不同筛选组合**（每组均为不同 query，含冷缓存网络往返），样本 **20 成 / 0 取 / 0 败**，缓存命中 10/20。**关闭态**（`layerEnabled=false`）：切换 P95 **465.0ms**，轴② 占比 **50%（10/20）**，缓/网/聚/绘 = 0/**334**/0/**11** ms；帧 P95 138.0ms、超 16ms **95.2%**。**开启态**（临时 `layerEnabled=true`，测后已回退）：切换 P95 **472.0ms**，轴② **50%（10/20）**，缓/网/聚/绘 = 0/**382**/0/**7** ms；帧 P95 159.4ms、超 16ms **96.9%**。 |
| D4 结论 | **阈值未过（不写「通过」）**：两态切换 P95 均 > `NfrPerf.layerSwitchP95Ms`（300ms），主因是 50,000 原始点经 `adb reverse` 传输 + 客户端 JSON 解析（网络段 334/382ms）；聚合与绘制段仅 0/11 与 0/7ms，说明动效本身不是瓶颈。开启态帧 P95 **159.4ms** 高于关闭态 **138.0ms**（+15.5%），超 16ms 占比 96.9% vs 95.2%，不满足「帧时间不劣化」。按 D1 定稿「未过则保持默认关」，`AppMotion.layerEnabled` 维持 **false**，不新增开闸改动。**可见变化已真机取证**：5 万原始点首屏、选中态 42 + halo + 信息卡。 |
| D4 证据 | [首屏 5 万原始点](file:///d:/developer/code/aicoding/s2s/docs/design/i6/d4/01-profile-首屏-5万原始点.png)、[关闭态切换 P95](file:///d:/developer/code/aicoding/s2s/docs/design/i6/d4/02-关闭态-图层切换P95.png)、[开启态切换 P95](file:///d:/developer/code/aicoding/s2s/docs/design/i6/d4/03-开启态-图层切换P95.png)、[选中态 halo 与信息卡](file:///d:/developer/code/aicoding/s2s/docs/design/i6/d4/04-选中态-halo与信息卡.png)、[gfxinfo 关闭态](file:///d:/developer/code/aicoding/s2s/docs/design/i6/d4/05-gfxinfo-关闭态.txt)、[gfxinfo 开启态](file:///d:/developer/code/aicoding/s2s/docs/design/i6/d4/06-gfxinfo-开启态.txt) |
| D4 未取证 | 进场分批与选中回弹的**中间帧**：静态截图拍不到，由 `test/features/map/marker_layer_motion_test.dart` 6 条单测覆盖，**不计为真机通过**。 |
| D4 库检查补跑（2026-12-03） | `state-check`（库内 3 模板 × 4 态）：**8/12 通过**，4 项失败全部是「截图与基线不一致」（waterfall-empty/offline、service-grid-empty/offline），行为断言（恢复动作 84×44、`role`、文案、插画 `alt`）均通过；该命令只覆盖库模板，**不覆盖 I6 页面**，不计为 I6 的态验收。`a11y-audit --pages I6-地图叠层-2026-12-02.html`：**critical 0 / serious 0 / advisory 1**（200% 字号横向溢出 15px），对比度 77 项、点击区问题 0、动效 0s，退出码 0。报告 [07-state-check.json](file:///d:/developer/code/aicoding/s2s/docs/design/i6/d4/07-state-check.json)、[a11y-audit-I6.json](file:///d:/developer/code/aicoding/s2s/docs/design/i6/d4/a11y-audit-I6.json)。**口径**：两项只对评审 HTML 成立，Flutter 未桥接，真机读屏与真机态验收仍未运行。 |
| D4 环境与清理 | profile 包，`--dart-define=S2S_API_BASE_URL=http://127.0.0.1:8099/api/v1` + `S2S_IS_RELEASE=false`；压测期仅在 `android/app/src/profile/AndroidManifest.xml` 临时放行明文，**已回退**；桩进程已停、`adb reverse tcp:8099` 已移除。 |
| D4 量化（2026-12-03，优化前） | profile 包 + 25k/type 桩，分段计时（临时探针，已移除）：单请求传输+UTF8 147–204ms（独立 dio `ResponseType.plain`）、JSON 解码 **7–18ms**（dio 5.11.1 默认 `FusedTransformer`，**主 isolate**）、`GzipInterceptor` 体积统计整包重编码 **30–56ms**、`PinsCompactDto.fromJson` 建 25k 对象 **19–44ms**；真实 `net` 132–317ms（偶发 1.3s，为 adb reverse 重传抖动）。 | 
| D4 优化（2026-12-03） | 两处纯开销：① `map_dto.dart` 的 schema 索引原本**每行重建**（25k 次），外提为每响应一次（`_parsePins` / `_schemaIndexOf`）；② `GzipInterceptor` 解压后字节数需整包重编码，而生产装配 `onStats=null`、`extra` 无消费者，改为**仅传入 `onStats` 才测量**（否则记 null）。验证：`flutter analyze` 0 issue；`map_dto` / `gzip_interceptor` / `discovery_providers` 共 **35 条测试全过**（测试与 §11.5 文档已同步）。 | 
| D4 复测（2026-12-03，gzip 桩） | 口径修正：压测桩补 `Content-Encoding: gzip`（对齐生产 Caddy `encode gzip`），该 50k 点 payload **1.09MB→234KB（4.7×）**；同时补 `/cities` 以便定位不可用时进入地图页。两轮 × 20 次分类切换（冷 4 + 热 16/轮）：**P95 394ms / 372ms**；冷样本 `net` **85–200ms**（较优化前 334ms 降约 55%），`dto` 4–29ms，`render` 11–16ms，`agg` 0。四段之外仍有 **约 210–230ms 固定缺口**（热样本 `net=0` 时同样存在，故非网络；疑为 25k 点下的帧/装配开销，未单独埋点取证）。**结论：仍 > 300ms，不写「通过」**，`layerEnabled` 维持 false。 | 
| D4 复测环境与清理（2026-12-03） | 探针与逐条样本日志已移除；profile 明文放行已回退；桩进程已停、`adb reverse` 已清空；已卸载 profile 包并装回 release 正式包（pid 正常、无 FATAL）。 |
| 遗留 L-I6-1 | **图层切换 P95 未达 300ms**：优化后复测 394ms / 372ms。网络段已从 334ms 降到 85–200ms，但四段之外仍有 **约 210–230ms 固定缺口**（热样本 `net=0` 时同样存在）。下一步需在「点击 → 发起请求」与「数据到达 → 帧结束」两处补埋点定位；在定位前不调阈值、不改测试口径 |
| 遗留 L-I6-2 | **5 万点场景帧时间不达标**：关闭态帧 P95 138ms、开启态 159ms，超 16ms 占比 95%+。属渲染/聚合口径（非动效引入），需另行评估服务端预聚合或 Pin 简化；I6 范围内不做 |
| 遗留 L-I6-3 | **中间帧未真机取证**：进场分批、选中回弹的动态过程由 `marker_layer_motion_test.dart` 6 条单测覆盖，静态截图无法取证，**不计真机通过** |
| 遗留 L-I6-4 | **态验收与读屏口径未闭环**：`state-check` 只覆盖库模板（8/12，4 项为截图基线不一致，不覆盖 I6 页面）；`a11y-audit` 仅对评审 HTML 成立（critical 0 / serious 0 / advisory 1：200% 字号横向溢出 15px），Flutter 未桥接，真机读屏仍「未运行」 |
| 结论 | D4 **部分通过（2026-12-03 用户裁定按现状关闭 I6）**：U-11 选中态、U-12 图层过渡、U-13 进场已编码并真机取证；动效开启态性能未过阈值，按 D1 定稿保持 `AppMotion.layerEnabled=false`（回滚边界即开关）。性能、帧时间、中间帧与态验收四项缺口按 L-I6-1~4 登记，**明确不写「P95 通过」** |

### I7 · 我的与详情收口 + 回归基线

| 项 | 内容 |
| --- | --- |
| 可见变化 | 「我的」头部成卡片、退出按钮语义弱化；详情信息分区与发布者卡更清晰 |
| 对应条目 | U-21 局部（我的页头部 / 退出按钮 / 详情分区 / 发布者卡） |
| 设计稿 | 我的 3 态（已登录 / 未登录 / 有在架）、详情 3 态（有图 / 无图 / 长文） |
| 评审门禁 | J13 强调色预算（整宽高饱和红退出按钮改语义弱化）；J14 一屏一个响亮时刻；J16 通用信息不占差异位 |
| 编码范围 | `profile_screen.dart`、`detail_screen.dart` 版式层；不动业务字段 |
| 交付判据 | 与全部迭代的视觉语言一致；建立核心屏 golden 基线；输出 **G1～G6 达标 / 不达标二分结论**，「未验证」视同未达标；不输出「并列大厂」类结论 |
| 回滚边界 | 页面级回退 |
| 依赖 | I0–I6 已交付（共用方向、Token、卡片、图标、插画、动效） |
| D1 设计稿（2026-12-03） | [I7-我的与详情-2026-12-03.html](file:///d:/developer/code/aicoding/s2s/docs/design/i7/I7-我的与详情-2026-12-03.html)：6 帧（我的已登录 / 有在架 / 未登录；详情有图 / 无图 / 长文）+ 规格板；`gates.config.json` 已登记 |
| D1 门禁（2026-12-03） | `check` **15/15 全绿**（J32 债 **46/196**，与 I6 持平）；`a11y-audit --pages` **critical 0 / serious 0 / advisory 0**（对比度 115、点击区 0、字号越界 0），报告 [a11y-audit-I7.json](file:///d:/developer/code/aicoding/s2s/docs/design/i7/a11y-audit-I7.json) |
| D3 编码（2026-12-03） | `profile_screen.dart`：头部与入口组改为 16 圆角卡片（`AppElevation.card`），退出由整宽红底改 **44 高文字按钮**；`detail_screen.dart`：`_Section` 改左右 16 / 上 12 卡片，信息区加分隔线，发布者卡加「发布者」标题。**不动业务字段** |
| D4 验证（2026-12-03） | `dart analyze` 改动文件 **0 issue**；`flutter test` **1250 通过 / 13 跳过 / 0 失败**（较 I6 +4，为新增 golden）；`scan-dart` **161 处**，改动文件**未新增命中**（profile/detail 既有 6 处均为原行，仅行号位移） |
| D4 Golden（2026-12-03） | 新增 [core_screens_golden_test.dart](file:///d:/developer/code/aicoding/s2s/test/golden/core_screens_golden_test.dart) 与四态基线（我的已登录 / 未登录、详情无图 / 长文），合成数据、无真实昵称头像；为结构基线（测试字体），**不替代实机几何核验** |
| G1～G6 二分结论（2026-12-03） | **G1 不达标**（未验证：真实库封面率未测）；**G2 达标**（卡片阴影走 `AppElevation.card`；6 档动效已实现，`page` / `press` 默认可见）；**G3 达标**（列表价格 `h1` 22 ÷ 元信息 `caption` 11 = **2.0** ≥1.5）；**G4 不达标**（未验证：20 人六维盲评未做）；**G5 不达标**（未验证：列表 / 详情 / 发布首屏非文字面积未测）；**G6 不达标**（未验证：封面率 / 有效供给密度 / 零结果率未测）。「未验证」按未达标处理，不写「并列大厂」 |
| D4 真机取证（2026-12-03） | release 正式签名包 / `s8t4wgsww479inif`（Xiaomi 21091116C，1080×2400）。目录 [d4](file:///d:/developer/code/aicoding/s2s/docs/design/i7/d4)：我的·已登录 [13](file:///d:/developer/code/aicoding/s2s/docs/design/i7/d4/13-profile-logged-in.png)、我的·有在架+1 未读 [15](file:///d:/developer/code/aicoding/s2s/docs/design/i7/d4/15-profile-active-posts.png)、详情·有图（真机缓存真实帖）[30](file:///d:/developer/code/aicoding/s2s/docs/design/i7/d4/30-detail-fav-1.png)、详情·无图 [40](file:///d:/developer/code/aicoding/s2s/docs/design/i7/d4/40-detail-no-media.png)、详情·长文 [41](file:///d:/developer/code/aicoding/s2s/docs/design/i7/d4/41-detail-long-text-top.png) / [42](file:///d:/developer/code/aicoding/s2s/docs/design/i7/d4/42-detail-long-text-bottom.png)、退出二次确认 [50](file:///d:/developer/code/aicoding/s2s/docs/design/i7/d4/50-signout-confirm.png) |
| D4 差异与修复（2026-12-03） | 真机发现「通知中心 · 1 未读 / 信任与认证 · 去完善」未用设计稿 ② 要求的提醒色 → `_EntryRow` 增加 `emphasize`（`AppColors.accent` + w600，仅未读 / 去完善），golden 已更新并重截 15；复跑 `flutter test` **1250 / 13 跳过 / 0 失败**、`scan-dart` **161** 持平 |
| D4 口径冲突（2026-12-03） | 设计稿 ③「我的 · 未登录」在现口径下不可达：`HomeShell._selectBranch` 对「我的」强制先登录（既有产品口径），未登录点「我的」直接进登录页，`_SignedOutHeader` 只在会话切换瞬间可见。**以既有口径为准，不改代码**；证据 [16-signed-out-login-gate.png](file:///d:/developer/code/aicoding/s2s/docs/design/i7/d4/16-signed-out-login-gate.png) |
| D4 环境与清理（2026-12-03） | 生产 API 当前仅 `/actuator/health` 可用、其余接口 404，真实「我的」数据来自本地缓存；无图 / 长文与「3 在架 / 1 未读」计数用临时桩 [i7_detail_stub.py](file:///d:/developer/code/aicoding/s2s/.tmp/i7_detail_stub.py)（127.0.0.1:8099 + `adb reverse` + `S2S_IS_RELEASE=false` 允许本地 http；同签名 `install -r` 保留登录态）。取证后桩已停、`adb reverse` 已移除，正式包（production baseUrl）已重装并启动 [60](file:///d:/developer/code/aicoding/s2s/docs/design/i7/d4/60-formal-package-restored.png)；**退出登录已执行**，设备停在未登录态 |
| D4 读屏（2026-12-03） | TalkBack 已安装且可经 `settings` 启用（`accessibility_enabled=1`、服务在列，验证后已关闭）；**语音逐屏走查未运行**（无法采集语音输出）。语义树佐证 [a11y-profile-semantics.xml](file:///d:/developer/code/aicoding/s2s/docs/design/i7/d4/a11y-profile-semantics.xml)：我的页 12 个节点均有文本/描述 |
| 遗留 L-I7-1（更新 2026-12-03） | 真机视觉走查 **5/6 帧完成**（「我的 · 未登录」改为登录页拦截取证）；读屏服务可启用但**语音朗读未运行**，不写「读屏通过」；G1 / G4 / G5 / G6 四项数据缺口仍在 |
| 遗留 L-I7-2 | **四项数据缺口**：G1 封面率、G4 盲评、G5 面积实测、G6 三项内容指标均未取证；在补齐前 G1 / G4 / G5 / G6 保持不达标 |

---

## 5. 迭代总览

| 迭代 | 泳道 | 可见变化一句话 | 条目 | 外部依赖 |
| --- | --- | --- | --- | --- |
| I0 | 基座 | 定方向、基线、竞品采样 | U-19 | 脱敏数据集 / 竞品采样 |
| I1 | 图形 | 图标变成我们自己的 | U-25（新）+ U-22 前置 | 无 |
| I1b | 图形 | 三级叶子图标也统一 | U-25 续 | I1 |
| I2a | 基座 | 字阶、字体、光影整体升一档 | U-20 + U-01 | I0 |
| I2 | 结构 | 卡片像卡片，首屏不跳 | U-01 / U-06 / U-09 / U-10 | I2a |
| I3 | 结构 | 列表真的有图 | U-00 / U-05 / U-23 | 后端 U-00 |
| I4 | 反馈 | 点下去有反应 | U-03 / U-04 / U-09 / U-12 / U-13 | Token 生成链（I2a） |
| I5 | 图形 | 空态与图例有画面 | U-08 / U-15 / U-22 / U-26（新） | I1 资产通道 + I0 面积预演 |
| I6 | 反馈 | 地图会说话 | U-11 / U-12 / U-13 | I4 + 压测 |
| I7 | 结构 | 收口与回归 | U-21 局部 | I0–I6 |

---

## 6. 开工前置（不占迭代编号）

| # | 前置 | 为什么必须在前 |
| --- | --- | --- |
| P1 | Phase 0 基线包：当前构建六维盲评 + 竞品实机采样（**3/3 已完成**）+ 脱敏数据集 | G4「未验证」视同未达标；采样已齐，仍缺当前构建盲评读数与脱敏数据集 |
| P2 | 资产接入机制**已定：`flutter_svg` + `assets/`**（2026-11-27） | 图标 MCP 产物与 84 张插画均为 SVG；迁移完成前同一表面不得混用两套画法 |
| P3 | 封面率 / 有效供给密度 / 零结果率三项基线 | I3 的 G1 门槛依据 |
| P4 | 逐迭代分片授权确认 | 承接设计稿优先计划的「设计批准 ≠ 实施授权」；本方案以 I 级评审通过作为该片授权 |
| P5 | 修好 `gates.config.json` 的 `pages`（**已完成 2026-11-27**） | 原指向不存在的 `screens/home/index.html`；已改指评审 HTML，`check` 恢复可跑 |
| P6 | 探测 `icon_*` MCP（**已完成 2026-11-27：可用**） | `mcp_antling-icon` 六件套齐备，I1 / I1b 可走强制链路 |
| P7 | 验证 Token 生成链（**可跑，存在 1 + 4 项既有红**） | I2a 前须先分诊这 5 项，不得带着红基线锁 Token |
| P8 | D0 基线记录（**已落档**） | 见 [D0 基线记录](file:///d:/developer/code/aicoding/s2s/docs/progress/2026-11-27-UIUX迭代D0基线.md) |

> **执行状态（2026-11-28）**：P2 / P5 / P6 / P7 / P8 已完成；竞品采样 3/3 已补齐；**I0 输入已齐**——数据集冻结为 `demo-2026-11-28-b`（32 帖 + 6 边界，见 [说明](file:///d:/developer/code/aicoding/s2s/docs/design/i0/dataset/README.md)），Q8 盲评口径已预登记（20 人标准版，见 [预登记](file:///d:/developer/code/aicoding/s2s/docs/design/i0/I0-预登记-2026-11-28.md)）。
>
> **I0 进展（2026-11-28）**：D1 出稿完成（`candidate-1` 高密度 / `candidate-2` 图感，5 屏同数据同视口）；素材走真机截图裁切（文生图接口实测返回固定回退图、58/闲鱼 HTTP 爬取被风控网关拦截）；`check` **15/15 全绿**；逐帧 `visual audit` 10 份已出，客观分均值 c1 **3.02** / c2 **3.30**，对比度失败归零。**G5 面积预演已完成**：首屏非文字视觉块 c1 4.1% / c2 22.9%（阈值 8%），两稿**无图态均不达标**；**备选版式已选定 A（主色浅底头图）**，样张实测 39.2%，已纳入 `check` 且 15 条全 ✓，见 [G5 面积预演](file:///d:/developer/code/aicoding/s2s/docs/design/i0/G5-面积预演-2026-11-28.md)。**I0 已关闭（2026-11-28，覆盖式定稿）**：方向 = 候选一（高密度 / 小缩略图 / 结构化）；用户裁定覆盖 20 人盲评，盲评材料归档可补做。已披露代价（客观分 3.02 vs 3.30、首屏 4.1% vs 22.9%）与补偿项 C-1～C-4 见 [I0 定稿记录](file:///d:/developer/code/aicoding/s2s/docs/design/i0/I0-定稿-2026-11-28.md)；其中 C-1/C-2 已写进 I2 交付判据。**下一步：I1 分类图标体系设计稿**。
>
> **I2a 进展（2026-11-28）**：D2 签字通过（库七档），**D3 已闭环**——字阶七档 + 光影两档在真源 / Dart / 规范 / PRD / 探针五处一致；`probe-token-vars` **127/1**（余项为 D-01 既有债），`probe-layout-offline` **306/5**（4 项既有债 + 3 项文字按钮横向豁免）。**D4 部分通过**：地图 / 列表空态 / 发布 / 消息 / 登录页无溢出、层级正确；当前城市供给为 0，卡片与详情价格待补验。详见 [评审记录](file:///d:/developer/code/aicoding/s2s/docs/design/i2a/I2a-评审记录-2026-11-28.md)。
>
> **I1 / I1b 进展（2026-11-29）**：方向**已定稿**——Phosphor fill 字形 + 高德式单色圆盘（变更依据见 I1 变更记录）。交付：一级 5 + 二级 25 [方案页](file:///d:/developer/code/aicoding/s2s/docs/design/i1/I1-图标方案-2026-11-29.html)、叶子 122 全量 [验收页](file:///d:/developer/code/aicoding/s2s/docs/design/i1/I1b-叶子图标验收-2026-11-29.html)；`check` **15/15 全绿**（J32 债 39/196 未升）。叶子 122/122 已映射且 122/122 有字形；其中 23 枚标了复用/表意提示（房屋 bed 族、车辆 car-simple、50402 按摩），待真机选择器复看后逐条决定是否替换。**未动 `lib/` 代码**；下一步按 I1 交付判据做资产接入（`flutter_svg`）与 5 处贴合。
>
> **I2 进展（2026-11-29）**：D1 出稿——[I2 卡片与首屏设计稿](file:///d:/developer/code/aicoding/s2s/docs/design/i2/I2-卡片与首屏-2026-11-29.html)，6 帧（混排 / 无图 / 极端比例 / 断网 / 骨架 3 卡 / 按压帧）+ 规格板（图位 358×201 16:9、卡内五槽位、G5 43.7%、偏差 D-1～D-5），`check` **15/15**；**D2 已签字**（接受 D-1 / D-5：J38 只允许 1:1 / 4:3 / 16:9，列表通栏取 16:9）。**D3 已落地**：`list_screen.dart` 的 `_ListingCard` 改为「图位 + 44 圆形徽标 + 定高五槽位」，新增首屏骨架 3 卡、刷新失败保留旧列表的可点重试条、整卡按压覆盖；`export-dart-tokens.js` 增出 `AppElevation`（card / float，来自 code.js `ELEVATION`，annotation-only）并由脚本重生成 `lib/design_tokens.dart`（非手改）。**D4 门禁**：`flutter analyze` 0 issue、`flutter test` **1222 通过 / 13 跳过 / 0 失败**、`scan-dart` **161（与基线持平，list_screen 0 命中）**、`probe-token-vars` **127/1**（余项仍为 D-01 既有债）。**待办**：真机截图与 D1 逐屏比对后收口；I3 图位规格已冻结（358×201 / 角标贴 8px / 中心 60% 安全区 / 有图面积 43.7%，距 V7 上限 45% 仅 1.3pp）。

---

## 7. 本轮明确不做

- 首页彩色服务入口行（**2026-11-29 改判：做**，按高德结构；见 I1 变更记录。C1 判据看不见 CSS 圆盘，需人工判定）。
- 双列图片流（Q6 未决策）。
- 暗色模式（三家均有，但不在本轮差距项内）。
- 信誉分 / 等级 / 勋章、运营 Banner、假热度、假封面。
- 新增品类、新增品类色相、中文字体包。
- 不为三级叶子自由创作图标；叶子一律按「二级母题 + 1 个差异元素」派生（见 I1b）。
- 不出「并列 / 追平大厂」结论文本；只输出 G1～G6 二分结论。
- 不下调 G5 的 8% 门槛或 G1 的封面率门槛；达不到时换版式或记为未达标。

---

## 8. 回填与变更

- 交付后回填 [《说明文档》](file:///d:/developer/code/aicoding/s2s/说明文档.md) §3 与[原优化方案](file:///d:/developer/code/aicoding/s2s/docs/plans/2026-11-16-UIUX整体优化方案.md) 对应 U 条目。
- 新增条目 U-25（分类图标体系）、U-26（彩色锚点 B 方案）需并入原方案 W4 后再开工，避免编号出现第二套。
- 任一迭代范围变更，必须先改本文件与设计稿，再动代码。
- 版本记录：v1.1（2026-11-27）新增 I0 方向定稿与 I2a 视觉基座；P1 扩为基线包（含竞品采样 3/3）；G5 面积预演并入 I0；删除「并列大厂」类结论表述。
