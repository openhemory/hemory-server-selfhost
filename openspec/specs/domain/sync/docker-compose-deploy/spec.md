## ADDED Requirements

### Requirement: Docker Compose 编排
系统 SHALL 提供 `docker-compose.yml`，编排 vault 和 worker 两个服务。Worker MUST 声明 `depends_on: vault`，确保 Vault 先启动。

#### Scenario: 一键启动
- **WHEN** 用户执行 `docker compose up -d`
- **THEN** Vault 和 Worker 依次启动，Worker 等待 Vault 就绪后启动

#### Scenario: 服务重启策略
- **WHEN** 任一服务异常退出
- **THEN** Docker 自动重启该服务（`restart: unless-stopped`）

### Requirement: 环境变量模板
系统 SHALL 提供 `.env.deploy.example` 文件，包含所有可配置的环境变量及注释说明。用户 MUST 复制为 `.env.deploy` 并填写配置后才能部署。

#### Scenario: 配置部署环境
- **WHEN** 用户复制 `.env.deploy.example` 为 `.env.deploy` 并填写 Router URL 和 service token
- **THEN** `docker compose up -d` 使用该配置启动服务

### Requirement: 镜像构建与发布脚本
系统 SHALL 提供 `deploy.sh` 脚本，支持构建和推送 `projecthemory/hemory-vault` 和 `projecthemory/hemory-worker` 镜像到 Docker Hub。

#### Scenario: 构建镜像
- **WHEN** 执行 `./deploy.sh build`
- **THEN** 构建 hemory-vault 和 hemory-worker 两个镜像

#### Scenario: 推送镜像
- **WHEN** 执行 `./deploy.sh push`
- **THEN** 推送两个镜像到 Docker Hub 的 projecthemory 组织

#### Scenario: 版本化发布
- **WHEN** 执行 `VERSION=0.1.0 ./deploy.sh all`
- **THEN** 构建并推送带 `0.1.0` tag 的镜像，同时更新 `latest` tag

#### Scenario: 单独操作
- **WHEN** 执行 `./deploy.sh build vault`
- **THEN** 只构建 hemory-vault 镜像，不操作 hemory-worker

### Requirement: Docker Hub 镜像命名
镜像 MUST 发布到 Docker Hub `projecthemory` 组织下，命名为 `projecthemory/hemory-vault` 和 `projecthemory/hemory-worker`。`DOCKER_REGISTRY` 环境变量 SHALL 允许覆盖组织名以支持私有 registry。

#### Scenario: 用户拉取镜像
- **WHEN** 用户执行 `docker pull projecthemory/hemory-vault`
- **THEN** 成功从 Docker Hub 拉取最新 Vault 镜像

#### Scenario: 私有 registry
- **WHEN** 设置 `DOCKER_REGISTRY=myregistry.com/hemory` 后执行 `./deploy.sh push`
- **THEN** 镜像推送到 `myregistry.com/hemory/hemory-vault` 和 `myregistry.com/hemory/hemory-worker`
