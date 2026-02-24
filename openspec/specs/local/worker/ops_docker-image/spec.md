## ADDED Requirements

### Requirement: Worker Docker 镜像构建
系统 SHALL 提供 `worker/Dockerfile`，采用 multi-stage build，基于 `python:3.11-slim` 构建 `projecthemory/hemory-worker` 镜像。Builder 阶段安装编译工具并构建 Python 依赖，最终镜像仅包含运行时环境、编译好的包和 FFmpeg，不包含 gcc 等构建工具。镜像 MUST 包含 hemory-worker 包、所有 Python 依赖以及 FFmpeg。

#### Scenario: 构建 Worker 镜像
- **WHEN** 执行 `docker build -t projecthemory/hemory-worker ./worker`
- **THEN** 成功构建镜像，镜像内包含 hemory-worker CLI、Python 依赖和 FFmpeg，不包含 gcc 等构建工具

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
