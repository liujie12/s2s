---
title: Flyway 迁移链验证：一次性 MySQL 8 容器 + 项目依赖重放，并避开 PowerShell 5 的编码与 stderr 两个坑
date: 2026-12-04
category: workflow-issues
module: dev-environment
problem_type: workflow_issue
component: database
severity: medium
applies_when:
  - "新增或修改 db/migration 下的 Flyway 迁移，需要证明空库能从 V1 一路迁到最新版本"
  - "本机没有 MySQL 服务，但 WSL 或 Docker 可用"
  - "需要在 Windows PowerShell 5 下调用 Maven/JDK 并以脚本固化验证"
  - "迁移包含 ENUM 扩展、新列或新索引，需要核对最终结构而不是只看 SQL 文本"
tags: [flyway, migration-verification, mysql8, docker, wsl2, powershell, utf8-bom, developer-experience]
---

# Flyway 迁移链验证：一次性 MySQL 8 容器 + 项目依赖重放，并避开 PowerShell 5 的编码与 stderr 两个坑

## Context

V41（`message` 表扩 `image`/`location` 枚举、新增 `media_id` 与图片额度索引）落盘后，只读 SQL 文本无法证明它能在真实 MySQL 8 上应用：`ALTER TABLE ... MODIFY ENUM`、`ADD COLUMN ... AFTER`、复合索引都可能因版本/语法/既有结构而失败。本机没有 MySQL 服务，也没有原生 Docker；只有 WSL 内的一套 Docker Engine。

一次性手工验证可行，但下次迁移又会重复踩坑，于是固化成 `scripts/verify-migration-replay.ps1`：自动起临时 MySQL 8、用项目自身 Flyway 重放全部迁移、断言结构与二次执行幂等，最后删除容器。

## Guidance

### 一、用「空库重放」验证，而不是审阅 DDL

脚本的核心不是执行 V41 一个文件，而是让 Flyway 对空库执行 `V1…V41` 全链：

- 空库能暴露「新迁移依赖前序迁移但顺序写错」的问题；
- 最终版本必须等于迁移目录中的最大版本号（脚本自动从 `V(\d+)__` 解析，不写死 41）；
- 对 V41 追加结构断言：`message.media_id` 为可空 `bigint`、`type` 枚举含 `image`/`location`、`idx_message_image_quota` 列顺序为 `conversation_id,sender_id,type,created_at`；
- **再执行一次 `migrate`**，断言 `migrationsExecuted == 0`，证明校验和稳定、不会每次启动重复执行。

不要用 MySQL 镜像的 `/docker-entrypoint-initdb.d` 直接挂载迁移目录：entrypoint 按文件名字典序执行，会得到 `V1, V10, V11, …, V2` 的错误顺序。Flyway 的数值排序才是迁移语义。

### 二、Flyway 用项目依赖，不引入新工具

仓库已有 `flyway-core` + `flyway-mysql`（`pom.xml`），脚本用 `mvn dependency:build-classpath` 生成 classpath，再编译并运行一个几十行的临时 Java 程序调用 `Flyway.configure().dataSource(...).locations("filesystem:...").migrate()`。这样验证的是「应用启动时实际会用的 Flyway 版本与 MySQL 方言」，而不是另装一套 CLI。

### 三、PowerShell 5 的两个隐蔽坑

**坑 1：脚本文件必须是 UTF-8 BOM。** PowerShell 5 读取无 BOM 的 `.ps1` 时按系统 ANSI 解码；中文注释的 UTF-8 字节会被解成乱码，其中可能包含引号/`@` 等字符，导致解析器在 Java here-string 中间报「Missing closing '}'」。同一个脚本在 PowerShell 7 或 Trae 终端里可能正常，但用 `powershell -File` 跑就崩。

**坑 2：`Get-Content` 默认按 ANSI 读 classpath。** Maven 以 UTF-8 写 `classpath.txt`，本机用户目录是 `C:\Users\刘杰\...`；默认读取会得到 `C:\Users\鍒樻澃\...`，`javac` 报 `package org.flywaydb.core does not exist`。修复是显式指定：

```powershell
$classpath = (Get-Content -Path $ClasspathFile -Raw -Encoding UTF8).Trim()
```

### 四、原生命令的 stderr 不要用 `Stop` 接

脚本初始设了 `$ErrorActionPreference = 'Stop'`。`docker rm -f` 删除一个不存在的容器会向 stderr 输出 `No such container`，PowerShell 把它当成终止错误，流程在真正开始前就退出。改为 `Continue`，所有关键步骤显式检查 `$LASTEXITCODE`；失败分支自己 `throw`，容器日志在 `finally` 前打印。

### 五、空表上的 EXPLAIN 不能证明索引被选中

空表/极小表下优化器可能选 `uk_conversation_seq` 而不是新索引。脚本保留普通 `EXPLAIN` 作为参考，但用 `FORCE INDEX (idx_message_image_quota)` 证明索引本身可解析、列顺序正确且能覆盖计数查询。

## Why This Matters

- **验证的是运行时行为**：Flyway 真实版本、真实 MySQL 8 方言、真实迁移顺序，比人工读 SQL 更接近上线路径。
- **可重复**：每次迁移只需一条命令；失败时打印容器日志并以非 0 退出，适合本地与 CI。
- **把环境坑固化成脚本注释**：BOM、UTF-8 classpath、stderr 这三个问题都只在特定终端组合下出现，不写下来下次必然重踩。

## When to Apply

- 新增 V<n> 迁移，尤其是 `ALTER TABLE`、ENUM 扩展、索引变更。
- 迁移目录同时存在工作区未提交的迁移（例如本地先写了 V40），需要验证真实顺序。
- 需要在 Windows + WSL Docker 环境跑数据库验证。

## Examples

一条命令跑完：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify-migration-replay.ps1
```

本次 V41 实测输出：

```text
MIGRATIONS_EXECUTED=41
VERSION_41_SUCCESS=true
LATEST_VERSION=41
MEDIA_ID=bigint,NULLABLE=YES
TYPE_ENUM=enum('text','apply','contact','image','location')
IMAGE_QUOTA_INDEX=conversation_id,sender_id,type,created_at
SECOND_RUN_EXECUTED=0
REPLAY_RESULT=PASS
```

脚本参数：`-MysqlImage mysql:8.4`、`-Port 3307`、`-WslDistro Ubuntu-22.04`、`-KeepContainer`（保留容器排查）。

## Related

- [V41 迁移](file:///d:/developer/code/aicoding/s2s/src/main/resources/db/migration/V41__message_media_and_location.sql)
- [验证脚本](file:///d:/developer/code/aicoding/s2s/scripts/verify-migration-replay.ps1)
- [已应用的 Flyway 迁移是不可变历史](file:///d:/developer/code/aicoding/s2s/docs/solutions/workflow-issues/applied-flyway-migration-is-immutable-historical-artifact.md)
- [WSL2 Docker 大层停滞（MTU）](file:///d:/developer/code/aicoding/s2s/docs/solutions/runtime-errors/docker-pull-large-layer-stall-mtu-wsl2.md)
