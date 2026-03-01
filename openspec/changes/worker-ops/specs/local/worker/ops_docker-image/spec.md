# spec.local.worker.ops_docker-image

> Worker Docker 镜像：GPU/CUDA 支持 + 配置示例

## MODIFIED Requirements

### Requirement: Worker Docker 镜像构建
系统 SHALL 提供 `worker/Dockerfile`，采用 multi-stage build，支持 CPU 和 GPU 两种构建目标。通过 `BASE_IMAGE` build arg 选择基础镜像：默认 `python:3.11-slim`（CPU），可指定 `nvidia/cuda:12.2.0-runtime-ubuntu22.04`（GPU）。Builder 阶段安装编译工具并构建 Python 依赖，最终镜像仅包含运行时环境、编译好的包和 FFmpeg，不包含 gcc 等构建工具。镜像 MUST 包含 hemory-worker 包、所有 Python 依赖以及 FFmpeg。

#### Scenario: 构建 CPU 版 Worker 镜像
- **WHEN** 执行 `docker build -t projecthemory/hemory-worker ./worker`
- **THEN** 成功构建基于 python:3.11-slim 的镜像，包含 hemory-worker CLI、Python 依赖和 FFmpeg

#### Scenario: 构建 GPU 版 Worker 镜像
- **WHEN** 执行 `docker build --build-arg BASE_IMAGE=nvidia/cuda:12.2.0-runtime-ubuntu22.04 -t projecthemory/hemory-worker:gpu ./worker`
- **THEN** 成功构建基于 CUDA 的镜像，包含 hemory-worker CLI、Python 依赖、FFmpeg 和 CUDA 运行时

#### Scenario: 启动 Worker 容器
- **WHEN** 执行 `docker run projecthemory/hemory-worker`
- **THEN** 容器启动 hemory-worker serve，监听 0.0.0.0:8035

### Requirement: Worker 内置 FFmpeg
Worker 镜像 MUST 预装 FFmpeg，用户无需额外安装。FFmpeg SHALL 通过 `apt-get install ffmpeg` 安装到镜像中。

#### Scenario: FFmpeg 可用
- **WHEN** 在 Worker 容器内执行 `ffmpeg -version`
- **THEN** 返回 FFmpeg 版本信息，命令正常退出

### Requirement: Worker 连接 Vault
Worker 镜像 MUST 默认将 `HEMORY_WORKER_VAULT_URL` 设为 `http://vault:8034`，以便在 Docker Compose 网络中通过服务名直连 Vault。

#### Scenario: Docker Compose 内部网络连接
- **WHEN** Worker 和 Vault 在同一 Docker Compose 网络中运行
- **THEN** Worker 通过 `http://vault:8034` 成功连接 Vault 的 API

## ADDED Requirements

### Requirement: GPU 资源声明
docker-compose.yml 中 Worker 服务 SHALL 支持通过 `deploy.resources.reservations.devices` 声明 GPU 资源，仅在 GPU 部署时启用。

#### Scenario: GPU 部署配置
- **WHEN** docker-compose.yml 中 Worker 服务配置了 GPU 资源声明
- **THEN** Worker 容器可访问宿主机 GPU 设备

#### Scenario: CPU 部署无 GPU 声明
- **WHEN** docker-compose.yml 中 Worker 服务未配置 GPU 资源声明
- **THEN** Worker 容器正常启动，使用 CPU 处理

### Requirement: 配置示例文件
Worker SHALL 提供 `worker/.env.example` 文件，列出所有 `HEMORY_WORKER_*` 环境变量及其默认值和说明，与 `WorkerConfig` 保持同步。

#### Scenario: 配置示例完整性
- **WHEN** 查看 `worker/.env.example`
- **THEN** 文件包含 `WorkerConfig` 中定义的所有环境变量，每个变量附带默认值和中文说明
