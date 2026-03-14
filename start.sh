#!/bin/bash
# OpenClaw 启动脚本 (Linux / macOS)

set -e
WORK_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$WORK_DIR"

# ── 颜色输出 ─────────────────────────────────────────────────
info()    { echo -e "\033[36m[INFO]\033[0m $*"; }
ok()      { echo -e "\033[32m [OK]\033[0m $*"; }
warn()    { echo -e "\033[33m[WARN]\033[0m $*"; }
err()     { echo -e "\033[31m [ERR]\033[0m $*"; }

banner() {
    echo ""
    echo -e "\033[34m  ╔═══════════════════════════════════════╗\033[0m"
    echo -e "\033[34m  ║     OpenClaw AI Assistant             ║\033[0m"
    echo -e "\033[34m  ║     Powered by CLIProxyAPI            ║\033[0m"
    echo -e "\033[34m  ╚═══════════════════════════════════════╝\033[0m"
    echo ""
}

# ── 读取 .env ─────────────────────────────────────────────────
load_env() {
    if [ -f "$WORK_DIR/.env" ]; then
        set -o allexport
        # shellcheck disable=SC1090
        source "$WORK_DIR/.env"
        set +o allexport
    fi
}

# ── 首次运行检查 ──────────────────────────────────────────────
ensure_env() {
    if [ ! -f "$WORK_DIR/.env" ]; then
        if [ -f "$WORK_DIR/.env.example" ]; then
            cp "$WORK_DIR/.env.example" "$WORK_DIR/.env"
            warn "未找到 .env，已从 .env.example 自动创建"
            warn "请编辑 $WORK_DIR/.env 填入你的 API Key 和访问令牌，然后重新运行"
            echo ""
            echo -e "  \033[33m快速编辑: nano $WORK_DIR/.env\033[0m"
            echo ""
            exit 1
        else
            err "未找到 .env.example，请检查文件完整性"
            exit 1
        fi
    fi
    # 检查是否还是默认占位符
    if grep -q "change-me-to-a-random-token\|sk-your-api-key-here" "$WORK_DIR/.env" 2>/dev/null; then
        warn ".env 中仍有未修改的占位符，请先编辑配置文件："
        echo -e "  \033[33mnano $WORK_DIR/.env\033[0m"
        echo ""
        printf "  是否仍要继续启动? (y/N) "
        read -r answer
        if [ "$answer" != "y" ] && [ "$answer" != "Y" ]; then
            exit 1
        fi
    fi
}

# ── 确保 Docker 网络存在 ──────────────────────────────────────
ensure_network() {
    if ! docker network ls --format "{{.Name}}" | grep -q "^openclaw-net$"; then
        info "创建 Docker 网络 openclaw-net..."
        docker network create openclaw-net >/dev/null
        ok "网络已创建"
    fi
}

# ── 确保目录结构存在 ──────────────────────────────────────────
ensure_dirs() {
    for dir in config config/cron workspace data skills; do
        if [ ! -d "$WORK_DIR/$dir" ]; then
            mkdir -p "$WORK_DIR/$dir"
            info "创建目录: $dir"
        fi
    done
    # cron/jobs.json 初始化
    local jobs_file="$WORK_DIR/config/cron/jobs.json"
    if [ ! -f "$jobs_file" ]; then
        echo '{"version":1,"jobs":[]}' > "$jobs_file"
        info "初始化 cron/jobs.json"
    fi
}

# ── 显示访问地址 ──────────────────────────────────────────────
show_access() {
    local token="${OPENCLAW_GATEWAY_TOKEN:-openclaw-secret-token}"
    # 获取本机局域网 IP
    local ip
    ip=$(ip route get 1.1.1.1 2>/dev/null | awk '{print $7; exit}') || \
    ip=$(hostname -I 2>/dev/null | awk '{print $1}') || \
    ip="<your-ip>"

    info "========== 访问地址 =========="
    echo "  本机:   http://localhost:18789/?token=${token}"
    echo "  局域网: http://${ip}:18789/?token=${token}"
    echo ""
}

# ── 帮助 ──────────────────────────────────────────────────────
show_help() {
    banner
    echo "用法: ./start.sh [命令]"
    echo ""
    echo "  (无参数)  启动 OpenClaw"
    echo "  logs      查看实时日志"
    echo "  stop      停止服务"
    echo "  status    查看状态"
    echo "  help      显示帮助"
    echo ""
    echo "首次使用:"
    echo "  1. cp .env.example .env"
    echo "  2. nano .env  # 填入 API Key 和访问令牌"
    echo "  3. ./start.sh"
    echo ""
}

# ── 状态 ──────────────────────────────────────────────────────
show_status() {
    banner
    load_env
    info "服务状态:"
    docker compose ps
    echo ""
    show_access
}

# ── 停止 ──────────────────────────────────────────────────────
stop_service() {
    banner
    info "停止 OpenClaw..."
    docker compose down
    ok "已停止"
}

# ── 日志 ──────────────────────────────────────────────────────
show_logs() {
    docker compose logs -f --tail=100
}

# ── 启动 ──────────────────────────────────────────────────────
start_service() {
    banner
    ensure_env
    load_env
    ensure_network
    ensure_dirs

    info "时间: $(date '+%Y-%m-%d %H:%M:%S')"
    echo ""

    info "启动 OpenClaw..."
    docker compose up -d --build
    echo ""

    sleep 3

    info "========== 服务状态 =========="
    docker compose ps
    echo ""

    show_access

    info "========== 常用命令 =========="
    echo "  ./start.sh logs    查看日志"
    echo "  ./start.sh status  查看状态"
    echo "  ./start.sh stop    停止服务"
    echo ""
    echo "  容器内执行:"
    echo "    docker exec -it openclaw bash"
    echo ""
}

# ── 入口 ──────────────────────────────────────────────────────
case "${1:-}" in
    logs)   show_logs ;;
    stop)   stop_service ;;
    status) show_status ;;
    help)   show_help ;;
    "")     start_service ;;
    *)      err "未知命令: $1"; show_help; exit 1 ;;
esac
