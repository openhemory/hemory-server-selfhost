#!/bin/bash
# ============================================================
# Hemory Vault — 开发调试启动脚本
# 用法: ./tools/start_vault_dev.sh [--port 8300] [--log-level DEBUG]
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
VAULT_DIR="$PROJECT_ROOT/vault"

# ---------- 默认参数 ----------
PORT=8034
HOST="127.0.0.1"
LOG_LEVEL="DEBUG"

# ---------- 解析命令行参数 ----------
while [[ $# -gt 0 ]]; do
    case $1 in
        --port)      PORT="$2";      shift 2 ;;
        --host)      HOST="$2";      shift 2 ;;
        --log-level) LOG_LEVEL="$2"; shift 2 ;;
        -h|--help)
            echo "Usage: $0 [OPTIONS]"
            echo ""
            echo "Options:"
            echo "  --port PORT          监听端口 (默认: 8034)"
            echo "  --host HOST          监听地址 (默认: 127.0.0.1)"
            echo "  --log-level LEVEL    日志级别 (默认: DEBUG)"
            echo "  -h, --help           显示帮助"
            exit 0
            ;;
        *) echo -e "${RED}未知参数: $1${NC}"; exit 1 ;;
    esac
done

# ---------- Banner ----------
echo -e "${CYAN}"
echo "╔══════════════════════════════════════════╗"
echo "║     🔐 Hemory Vault — Dev Debug Mode     ║"
echo "╚══════════════════════════════════════════╝"
echo -e "${NC}"

# ---------- 检查 Vault 目录 ----------
if [ ! -d "$VAULT_DIR" ]; then
    echo -e "${RED}✗ Vault 目录不存在: $VAULT_DIR${NC}"
    exit 1
fi

cd "$VAULT_DIR"

# ---------- 虚拟环境 ----------
if [ ! -d "venv" ]; then
    echo -e "${YELLOW}⚙ 创建虚拟环境...${NC}"
    python3 -m venv venv
fi

echo -e "${GREEN}✓ 激活虚拟环境${NC}"
source venv/bin/activate

# ---------- 安装依赖 (editable 模式) ----------
echo -e "${GREEN}✓ 检查依赖 (editable 模式)...${NC}"
pip install -e ".[dev]" -q 2>/dev/null

# ---------- 加载 .env ----------
if [ -f ".env" ]; then
    echo -e "${GREEN}✓ 加载 .env 配置${NC}"
    set -a
    source .env
    set +a
else
    echo -e "${YELLOW}⚠ 未找到 .env 文件，使用默认配置${NC}"
fi

# ---------- 覆盖调试相关环境变量 ----------
export HEMORY_ENV=development
export HEMORY_VAULT_HOST="$HOST"
export HEMORY_VAULT_PORT="$PORT"

# 开发模式下可选择关闭 JWT 认证 (方便独立调试)
export HEMORY_VAULT_JWT_AUTH_ENABLED="${HEMORY_VAULT_JWT_AUTH_ENABLED:-true}"

# ---------- 数据目录 ----------
DATA_PATH="${HEMORY_VAULT_VAULT_DATA_PATH:-$HOME/.hemory/vault}"
if [ ! -d "$DATA_PATH" ]; then
    echo -e "${YELLOW}⚙ 创建数据目录: $DATA_PATH${NC}"
    mkdir -p "$DATA_PATH"
fi

# ---------- 打印启动信息 ----------
echo ""
echo -e "${CYAN}┌─────────────────────────────────────────┐${NC}"
echo -e "${CYAN}│ 启动配置                                 │${NC}"
echo -e "${CYAN}├─────────────────────────────────────────┤${NC}"
echo -e "${CYAN}│${NC} Host:       ${GREEN}$HOST${NC}"
echo -e "${CYAN}│${NC} Port:       ${GREEN}$PORT${NC}"
echo -e "${CYAN}│${NC} Log Level:  ${GREEN}$LOG_LEVEL${NC}"
echo -e "${CYAN}│${NC} Reload:     ${GREEN}enabled${NC}"
echo -e "${CYAN}│${NC} Env:        ${GREEN}development${NC}"
echo -e "${CYAN}│${NC} Data Path:  ${GREEN}$DATA_PATH${NC}"
echo -e "${CYAN}│${NC} JWT Auth:   ${GREEN}$HEMORY_VAULT_JWT_AUTH_ENABLED${NC}"
echo -e "${CYAN}│${NC} Python:     ${GREEN}$(python3 --version)${NC}"
echo -e "${CYAN}└─────────────────────────────────────────┘${NC}"
echo ""
echo -e "${GREEN}▶ 启动 Vault 服务...${NC}"
echo -e "${YELLOW}  按 Ctrl+C 停止服务${NC}"
echo ""

# ---------- 启动 uvicorn (debug 模式) ----------
exec uvicorn hemory_vault.ingest.api:create_app \
    --factory \
    --host "$HOST" \
    --port "$PORT" \
    --reload \
    --reload-dir src \
    --log-level "$(echo "$LOG_LEVEL" | tr '[:upper:]' '[:lower:]')" \
    --access-log
