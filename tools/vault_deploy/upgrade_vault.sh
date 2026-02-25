#!/bin/bash
# Hemory Vault 升级脚本
# 构建推送镜像 → 停止旧容器 → 启动新容器
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="${SCRIPT_DIR}/../.."
CONTAINER_NAME="hemory-vault"
IMAGE="projecthemory/hemory-vault:latest"

# 从 vault/.env 加载配置（不覆盖已有环境变量）
ENV_FILE="${PROJECT_ROOT}/vault/.env"
if [ -f "${ENV_FILE}" ]; then
  echo "从 ${ENV_FILE} 加载配置..."
  set -a
  source "${ENV_FILE}"
  set +a
fi

# 敏感配置从环境变量读取，支持默认值
VAULT_SERVICE_TOKEN="${HEMORY_VAULT_ROUTER_SERVICE_TOKEN:?请设置 HEMORY_VAULT_ROUTER_SERVICE_TOKEN 环境变量}"
VAULT_JWKS_URL="${HEMORY_VAULT_ROUTER_JWKS_URL:-https://hemory.net/api/v1/auth/.well-known/jwks.json}"
VAULT_PORT="${HEMORY_VAULT_PORT:-8034}"
VAULT_ADMIN_PASSWORD="${HEMORY_VAULT_ADMIN_PASSWORD:-password}"

echo "=== Hemory Vault 升级 ==="

# 1. 构建并推送镜像
echo "[1/3] 构建并推送镜像..."
"${SCRIPT_DIR}/../deploy_docker_push.sh" all vault

# 2. 停止并移除旧容器
echo "[2/3] 停止旧容器..."
docker stop "${CONTAINER_NAME}" 2>/dev/null || true
docker rm "${CONTAINER_NAME}" 2>/dev/null || true

# 3. 拉取最新镜像并启动新容器
echo "[3/3] 启动新容器..."
docker pull "${IMAGE}"
docker run --name "${CONTAINER_NAME}" --hostname="${CONTAINER_NAME}" \
  --label com.centurylinklabs.watchtower.enable=true \
  --env=HEMORY_VAULT_ROUTER_SERVICE_TOKEN="${VAULT_SERVICE_TOKEN}" \
  --env=HEMORY_VAULT_ROUTER_JWKS_URL="${VAULT_JWKS_URL}" \
  --env=HEMORY_VAULT_ADMIN_PASSWORD="${VAULT_ADMIN_PASSWORD}" \
  --env=HEMORY_VAULT_JWT_AUTH_ENABLED=true \
  --env=HEMORY_VAULT_HOST=0.0.0.0 \
  --env=HEMORY_VAULT_PORT="${VAULT_PORT}" \
  --env=HEMORY_VAULT_VAULT_DATA_PATH=/data/vault \
  -v "$HOME/.hemory/vault:/data/vault" \
  --network=bridge \
  -p "${VAULT_PORT}:${VAULT_PORT}" \
  --restart=unless-stopped \
  -d "${IMAGE}"

echo ""
echo "=== 升级完成 ==="
echo "  容器: ${CONTAINER_NAME}"
echo "  端口: ${VAULT_PORT}"
docker ps --filter "name=${CONTAINER_NAME}" --format "table {{.ID}}\t{{.Status}}\t{{.Ports}}"
