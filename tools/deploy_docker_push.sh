#!/bin/bash
# Hemory Docker 镜像构建 & 推送脚本
# 用法:
#   ./deploy.sh build          # 构建镜像
#   ./deploy.sh push           # 推送到 Docker Hub
#   ./deploy.sh all            # 构建 + 推送
#   ./deploy.sh build vault    # 只构建 vault
#   ./deploy.sh push worker    # 只推送 worker

set -e

REGISTRY="${DOCKER_REGISTRY:-projecthemory}"
VERSION="${VERSION:-latest}"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

build_vault() {
    echo "→ Building hemory-vault:${VERSION}..."
    docker build -t "${REGISTRY}/hemory-vault:${VERSION}" "${PROJECT_ROOT}/vault"
    if [ "$VERSION" != "latest" ]; then
        docker tag "${REGISTRY}/hemory-vault:${VERSION}" "${REGISTRY}/hemory-vault:latest"
    fi
    echo "  ✓ hemory-vault:${VERSION}"
}

build_worker() {
    echo "→ Building hemory-worker:${VERSION}..."
    docker build -t "${REGISTRY}/hemory-worker:${VERSION}" "${PROJECT_ROOT}/worker"
    if [ "$VERSION" != "latest" ]; then
        docker tag "${REGISTRY}/hemory-worker:${VERSION}" "${REGISTRY}/hemory-worker:latest"
    fi
    echo "  ✓ hemory-worker:${VERSION}"
}

push_vault() {
    echo "→ Pushing hemory-vault:${VERSION}..."
    docker push "${REGISTRY}/hemory-vault:${VERSION}"
    if [ "$VERSION" != "latest" ]; then
        docker push "${REGISTRY}/hemory-vault:latest"
    fi
    echo "  ✓ Pushed hemory-vault"
}

push_worker() {
    echo "→ Pushing hemory-worker:${VERSION}..."
    docker push "${REGISTRY}/hemory-worker:${VERSION}"
    if [ "$VERSION" != "latest" ]; then
        docker push "${REGISTRY}/hemory-worker:latest"
    fi
    echo "  ✓ Pushed hemory-worker"
}

ACTION="${1:-all}"
TARGET="${2:-all}"

case "$ACTION" in
    build)
        case "$TARGET" in
            vault)  build_vault ;;
            worker) build_worker ;;
            *)      build_vault; build_worker ;;
        esac
        ;;
    push)
        case "$TARGET" in
            vault)  push_vault ;;
            worker) push_worker ;;
            *)      push_vault; push_worker ;;
        esac
        ;;
    all)
        case "$TARGET" in
            vault)  build_vault; push_vault ;;
            worker) build_worker; push_worker ;;
            *)      build_vault; build_worker; push_vault; push_worker ;;
        esac
        ;;
    *)
        echo "Usage: $0 {build|push|all} [vault|worker]"
        echo ""
        echo "Environment variables:"
        echo "  DOCKER_REGISTRY  Docker Hub org (default: projecthemory)"
        echo "  VERSION          Image tag (default: latest)"
        echo ""
        echo "Examples:"
        echo "  VERSION=0.1.0 ./deploy.sh all"
        echo "  ./deploy.sh build vault"
        echo "  ./deploy.sh push"
        exit 1
        ;;
esac

echo ""
echo "Done!"
