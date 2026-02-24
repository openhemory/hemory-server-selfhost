## Context

Hemory 的 Vault（数据管理）和 Worker（音频处理）是两个独立的 FastAPI 服务，分别通过 `pip install -e .` + `hemory-vault serve` / `hemory-worker serve` 启动。Worker 额外依赖 FFmpeg。目前没有容器化方案，用户需要手动配置 Python 3.11+、venv、FFmpeg 等环境。

已有文件（本次 change 中已创建）：
- `vault/Dockerfile`、`worker/Dockerfile`
- `docker-compose.yml`
- `.env.deploy.example`
- `deploy.sh`

## Goals / Non-Goals

**Goals:**
- 用户通过 `docker compose up -d` 一条命令完成 Vault + Worker 部署
- 镜像发布到 Docker Hub（`projecthemory/hemory-vault`、`projecthemory/hemory-worker`），支持版本化 tag
- Vault 数据持久化到宿主机，镜像升级不丢数据
- Worker 通过 Docker 内部网络直连 Vault，无需暴露额外端口

**Non-Goals:**
- 不包含 Router 的容器化（Router 依赖 Redis + 云服务 SDK，且已有线上实例 hemory.net）
- 不做 CI/CD 自动发布（后续可加 GitHub Actions）
- 不做多架构镜像（暂只支持构建机器的原生架构）
- 不做 Kubernetes 编排

## Decisions

### D1: 基础镜像选择 `python:3.11-slim`
- 选 3.11 而非 3.14：与 pyproject.toml 的 `requires-python = ">=3.11"` 一致，slim 变体体积小（~150MB）
- 备选 alpine：放弃，因为 alpine 的 musl libc 与部分 Python 包兼容性差，编译时间长

### D2: Worker 镜像内置 FFmpeg
- Worker 的音频处理流水线依赖 FFmpeg，通过 `apt-get install ffmpeg` 直接装入镜像
- 备选方案（sidecar 容器）：过度设计，FFmpeg 是 Worker 的核心依赖

### D3: Docker Compose 内部网络
- Worker 通过 `http://vault:8034` 连接 Vault，利用 Compose 默认网络的 DNS 解析
- 用户无需配置 `HEMORY_WORKER_VAULT_URL`，docker-compose.yml 中已硬编码

### D4: 数据卷挂载策略
- Vault 数据目录挂载为 bind mount：`${VAULT_DATA_PATH:-~/.hemory/vault}:/data/vault`
- 容器内固定 `HEMORY_VAULT_VAULT_DATA_PATH=/data/vault`，宿主机路径通过环境变量配置
- 备选 named volume：放弃，bind mount 更直观，用户可直接访问数据文件

### D5: 镜像发布命名
- 组织名 `hemory`，镜像名 `hemory-vault` / `hemory-worker`
- `deploy.sh` 支持 `VERSION` 环境变量打 tag，同时更新 `latest`
- `DOCKER_REGISTRY` 环境变量可覆盖组织名，方便私有 registry

### D6: 环境变量注入
- 通过 `.env.deploy` 文件统一注入，敏感信息不进镜像
- docker-compose.yml 中 `env_file` + `environment` 双层配置：env_file 提供用户配置，environment 覆盖容器内部固定值

## Risks / Trade-offs

- [镜像体积] Worker 镜像因 FFmpeg 较大（~400MB）→ 可接受，FFmpeg 是核心依赖，后续可用 multi-stage build 优化
- [单架构] 当前只构建本机架构 → 后续可加 `docker buildx` 支持 amd64/arm64
- [无健康检查] Dockerfile 未配置 HEALTHCHECK → 后续可加 `curl localhost:8034/health`
- [数据权限] bind mount 可能有 uid/gid 不匹配问题 → 容器默认 root 运行，与宿主机文件权限兼容
