#!/bin/bash
# ============================================================
# Hemory Router — 开发调试启动脚本
# 用法: ./tools/start_router_dev.sh [--port 8033] [--log-level DEBUG]
# ============================================================
set -euo pipefail

# ---------- 颜色 ----------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

# ---------- 项目路径 ----------
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ROUTER_DIR="$PROJECT_ROOT/router"

# ---------- 默认参数 ----------
PORT=8033
HOST="0.0.0.0"
LOG_LEVEL="DEBUG"
WORKERS=1

# ---------- 解析命令行参数 ----------
while [[ $# -gt 0 ]]; do
    case $1 in
        --port)      PORT="$2";      shift 2 ;;
        --host)      HOST="$2";      shift 2 ;;
        --log-level) LOG_LEVEL="$2"; shift 2 ;;
        --workers)   WORKERS="$2";   shift 2 ;;
        -h|--help)
            echo "Usage: $0 [OPTIONS]"
            echo ""
            echo "Options:"
            echo "  --port PORT          监听端口 (默认: 8033)"
            echo "  --host HOST          监听地址 (默认: 0.0.0.0)"
            echo "  --log-level LEVEL    日志级别 (默认: DEBUG)"
            echo "  --workers N          Worker 数量 (默认: 1)"
            echo "  -h, --help           显示帮助"
            exit 0
            ;;
        *) echo -e "${RED}未知参数: $1${NC}"; exit 1 ;;
    esac
done

# ---------- Banner ----------
echo -e "${CYAN}"
echo "╔══════════════════════════════════════════╗"
echo "║     🚀 Hemory Router — Dev Debug Mode    ║"
echo "╚══════════════════════════════════════════╝"
echo -e "${NC}"

# ---------- 检查 Router 目录 ----------
if [ ! -d "$ROUTER_DIR" ]; then
    echo -e "${RED}✗ Router 目录不存在: $ROUTER_DIR${NC}"
    exit 1
fi

cd "$ROUTER_DIR"

# ---------- 虚拟环境 ----------
if [ ! -d "venv" ]; then
    echo -e "${YELLOW}⚙ 创建虚拟环境...${NC}"
    python3 -m venv venv
fi

echo -e "${GREEN}✓ 激活虚拟环境${NC}"
source venv/bin/activate

# ---------- 安装依赖 ----------
echo -e "${GREEN}✓ 检查依赖...${NC}"
pip install -r requirements.txt -q 2>/dev/null

# ---------- 加载 .env ----------
if [ -f ".env" ]; then
    echo -e "${GREEN}✓ 加载 .env 配置${NC}"
    set -a
    source .env
    set +a
else
    echo -e "${YELLOW}⚠ 未找到 .env 文件，使用默认配置${NC}"
fi

# ---------- 检查 Redis ----------
REDIS_HOST="${REDIS_HOST:-localhost}"
REDIS_PORT="${REDIS_PORT:-6379}"
echo -e "${CYAN}⏳ 检查 Redis ($REDIS_HOST:$REDIS_PORT)...${NC}"

if command -v redis-cli &>/dev/null; then
    if redis-cli -h "$REDIS_HOST" -p "$REDIS_PORT" ping 2>/dev/null | grep -q "PONG"; then
        echo -e "${GREEN}✓ Redis 连接正常${NC}"
    else
        echo -e "${RED}✗ Redis 无法连接 ($REDIS_HOST:$REDIS_PORT)${NC}"
        echo -e "${YELLOW}  请先启动 Redis:${NC}"
        echo -e "${YELLOW}    brew services start redis${NC}"
        echo -e "${YELLOW}    # 或: redis-server --daemonize yes${NC}"
        exit 1
    fi
else
    # 没有 redis-cli，用 nc 探测端口
    if nc -z "$REDIS_HOST" "$REDIS_PORT" 2>/dev/null; then
        echo -e "${GREEN}✓ Redis 端口可达 (无 redis-cli，跳过 PING 验证)${NC}"
    else
        echo -e "${RED}✗ Redis 端口不可达 ($REDIS_HOST:$REDIS_PORT)${NC}"
        echo -e "${YELLOW}  请先启动 Redis:${NC}"
        echo -e "${YELLOW}    brew services start redis${NC}"
        echo -e "${YELLOW}    # 或: redis-server --daemonize yes${NC}"
        exit 1
    fi
fi

# ---------- 覆盖调试相关环境变量 ----------
export ENVIRONMENT=development
export LOG_LEVEL="$LOG_LEVEL"

# ---------- 打印启动信息 ----------
echo ""
echo -e "${CYAN}┌─────────────────────────────────────────┐${NC}"
echo -e "${CYAN}│ 启动配置                                 │${NC}"
echo -e "${CYAN}├─────────────────────────────────────────┤${NC}"
echo -e "${CYAN}│${NC} Host:       ${GREEN}$HOST${NC}"
echo -e "${CYAN}│${NC} Port:       ${GREEN}$PORT${NC}"
echo -e "${CYAN}│${NC} Log Level:  ${GREEN}$LOG_LEVEL${NC}"
echo -e "${CYAN}│${NC} Workers:    ${GREEN}$WORKERS${NC}"
echo -e "${CYAN}│${NC} Reload:     ${GREEN}enabled${NC}"
echo -e "${CYAN}│${NC} Env:        ${GREEN}development${NC}"
echo -e "${CYAN}│${NC} Redis:      ${GREEN}$REDIS_HOST:$REDIS_PORT${NC}"
echo -e "${CYAN}│${NC} Python:     ${GREEN}$(python3 --version)${NC}"
echo -e "${CYAN}└─────────────────────────────────────────┘${NC}"
echo ""
echo -e "${GREEN}▶ 启动 Router 服务...${NC}"
echo -e "${YELLOW}  按 Ctrl+C 停止服务${NC}"
echo ""

# ---------- 启动 uvicorn (debug 模式) ----------
exec uvicorn app.main:app \
    --host "$HOST" \
    --port "$PORT" \
    --reload \
    --reload-dir app \
    --log-level "$(echo "$LOG_LEVEL" | tr '[:upper:]' '[:lower:]')" \
    --workers "$WORKERS" \
    --access-log
