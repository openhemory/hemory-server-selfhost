## 1. Worker HTTP API

- [x] 1.1 在 `api.py` 中新增 `POST /tasks/{task_id}/retry` 端点，通过 TaskFetcher 向 Vault 发送重试请求
- [x] 1.2 在 TaskFetcher 中添加 `retry_task(task_id)` 方法，调用 Vault retry API
- [x] 1.3 处理 retry 端点的错误场景：任务不存在(404)、Vault 不可达(502)

## 2. Dockerfile GPU 支持

- [x] 2.1 改造 `worker/Dockerfile`，引入 `ARG BASE_IMAGE=python:3.11-slim`，支持 CPU/GPU 双 target
- [x] 2.2 GPU 镜像需额外安装 Python（CUDA 基础镜像不含 Python），调整 apt-get 安装步骤
- [x] 2.3 在 `docker-compose.yml` 中为 Worker 添加可选的 GPU 资源声明注释

## 3. 配置示例

- [x] 3.1 创建 `worker/.env.example`，列出所有 `HEMORY_WORKER_*` 环境变量、默认值和中文说明

## 4. 集成测试

- [x] 4.1 创建 `worker/tests/integration/` 目录和 conftest.py，配置 mock Vault 的 fixture
- [x] 4.2 编写端到端处理测试：mock Vault 返回任务 → 拉取 → 处理 → 提交
- [x] 4.3 编写锁定冲突测试：两个 Worker 并发 claim 同一任务
- [x] 4.4 编写心跳持续性测试：长任务处理期间心跳持续发送
- [x] 4.5 编写失败重试测试：重试后成功 + 重试耗尽后 fail

## 5. 性能测试

- [x] 5.1 创建 `worker/tests/performance/` 目录，配置 `@pytest.mark.performance` marker
- [x] 5.2 编写单任务预处理耗时基准测试（30s/5min/30min 音频）
- [x] 5.3 编写内存峰值测量测试（tracemalloc）
- [x] 5.4 编写并发吞吐量测试
- [x] 5.5 在 `pyproject.toml` 中注册 performance marker，配置默认跳过
