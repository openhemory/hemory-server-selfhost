## ADDED Requirements

### Requirement: Vault Docker 镜像构建
系统 SHALL 提供 `vault/Dockerfile`，采用 multi-stage build，基于 `python:3.11-slim` 构建 `projecthemory/hemory-vault` 镜像。Builder 阶段安装编译工具并构建依赖，最终镜像仅包含运行时环境和编译好的包，不包含 gcc 等构建工具。镜像 MUST 包含 hemory-vault 包及其所有依赖，通过 `hemory-vault serve` 作为入口命令启动。

#### Scenario: 构建 Vault 镜像
- **WHEN** 执行 `docker build -t projecthemory/hemory-vault ./vault`
- **THEN** 成功构建镜像，镜像内包含 hemory-vault CLI 和所有 Python 依赖，不包含 gcc 等构建工具

#### Scenario: 启动 Vault 容器
- **WHEN** 执行 `docker run projecthemory/hemory-vault`
- **THEN** 容器启动 hemory-vault serve，监听 0.0.0.0:8034

### Requirement: Vault 数据卷挂载
镜像 MUST 将容器内 `/data/vault` 作为数据目录，并通过环境变量 `HEMORY_VAULT_VAULT_DATA_PATH=/data/vault` 固定。用户 SHALL 通过 bind mount 将宿主机目录挂载到 `/data/vault`。

#### Scenario: 数据持久化
- **WHEN** 容器以 `-v ~/.hemory/vault:/data/vault` 启动并写入数据
- **THEN** 数据持久化到宿主机 `~/.hemory/vault`，容器重建后数据不丢失

### Requirement: Vault 环境变量注入
镜像 MUST 支持通过环境变量配置所有 VaultConfig 参数（前缀 `HEMORY_VAULT_`）。敏感信息（如 service token、LLM API key）MUST NOT 写入镜像，SHALL 通过 env_file 或 `-e` 注入。

#### Scenario: 通过环境变量配置 Router 连接
- **WHEN** 容器启动时设置 `HEMORY_VAULT_ROUTER_URL=https://hemory.net`
- **THEN** Vault 使用该 URL 连接 Router 进行 JWT 验证和注册

#### Scenario: 敏感信息不进镜像
- **WHEN** 检查构建后的镜像层
- **THEN** 镜像中不包含任何 token、API key 等敏感信息
