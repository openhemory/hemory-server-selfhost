## 1. Vault 镜像

- [x] 1.1 创建 `vault/Dockerfile`：基于 python:3.11-slim，COPY pyproject.toml + src/，pip install，CMD hemory-vault serve
- [x] 1.2 设置容器内数据目录 `/data/vault`，ENV HEMORY_VAULT_VAULT_DATA_PATH=/data/vault
- [x] 1.3 验证 `docker build -t projecthemory/hemory-vault ./vault` 构建成功
- [x] 1.4 验证 `docker run --rm projecthemory/hemory-vault` 能正常启动并监听 8034

## 2. Worker 镜像

- [x] 2.1 创建 `worker/Dockerfile`：基于 python:3.11-slim，apt-get install ffmpeg，pip install，CMD hemory-worker serve
- [x] 2.2 设置 ENV HEMORY_WORKER_VAULT_URL=http://vault:8034
- [x] 2.3 验证 `docker build -t projecthemory/hemory-worker ./worker` 构建成功
- [x] 2.4 验证容器内 `ffmpeg -version` 可用

## 3. Docker Compose 编排

- [x] 3.1 创建 `docker-compose.yml`：vault + worker 两个 service，worker depends_on vault
- [x] 3.2 配置 vault volume 挂载 `${VAULT_DATA_PATH:-~/.hemory/vault}:/data/vault`
- [x] 3.3 配置 env_file 指向 `.env.deploy`，environment 覆盖容器内固定值
- [x] 3.4 设置 restart: unless-stopped
- [x] 3.5 验证 `docker compose up -d` 两个服务正常启动并互联

## 4. 部署配置

- [x] 4.1 创建 `.env.deploy.example`：包含 Vault 和 Worker 所有可配置环境变量及注释
- [x] 4.2 添加 `vault/Dockerfile` 和 `worker/Dockerfile` 到 `.gitignore` 排除项（确保不被忽略）

## 5. 镜像发布

- [x] 5.1 创建 `deploy.sh`：支持 build / push / all 命令，支持 vault / worker 单独操作
- [x] 5.2 支持 VERSION 环境变量打 tag，同时更新 latest
- [x] 5.3 支持 DOCKER_REGISTRY 环境变量覆盖组织名（默认 projecthemory）
- [x] 5.4 在 Docker Hub 创建 projecthemory 组织和 hemory-vault、hemory-worker 两个仓库
- [x] 5.5 执行 `./deploy.sh all` 验证构建和推送成功
