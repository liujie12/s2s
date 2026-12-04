<#
.SYNOPSIS
    在干净的 MySQL 8 容器中重放全部 Flyway 迁移，并校验最新版本与 V41 结构。

.DESCRIPTION
    适用场景：本机改动迁移脚本后，验证「空库能否从 V1 一路迁到最新」以及重复执行是否稳定。
    执行步骤：
      1. 启动临时 MySQL 8 容器（随机名、自动选空闲端口）；
      2. 用项目依赖里的 Flyway 对空库执行 src/main/resources/db/migration；
      3. 断言迁移历史、最终版本、V41 的 media_id / type 枚举 / 图片额度索引；
      4. 再次 migrate 断言 0 个待执行（校验和稳定）；
      5. 默认删除容器，失败时先打印容器日志再清理。

    依赖：Docker（原生或 WSL 内）、JDK、Maven。Windows 无原生 docker 时自动走 WSL。

.PARAMETER MysqlImage
    MySQL 镜像，默认 mysql:8.0。

.PARAMETER Port
    起始映射端口，默认 3307；被占用时自动向后找空闲端口。

.PARAMETER WslDistro
    使用 WSL 内 docker 时的发行版名称，默认 Ubuntu-22.04；原生 docker 环境忽略。

.PARAMETER KeepContainer
    保留容器与数据，便于人工排查（容器名会打印在日志中）。

.EXAMPLE
    powershell -File scripts/verify-migration-replay.ps1

.EXAMPLE
    powershell -File scripts/verify-migration-replay.ps1 -MysqlImage mysql:8.4 -KeepContainer
#>
param(
    [string]$MysqlImage = 'mysql:8.0',
    [int]$Port = 3307,
    [string]$WslDistro = 'Ubuntu-22.04',
    [switch]$KeepContainer
)

# 原生命令的 stderr 在 Stop 模式下会被当作终止错误；这里统一用退出码判断，
# 避免 docker/mysqladmin 的正常告警（如容器不存在）中断流程。
$ErrorActionPreference = 'Continue'

# 仓库根目录（本脚本位于 scripts/ 下）
$RepoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$MigrationDir = Join-Path $RepoRoot 'src/main/resources/db/migration'
$WorkDir = Join-Path $RepoRoot 'target/verify-migration-replay'
$Database = 's2s_replay'
$RootPassword = 'root'
$ContainerName = "s2s-migration-replay-$PID"

$script:UseWsl = $false
$script:ContainerStarted = $false

<#
.SYNOPSIS
    调用 docker CLI（自动选择原生或 WSL 通道）。
.PARAMETER CliArgs
    传给 docker 的参数数组。
#>
function Invoke-DockerCli {
    param([string[]]$CliArgs)
    if ($script:UseWsl) {
        & wsl -d $WslDistro -- docker @CliArgs
    } else {
        & docker @CliArgs
    }
}

<#
.SYNOPSIS
    检测 docker 可用性，决定走原生还是 WSL。
#>
function Resolve-DockerMode {
    if (Get-Command docker -ErrorAction SilentlyContinue) {
        $script:UseWsl = $false
    } elseif (Get-Command wsl -ErrorAction SilentlyContinue) {
        $script:UseWsl = $true
    } else {
        throw '未找到 docker，也未找到 WSL；请先安装 Docker 或启用 WSL。'
    }

    $version = Invoke-DockerCli -CliArgs @('version', '--format', '{{.Server.Version}}') 2>&1
    if ($LASTEXITCODE -ne 0) {
        $mode = '原生'
        if ($script:UseWsl) {
            $mode = "WSL($WslDistro)"
        }
        throw "docker 不可用（$mode）：$version"
    }
    $mode = '原生'
    if ($script:UseWsl) {
        $mode = 'WSL'
    }
    Write-Host "[verify] docker $version（$mode）"
}

<#
.SYNOPSIS
    判断本机端口是否已被监听。
.PARAMETER TargetPort
    待检测端口。
#>
function Test-PortOpen {
    param([int]$TargetPort)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $client.Connect('127.0.0.1', $TargetPort)
        return $true
    } catch {
        return $false
    } finally {
        $client.Dispose()
    }
}

<#
.SYNOPSIS
    从起始端口向后找空闲端口。
.PARAMETER StartPort
    起始端口。
#>
function Get-FreePort {
    param([int]$StartPort)
    for ($candidate = $StartPort; $candidate -lt ($StartPort + 20); $candidate++) {
        if (-not (Test-PortOpen -TargetPort $candidate)) {
            return $candidate
        }
    }
    throw "从 $StartPort 起连续 20 个端口均被占用，请用 -Port 指定。"
}

<#
.SYNOPSIS
    读取迁移目录中的最大版本号。
.PARAMETER Directory
    迁移目录。
#>
function Get-LatestMigrationVersion {
    param([string]$Directory)
    $versions = Get-ChildItem -Path $Directory -Filter 'V*__*.sql' | ForEach-Object {
        if ($_.Name -match '^V(\d+)__') {
            [int]$Matches[1]
        }
    }
    if (-not $versions) {
        throw "目录中没有迁移脚本：$Directory"
    }
    return ($versions | Measure-Object -Maximum).Maximum
}

<#
.SYNOPSIS
    生成并编译 Flyway 重放程序。
.PARAMETER ClasspathFile
    Maven 输出的依赖 classpath 文件。
#>
function Build-ReplayHarness {
    param([string]$ClasspathFile)
    New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
    $javaFile = Join-Path $WorkDir 'MigrationReplay.java'

    $source = @'
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.Statement;

import org.flywaydb.core.Flyway;
import org.flywaydb.core.api.output.MigrateResult;

/**
 * 迁移重放验证程序（由 scripts/verify-migration-replay.ps1 生成，位于 target/ 下）。
 */
public final class MigrationReplay {

    /**
     * 入口：执行迁移并核验版本与 V41 结构。
     *
     * @param args [0] JDBC URL、[1] Flyway location、[2] 期望最终版本、
     *             [3] 用户名、[4] 口令
     * @throws Exception 迁移失败或断言失败
     */
    public static void main(String[] args) throws Exception {
        String url = args[0];
        String location = args[1];
        int expectedVersion = Integer.parseInt(args[2]);
        String user = args[3];
        String password = args[4];

        MigrateResult first = Flyway.configure()
                .dataSource(url, user, password)
                .locations(location)
                .cleanDisabled(true)
                .load()
                .migrate();
        System.out.println("MIGRATIONS_EXECUTED=" + first.migrationsExecuted);

        try (Connection connection = DriverManager.getConnection(url, user, password)) {
            checkHistory(connection, expectedVersion);
            checkLatestVersion(connection, expectedVersion);
            if (expectedVersion >= 41) {
                checkV41(connection);
            }
        }

        MigrateResult second = Flyway.configure()
                .dataSource(url, user, password)
                .locations(location)
                .cleanDisabled(true)
                .load()
                .migrate();
        System.out.println("SECOND_RUN_EXECUTED=" + second.migrationsExecuted);
        if (second.migrationsExecuted != 0) {
            throw new IllegalStateException("第二次 migrate 仍有待执行脚本，校验和不稳定");
        }
        System.out.println("REPLAY_RESULT=PASS");
    }

    /**
     * 断言期望版本的迁移历史成功。
     *
     * @param connection JDBC 连接
     * @param version    期望版本
     * @throws Exception 查询失败或断言失败
     */
    private static void checkHistory(Connection connection, int version) throws Exception {
        try (PreparedStatement statement = connection.prepareStatement(
                "SELECT success FROM flyway_schema_history WHERE version = ?")) {
            statement.setString(1, String.valueOf(version));
            try (ResultSet rows = statement.executeQuery()) {
                if (!rows.next()) {
                    throw new IllegalStateException("迁移历史缺少版本 " + version);
                }
                boolean success = rows.getBoolean(1);
                System.out.println("VERSION_" + version + "_SUCCESS=" + success);
                if (!success) {
                    throw new IllegalStateException("版本 " + version + " 迁移失败");
                }
            }
        }
    }

    /**
     * 断言迁移历史中的最大成功版本等于目录最大版本。
     *
     * @param connection JDBC 连接
     * @param expected   期望版本
     * @throws Exception 查询失败或断言失败
     */
    private static void checkLatestVersion(Connection connection, int expected) throws Exception {
        try (Statement statement = connection.createStatement();
                ResultSet rows = statement.executeQuery(
                        "SELECT MAX(CAST(version AS UNSIGNED)) FROM flyway_schema_history "
                                + "WHERE success = 1")) {
            if (!rows.next()) {
                throw new IllegalStateException("迁移历史为空");
            }
            int latest = rows.getInt(1);
            System.out.println("LATEST_VERSION=" + latest);
            if (latest != expected) {
                throw new IllegalStateException("最新版本 " + latest + " != 期望 " + expected);
            }
        }
    }

    /**
     * 校验 V41：media_id 列、type 枚举与图片额度索引顺序。
     *
     * @param connection JDBC 连接
     * @throws Exception 查询失败或断言失败
     */
    private static void checkV41(Connection connection) throws Exception {
        String catalog = connection.getCatalog();
        boolean media = false;
        boolean type = false;
        try (PreparedStatement statement = connection.prepareStatement(
                "SELECT COLUMN_NAME, COLUMN_TYPE, IS_NULLABLE FROM information_schema.COLUMNS "
                        + "WHERE TABLE_SCHEMA = ? AND TABLE_NAME = 'message' "
                        + "AND COLUMN_NAME IN ('media_id', 'type')")) {
            statement.setString(1, catalog);
            try (ResultSet rows = statement.executeQuery()) {
                while (rows.next()) {
                    String name = rows.getString("COLUMN_NAME");
                    String columnType = rows.getString("COLUMN_TYPE");
                    if ("media_id".equals(name)) {
                        media = "bigint".equalsIgnoreCase(columnType)
                                && "YES".equalsIgnoreCase(rows.getString("IS_NULLABLE"));
                        System.out.println("MEDIA_ID=" + columnType + ",NULLABLE="
                                + rows.getString("IS_NULLABLE"));
                    } else if ("type".equals(name)) {
                        type = columnType.contains("'image'") && columnType.contains("'location'");
                        System.out.println("TYPE_ENUM=" + columnType);
                    }
                }
            }
        }
        if (!media || !type) {
            throw new IllegalStateException("V41 的 media_id / type 校验失败");
        }

        StringBuilder columns = new StringBuilder();
        try (PreparedStatement statement = connection.prepareStatement(
                "SELECT COLUMN_NAME FROM information_schema.STATISTICS "
                        + "WHERE TABLE_SCHEMA = ? AND TABLE_NAME = 'message' "
                        + "AND INDEX_NAME = 'idx_message_image_quota' ORDER BY SEQ_IN_INDEX")) {
            statement.setString(1, catalog);
            try (ResultSet rows = statement.executeQuery()) {
                while (rows.next()) {
                    if (columns.length() > 0) {
                        columns.append(',');
                    }
                    columns.append(rows.getString(1));
                }
            }
        }
        System.out.println("IMAGE_QUOTA_INDEX=" + columns);
        if (!"conversation_id,sender_id,type,created_at".equals(columns.toString())) {
            throw new IllegalStateException("idx_message_image_quota 列顺序不符");
        }
    }
}
'@

    [System.IO.File]::WriteAllText(
        $javaFile,
        $source,
        (New-Object System.Text.UTF8Encoding($false))
    )

    # Maven 以 UTF-8 写 classpath；PowerShell 5 默认按 ANSI 读取会把中文用户名解码成乱码，
    # 导致 jar 路径失效（javac 报 package does not exist）。
    $classpath = (Get-Content -Path $ClasspathFile -Raw -Encoding UTF8).Trim()
    if (-not $classpath) {
        throw "依赖 classpath 为空：$ClasspathFile"
    }
    & javac -encoding UTF-8 -cp $classpath -d $WorkDir $javaFile
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[verify] classpath 前 160 字符：$($classpath.Substring(0, [Math]::Min(160, $classpath.Length)))"
        throw 'javac 编译重放程序失败。'
    }
    return $classpath
}

<#
.SYNOPSIS
    等待容器内 MySQL 就绪。
.PARAMETER Name
    容器名。
.PARAMETER Password
    root 口令。
#>
function Wait-MySqlReady {
    param([string]$Name, [string]$Password)
    for ($attempt = 1; $attempt -le 60; $attempt++) {
        Invoke-DockerCli -CliArgs @(
            'exec', $Name, 'mysqladmin', 'ping', '-uroot', "-p$Password", '--silent'
        ) *> $null
        if ($LASTEXITCODE -eq 0) {
            return
        }
        Start-Sleep -Seconds 2
    }
    throw '等待 MySQL 就绪超时（120s）。'
}

# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------
$exitCode = 0
try {
    Resolve-DockerMode
    $latestVersion = Get-LatestMigrationVersion -Directory $MigrationDir
    $port = Get-FreePort -StartPort $Port
    Write-Host "[verify] 迁移目录=$MigrationDir"
    Write-Host "[verify] 期望最终版本=V$latestVersion，端口=$port，容器=$ContainerName"

    Invoke-DockerCli -CliArgs @('rm', '-f', $ContainerName) *> $null
    Invoke-DockerCli -CliArgs @(
        'run', '-d', '--name', $ContainerName,
        '-e', "MYSQL_ROOT_PASSWORD=$RootPassword",
        '-e', "MYSQL_DATABASE=$Database",
        '-p', "${port}:3306",
        $MysqlImage
    ) *> $null
    if ($LASTEXITCODE -ne 0) {
        throw '启动 MySQL 容器失败。'
    }
    $script:ContainerStarted = $true
    Write-Host '[verify] 等待 MySQL 就绪…'
    Wait-MySqlReady -Name $ContainerName -Password $RootPassword
    Write-Host '[verify] MySQL 已就绪，开始 Flyway 重放。'

    $classpathFile = Join-Path $WorkDir 'classpath.txt'
    New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
    Push-Location $RepoRoot
    try {
        & mvn -B -q dependency:build-classpath "-Dmdep.outputFile=$classpathFile"
        if ($LASTEXITCODE -ne 0) {
            throw 'mvn dependency:build-classpath 失败。'
        }
    } finally {
        Pop-Location
    }

    $classpath = Build-ReplayHarness -ClasspathFile $classpathFile
    $location = 'filesystem:' + ($MigrationDir -replace '\\', '/')
    $jdbcUrl = "jdbc:mysql://127.0.0.1:${port}/${Database}"
    $jdbcUrl += '?useSSL=false&allowPublicKeyRetrieval=true'
    $jdbcUrl += '&serverTimezone=Asia/Shanghai&characterEncoding=utf8'

    & java -cp "$WorkDir;$classpath" MigrationReplay $jdbcUrl $location $latestVersion root $RootPassword
    if ($LASTEXITCODE -ne 0) {
        throw 'Flyway 重放或结构校验失败。'
    }
    Write-Host '[verify] PASS：空库重放与重复执行均通过。'
} catch {
    $exitCode = 1
    Write-Host "[verify] FAIL：$($_.Exception.Message)" -ForegroundColor Red
    if ($script:ContainerStarted) {
        Write-Host '[verify] 容器最后 50 行日志：' -ForegroundColor Yellow
        Invoke-DockerCli -CliArgs @('logs', '--tail', '50', $ContainerName) 2>&1 | Write-Host
    }
} finally {
    if ($script:ContainerStarted) {
        if ($KeepContainer) {
            Write-Host "[verify] 已保留容器 $ContainerName（端口 $port）。"
        } else {
            Invoke-DockerCli -CliArgs @('rm', '-f', $ContainerName) *> $null
            Write-Host '[verify] 已删除临时容器。'
        }
    }
}

exit $exitCode
