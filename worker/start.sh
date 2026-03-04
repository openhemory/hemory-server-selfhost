#!/bin/bash
# Hemory Worker 启动脚本

set -e

cd "$(dirname "$0")"

# 加载 .env 文件（如果存在）
if [ -f .env ]; then
    set -a
    source .env
    set +a
fi

# ============================================
# 配置区域（可通过环境变量覆盖）
# ============================================

WORKER_HOST="${HEMORY_WORKER_HOST:-0.0.0.0}"
WORKER_PORT="${HEMORY_WORKER_PORT:-8035}"
VAULT_URL="${HEMORY_WORKER_VAULT_URL:-http://127.0.0.1:8034}"
DEV_MODE="${DEV_MODE:-false}"

# ============================================
# 函数定义
# ============================================

print_banner() {
    echo "╔══════════════════════════════════════════════════════╗"
    echo "║          Hemory Worker Startup Script               ║"
    echo "╠══════════════════════════════════════════════════════╣"
    echo "║  Version:    0.1.0                                   ║"
    echo "║  Host:       $WORKER_HOST:$WORKER_PORT               ║"
    echo "║  Vault:      $VAULT_URL                              ║"
    echo "╚══════════════════════════════════════════════════════╝"
}

find_available_port() {
    local port="$1"
    while lsof -i :"$port" -sTCP:LISTEN &>/dev/null; do
        echo "  ⚠️  Port $port is in use, trying next..." >&2
        port=$((port + 1))
    done
    echo "$port"
}

check_dependencies() {
    echo "→ Checking dependencies..."

    if ! command -v python3 &> /dev/null; then
        echo "✗ Python 3 not found. Please install Python 3.11+"
        exit 1
    fi

    local python_version=$(python3 --version | cut -d' ' -f2)
    echo "  ✓ Python $python_version"

    if ! command -v ffmpeg &> /dev/null; then
        echo "✗ FFmpeg not found. Please install FFmpeg"
        exit 1
    fi

    echo "  ✓ FFmpeg $(ffmpeg -version 2>&1 | head -n1 | cut -d' ' -f3)"
}

setup_venv() {
    echo "→ Setting up Python virtual environment..."

    if [ ! -d ".venv" ]; then
        echo "  Creating .venv..."
        python3 -m venv .venv
    fi

    source .venv/bin/activate
    echo "  ✓ Virtual environment activated"
}

install_dependencies() {
    echo "→ Installing Python dependencies..."

    if [ "$DEV_MODE" = "true" ]; then
        pip install -e ".[dev]" -q
        echo "  ✓ Installed with dev dependencies"
    else
        pip install -e . -q
        echo "  ✓ Installed production dependencies"
    fi
}

start_worker() {
    echo "→ Starting Hemory Worker..."
    echo ""

    local reload_flag=""
    if [ "$DEV_MODE" = "true" ]; then
        reload_flag="--reload"
        echo "  ⚠️  Dev mode enabled (auto-reload)"
    fi

    hemory-worker serve \
        --host "$WORKER_HOST" \
        --port "$WORKER_PORT" \
        $reload_flag
}

cleanup() {
    echo ""
    echo "→ Shutting down..."
    echo "  ✓ Cleanup complete"
}

# ============================================
# 主流程
# ============================================

trap cleanup EXIT INT TERM

check_dependencies

echo "→ Checking port availability..."
WORKER_PORT=$(find_available_port "$WORKER_PORT")
echo "  ✓ Using port $WORKER_PORT"

print_banner
echo ""
setup_venv
install_dependencies

echo ""
echo "════════════════════════════════════════════════════════"
echo "  Worker Endpoints:"
echo "    - Health:      /health"
echo "    - Metrics:     /metrics"
echo "    - Tasks:       /tasks/queue, /tasks/current"
echo ""
echo "  Configuration:"
echo "    - Vault:       $VAULT_URL"
echo "════════════════════════════════════════════════════════"
echo ""

start_worker
