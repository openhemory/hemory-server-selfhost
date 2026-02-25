#!/bin/bash
set -e

if [ $# -ne 3 ]; then
    echo "Usage: $0 <frps_port> <frpc_port> <vault_id>"
    echo "Example: $0 7084 8084 5b48ede7dbf3"
    exit 1
fi

FRPS_PORT=$1
FRPC_PORT=$2
VAULT_ID=$3
DOMAIN="${VAULT_ID}.hemory.net"
NGINX_CONF="/etc/nginx/conf.d/hemory_vault_${VAULT_ID}.conf"
TEMPLATE_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "=== Creating Vault Server: ${VAULT_ID} ==="
echo "  frps_port: ${FRPS_PORT}"
echo "  frpc_port: ${FRPC_PORT}"
echo "  domain:    ${DOMAIN}"
echo ""

# 1. 创建 frps 中转服务
echo "[1/4] Creating frps service on port ${FRPS_PORT}..."
./createfps.sh "${FRPS_PORT}"
echo "  Done."

# 2. 申请域名证书（已存在则跳过）
CERT_PATH="/etc/letsencrypt/live/${DOMAIN}/fullchain.pem"
if [ -f "${CERT_PATH}" ]; then
    echo "[2/4] Certificate for ${DOMAIN} already exists, skipping."
else
    echo "[2/4] Requesting SSL certificate for ${DOMAIN}..."
    sudo nginx -s stop 2>/dev/null || true
    sudo certbot certonly --standalone -d "${DOMAIN}"
    sudo nginx 2>/dev/null || true
    echo "  Done."
fi

# 3. 生成 nginx 配置
echo "[3/4] Creating nginx config: ${NGINX_CONF}..."
sed -e "s/{frpc_port}/${FRPC_PORT}/g" \
    -e "s/{vault_id}/${VAULT_ID}/g" \
    "${TEMPLATE_DIR}/hemory_vault_template.conf" \
    | sudo tee "${NGINX_CONF}" > /dev/null
echo "  Done."

# 4. 重新加载 nginx
echo "[4/4] Reloading nginx..."
sudo nginx -t
sudo nginx -s reload
echo "  Done."

echo ""
echo "=== Vault server ${VAULT_ID} deployed successfully ==="
echo "  URL: https://${DOMAIN}"
