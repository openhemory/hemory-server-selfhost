## Why

Vault 和 Worker 目前只能通过 clone 源码 + 手动安装 Python/FFmpeg/venv 来部署，门槛高且环境不一致。需要提供 Docker 镜像和一键部署方案，让用户通过 `docker pull projecthemory/hemory-vault` + `docker compose up -d` 即可完成私有部署。

## What Changes

- 新增 `vault/Dockerfile`：基于 python:3.11-slim 构建 hemory-vault 镜像
- 新增 `worker/Dockerfile`：基于 python:3.11-slim + FFmpeg 构建 hemory-worker 镜像
- 新增 `docker-compose.yml`：编排 vault + worker 服务，内部网络互联，数据卷持久化
- 新增 `.env.deploy.example`：部署环境变量模板
- 新增 `deploy.sh`：构建 & 推送 `projecthemory/hemory-vault` 和 `projecthemory/hemory-worker` 到 Docker Hub

## Capabilities

### New Capabilities
- `local/vault/ops_docker-image`：Vault Docker 镜像构建规范，包括基础镜像选择、数据卷挂载、环境变量注入
- `local/worker/ops_docker-image`：Worker Docker 镜像构建规范，包括 FFmpeg 依赖、与 Vault 的内部网络连接
- `domain/sync/docker-compose-deploy`：Vault + Worker 联合部署编排，服务依赖、网络拓扑、镜像发布流程

### Modified Capabilities
（无现有 spec 需要修改，部署层不影响已有功能行为）

## Impact

- 新增文件：`vault/Dockerfile`, `worker/Dockerfile`, `docker-compose.yml`, `.env.deploy.example`, `deploy.sh`
- Docker Hub：新增 `projecthemory/hemory-vault` 和 `projecthemory/hemory-worker` 两个公开镜像
- 依赖：用户部署环境需要 Docker Engine 和 Docker Compose
- 数据：Vault 数据通过 volume 挂载到宿主机 `~/.hemory/vault`，升级镜像不丢数据
- 现有代码无改动，纯增量
