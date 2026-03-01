## Context

Worker 已实现核心处理链路：TaskFetcher（轮询拉取）→ TaskQueue（并发调度+重试+心跳）→ TaskProcessor（下载→预处理→转写→提交）。HTTP API 层（`api.py`）已有 `/health`、`/metrics`、`/tasks/queue`、`/tasks/current` 四个端点。Dockerfile 和 docker-compose.yml 已存在基础版本。

当前缺口：
- 无集成测试验证完整链路（上传→拉取→处理→提交）
- 无性能基准测试
- Dockerfile 未包含 GPU/CUDA 支持
- 缺少 `.env.example` 配置示例
- 无 `/tasks/{id}/retry` 端点

## Goals / Non-Goals

**Goals:**
- 补齐 `/tasks/{id}/retry` 端点，允许手动重试失败任务
- 编写集成测试覆盖：端到端处理、锁定冲突、心跳超时、失败重试
- 编写性能测试基准：单任务耗时、内存峰值、并发吞吐量
- 完善 Dockerfile 支持 CUDA（多阶段构建，CPU/GPU 双 target）
- 提供 `.env.example` 配置文档

**Non-Goals:**
- 不改动核心处理管线（preprocess/transcribe/voiceprint）
- 不引入 Prometheus/Grafana 等外部监控栈（metrics 端点已够用）
- 不实现 Worker 集群自动扩缩容
- GPU 利用率测试仅在有 GPU 环境下可选运行，CI 不强制

## Decisions

### 1. `/tasks/{id}/retry` 实现方式

在 `api.py` 中新增 `POST /tasks/{task_id}/retry`，通过 TaskFetcher 向 Vault 发送重试请求（复用 Vault 已有的 retry API），而非在 Worker 本地重新入队。

理由：任务状态由 Vault 管理，Worker 只是执行者。直接在 Vault 侧重置任务状态，Worker 下次轮询自然会拉取到。

备选方案：Worker 本地维护 retry 队列 → 拒绝，因为会导致状态不一致。

### 2. 集成测试策略

使用 pytest + httpx.AsyncClient 对 Worker FastAPI app 做 in-process 测试，mock Vault HTTP 接口（httpx mock 或 respx）。不启动真实 Vault 进程。

理由：
- 集成测试关注 Worker 内部各模块协作，不需要真实 Vault
- 避免测试环境依赖外部服务
- 速度快，可在 CI 中运行

测试场景：
- 正常流程：mock Vault 返回任务 → Worker 拉取 → 处理 → 提交成功
- 锁定冲突：两个 Worker 同时 claim 同一任务，一个应失败
- 心跳超时：模拟处理耗时超过心跳间隔，验证心跳持续发送
- 失败重试：处理抛异常 → 验证 retry 次数和最终 fail 上报

### 3. 性能测试框架

使用 pytest-benchmark 或简单的计时装饰器，输出 JSON 格式结果。不引入 locust 等重型框架。

测试项：
- 单任务预处理耗时（不同音频时长：30s/5min/30min）
- 内存峰值（tracemalloc）
- 并发吞吐量（N 个任务同时入队，测量总完成时间）

### 4. Dockerfile GPU 支持

采用多阶段构建 + build arg 选择基础镜像：

```dockerfile
ARG BASE_IMAGE=python:3.11-slim
FROM ${BASE_IMAGE} AS runtime
```

- CPU 构建：`docker build .`（默认 python:3.11-slim）
- GPU 构建：`docker build --build-arg BASE_IMAGE=nvidia/cuda:12.2.0-runtime-ubuntu22.04 .`

理由：一个 Dockerfile 维护两种场景，避免文件分裂。docker-compose.yml 中通过 `deploy.resources.reservations.devices` 声明 GPU。

### 5. 配置示例

提供 `worker/.env.example`，列出所有 `HEMORY_WORKER_*` 环境变量及默认值和说明。与 `WorkerConfig` 保持同步。

## Risks / Trade-offs

**集成测试 mock 偏差** → mock 的 Vault 行为可能与真实 Vault 不一致。缓解：mock 响应格式严格对齐 Vault API spec，后续可补充真实 Vault 的 E2E 测试。

**GPU Dockerfile 未经验证** → 本地开发环境无 GPU，CUDA 镜像构建只能在有 GPU 的 CI/部署环境验证。缓解：CI 中仅构建 CPU 版本，GPU 版本在部署前手动验证。

**性能基准不稳定** → 不同机器结果差异大。缓解：性能测试仅记录基准值，不设硬性阈值，用于趋势对比。
