#!/bin/bash
# Hemory Vault 启动脚本
# 支持环境变量配置和可选的 Cloudflare Tunnel 集成

set -e  # 遇到错误立即退出

cd "$(dirname "$0")"

# ============================================
# 加载 .env（如果存在）
# ============================================
if [ -f .env ]; then
    set -a
    source .env
    set +a
fi

# ============================================
# 配置区域（可通过环境变量覆盖）
# ============================================

# Vault 服务配置
VAULT_HOST="${HEMORY_VAULT_HOST:-0.0.0.0}"
VAULT_PORT="${HEMORY_VAULT_PORT:-8034}"
VAULT_DATA_PATH="${HEMORY_VAULT_VAULT_DATA_PATH:-${HOME}/.hemory/vault}"

# Router 配置
ROUTER_URL="${HEMORY_VAULT_ROUTER_URL:-https://hemory.net}"
ROUTER_SERVICE_TOKEN="${HEMORY_VAULT_ROUTER_SERVICE_TOKEN:-}"

# 注册 endpoints（JSON 数组格式）
# 示例: [{"url":"https://vault.example.com","type":"tunnel"}]
REGISTRATION_ENDPOINTS="${HEMORY_VAULT_REGISTRATION_ENDPOINTS:-[]}"

# Cloudflare Tunnel 配置（可选，暂时屏蔽）
# CLOUDFLARE_TUNNEL_ENABLED="${CLOUDFLARE_TUNNEL_ENABLED:-false}"
# CLOUDFLARE_TUNNEL_NAME="${CLOUDFLARE_TUNNEL_NAME:-hemory-vault}"
# CLOUDFLARE_TUNNEL_TOKEN="${CLOUDFLARE_TUNNEL_TOKEN:-}"

# 开发模式
DEV_MODE="${DEV_MODE:-false}"

# ============================================
# 函数定义
# ============================================

print_banner() {
    echo "╔══════════════════════════════════════════════════════╗"
    echo "║          Hemory Vault Startup Script                ║"
    echo "╠══════════════════════════════════════════════════════╣"
    echo "║  Version:    0.1.0                                   ║"
    echo "║  Host:       $VAULT_HOST:$VAULT_PORT                 ║"
    echo "║  Data Path:  $VAULT_DATA_PATH                        ║"
    echo "║  Router:     $ROUTER_URL                             ║"
    echo "╚══════════════════════════════════════════════════════╝"
}

check_dependencies() {
    echo "→ Checking dependencies..."
    
    # 检查 Python
    if ! command -v python3 &> /dev/null; then
        echo "✗ Python 3 not found. Please install Python 3.11+"
        exit 1
    fi
    
    local python_version=$(python3 --version | cut -d' ' -f2)
    echo "  ✓ Python $python_version"
    
    # Cloudflare Tunnel 检查已屏蔽
    # if [ "$CLOUDFLARE_TUNNEL_ENABLED" = "true" ]; then
    #     if ! command -v cloudflared &> /dev/null; then
    #         echo "✗ cloudflared not found. Install: brew install cloudflared"
    #         exit 1
    #     fi
    #     echo "  ✓ cloudflared $(cloudflared --version | head -n1)"
    # fi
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

start_cloudflare_tunnel() {
    # Cloudflare Tunnel 功能已暂时屏蔽
    return
    
    # if [ "$CLOUDFLARE_TUNNEL_ENABLED" != "true" ]; then
    #     return
    # fi
    # 
    # echo "→ Starting Cloudflare Tunnel..."
    # 
    # if [ -z "$CLOUDFLARE_TUNNEL_TOKEN" ]; then
    #     echo "✗ CLOUDFLARE_TUNNEL_TOKEN not set"
    #     echo "  Run: cloudflared tunnel login"
    #     echo "       cloudflared tunnel create $CLOUDFLARE_TUNNEL_NAME"
    #     echo "       cloudflared tunnel token $CLOUDFLARE_TUNNEL_NAME"
    #     exit 1
    # fi
    # 
    # # 后台启动 cloudflared
    # cloudflared tunnel --no-autoupdate run \
    #     --token "$CLOUDFLARE_TUNNEL_TOKEN" \
    #     > /tmp/cloudflared-vault.log 2>&1 &
    # 
    # CLOUDFLARED_PID=$!
    # echo "  ✓ Cloudflared started (PID: $CLOUDFLARED_PID)"
    # echo "  Log: /tmp/cloudflared-vault.log"
    # 
    # # 等待 tunnel 建立
    # sleep 2
}

start_vault() {
    echo "→ Starting Hemory Vault..."
    echo ""
    
    local reload_flag=""
    if [ "$DEV_MODE" = "true" ]; then
        reload_flag="--reload"
        echo "  ⚠️  Dev mode enabled (auto-reload)"
    fi
    
    # 日志文件路径
    local log_file="$(pwd)/vault.log"
    echo "  📝 Logs: $log_file"
    echo ""
    
    # 启动 Vault，日志同时输出到终端和文件
    hemory-vault serve \
        --host "$VAULT_HOST" \
        --port "$VAULT_PORT" \
        $reload_flag 2>&1 | tee "$log_file"
}

cleanup() {
    echo ""
    echo "→ Shutting down..."
    
    if [ -n "$CLOUDFLARED_PID" ]; then
        echo "  Stopping Cloudflare Tunnel (PID: $CLOUDFLARED_PID)..."
        kill "$CLOUDFLARED_PID" 2>/dev/null || true
    fi
    
    echo "  ✓ Cleanup complete"
}

# ============================================
# 主流程
# ============================================

# 捕获退出信号
trap cleanup EXIT INT TERM

print_banner
echo ""

check_dependencies
setup_venv
install_dependencies

if [ "$CLOUDFLARE_TUNNEL_ENABLED" = "true" ]; then
    start_cloudflare_tunnel
fi

echo ""
echo "════════════════════════════════════════════════════════"
echo "  Vault Endpoints:"
echo "    - Ingest API:  /ingest/*"
echo "    - Health:      /health"
echo ""
echo "  Registration:"
echo "    - Router:      $ROUTER_URL"
echo "    - Endpoints:   $REGISTRATION_ENDPOINTS"
# Cloudflare Tunnel 已屏蔽
# if [ "$CLOUDFLARE_TUNNEL_ENABLED" = "true" ]; then
#     echo "    - Tunnel:      Enabled ($CLOUDFLARE_TUNNEL_NAME)"
# fi
echo "════════════════════════════════════════════════════════"
echo ""

start_vault
