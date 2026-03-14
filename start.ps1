# OpenClaw 启动脚本 (Windows)
param(
    [switch]$Logs,
    [switch]$Stop,
    [switch]$Status,
    [switch]$Help
)

$ErrorActionPreference = "Continue"
$WorkDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $WorkDir

function Write-Info    { Write-Host "[INFO] $args" -ForegroundColor Cyan }
function Write-Ok      { Write-Host " [OK] $args" -ForegroundColor Green }
function Write-Warning { Write-Host "[WARN] $args" -ForegroundColor Yellow }
function Write-Err     { Write-Host " [ERR] $args" -ForegroundColor Red }

function Show-Banner {
    Write-Host ""
    Write-Host "  ╔═══════════════════════════════════════╗" -ForegroundColor Blue
    Write-Host "  ║     OpenClaw AI Assistant             ║" -ForegroundColor Blue
    Write-Host "  ║     Powered by CLIProxyAPI            ║" -ForegroundColor Blue
    Write-Host "  ╚═══════════════════════════════════════╝" -ForegroundColor Blue
    Write-Host ""
}

# 读取 .env 文件中的变量
function Load-Env {
    $envFile = Join-Path $WorkDir ".env"
    if (Test-Path $envFile) {
        Get-Content $envFile | ForEach-Object {
            if ($_ -match '^\s*([^#\s][^=]*)=(.*)$') {
                $name  = $matches[1].Trim()
                $value = $matches[2].Trim()
                [System.Environment]::SetEnvironmentVariable($name, $value, "Process")
            }
        }
    }
}

# 首次运行检查：确保 .env 存在
function Ensure-Env {
    $envFile    = Join-Path $WorkDir ".env"
    $exampleFile = Join-Path $WorkDir ".env.example"
    if (-not (Test-Path $envFile)) {
        if (Test-Path $exampleFile) {
            Copy-Item $exampleFile $envFile
            Write-Warning "未找到 .env，已从 .env.example 自动创建"
            Write-Warning "请编辑 $envFile 填入你的 API Key 和访问令牌，然后重新运行"
            Write-Host ""
            Write-Host "  快速编辑: notepad $envFile" -ForegroundColor Yellow
            Write-Host ""
            exit 1
        } else {
            Write-Err "未找到 .env.example，请检查文件完整性"
            exit 1
        }
    }
    # 检查是否还是默认值
    $content = Get-Content $envFile -Raw
    if ($content -match "change-me-to-a-random-token" -or $content -match "sk-your-api-key-here") {
        Write-Warning ".env 中仍有未修改的占位符，请先编辑配置文件："
        Write-Host "  notepad $envFile" -ForegroundColor Yellow
        Write-Host ""
        $continue = Read-Host "  是否仍要继续启动? (y/N)"
        if ($continue -ne "y" -and $continue -ne "Y") { exit 1 }
    }
}

# 确保 Docker 网络存在
function Ensure-Network {
    $netExists = & docker network ls --filter "name=openclaw-net" --format "{{.Name}}" 2>&1
    if ($netExists -notmatch "openclaw-net") {
        Write-Info "创建 Docker 网络 openclaw-net..."
        & docker network create openclaw-net 2>&1 | Out-Null
        Write-Ok "网络已创建"
    }
}

# 确保目录结构存在
function Ensure-Dirs {
    @("config", "config\cron", "workspace", "data", "skills") | ForEach-Object {
        $dir = Join-Path $WorkDir $_
        if (-not (Test-Path $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Write-Info "创建目录: $_"
        }
    }
    # cron/jobs.json 初始化
    $jobsFile = Join-Path $WorkDir "config\cron\jobs.json"
    if (-not (Test-Path $jobsFile)) {
        '{"version":1,"jobs":[]}' | Set-Content $jobsFile -Encoding UTF8
        Write-Info "初始化 cron/jobs.json"
    }
}

function Get-LocalIP {
    $ip = (Get-NetIPConfiguration | Where-Object {
        $_.IPv4DefaultGateway -ne $null -and $_.IPv4Address -ne $null
    } | Select-Object -First 1).IPv4Address.IPAddress
    if (-not $ip) {
        $ip = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object {
            $_.InterfaceAlias -notmatch "Loopback" -and $_.IPAddress -notmatch "^169"
        } | Select-Object -First 1).IPAddress
    }
    return $ip
}

function Show-Access {
    $token = $env:OPENCLAW_GATEWAY_TOKEN
    if (-not $token) { $token = "openclaw-secret-token" }
    $ip = Get-LocalIP
    Write-Info "========== 访问地址 =========="
    Write-Host "  本机:   http://localhost:18789/?token=$token"
    if ($ip) {
        Write-Host "  局域网: http://${ip}:18789/?token=$token"
    }
    Write-Host ""
}

function Show-Help {
    Show-Banner
    Write-Host "用法: .\start.ps1 [选项]"
    Write-Host ""
    Write-Host "  (无参数)    启动 OpenClaw"
    Write-Host "  -Logs       查看实时日志"
    Write-Host "  -Stop       停止服务"
    Write-Host "  -Status     查看状态"
    Write-Host "  -Help       显示帮助"
    Write-Host ""
    Write-Host "首次使用:"
    Write-Host "  1. copy .env.example .env"
    Write-Host "  2. 编辑 .env，填入 API Key 和访问令牌"
    Write-Host "  3. .\start.ps1"
    Write-Host ""
}

function Show-Status {
    Show-Banner
    Load-Env
    Write-Info "服务状态:"
    & docker compose ps 2>&1 | ForEach-Object { Write-Host "  $_" }
    Write-Host ""
    Show-Access
}

function Stop-Service {
    Show-Banner
    Write-Info "停止 OpenClaw..."
    & docker compose down 2>&1 | ForEach-Object { Write-Host $_ }
    Write-Ok "已停止"
}

function Show-Logs {
    & docker compose logs -f --tail=100
}

function Start-Service {
    Show-Banner
    Ensure-Env
    Load-Env
    Ensure-Network
    Ensure-Dirs

    Write-Info "时间: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
    Write-Host ""

    Write-Info "启动 OpenClaw..."
    & docker compose up -d --build 2>&1 | ForEach-Object { Write-Host $_ }
    Write-Host ""

    Start-Sleep -Seconds 3

    Write-Info "========== 服务状态 =========="
    & docker compose ps 2>&1 | ForEach-Object { Write-Host "  $_" }
    Write-Host ""

    Show-Access

    Write-Info "========== 常用命令 =========="
    Write-Host "  .\start.ps1 -Logs     查看日志"
    Write-Host "  .\start.ps1 -Status   查看状态"
    Write-Host "  .\start.ps1 -Stop     停止服务"
    Write-Host ""
    Write-Host "  容器内执行:"
    Write-Host "    docker exec -it openclaw bash"
    Write-Host ""
}

# ── 入口 ─────────────────────────────────────────────────────
if     ($Help)   { Show-Help }
elseif ($Logs)   { Show-Logs }
elseif ($Stop)   { Stop-Service }
elseif ($Status) { Show-Status }
else             { Start-Service }
