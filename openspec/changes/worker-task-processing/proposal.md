## Why

Worker 是分布式音频处理服务的基础框架。本 change 聚焦于 Worker 服务的基础设施层：Vault 任务分配 API、Worker 项目初始化、任务拉取、并发控制。为后续预处理、转写和声纹识别模块提供基础。

## What Changes

- **Vault 任务分配 API**：扩展 audio 元数据格式，新增任务列表、锁定、心跳、完成/失败端点
- **Worker 项目初始化**：创建 Python 服务骨架（FastAPI, pydantic-settings）
- **任务拉取模块**：Worker 从 Vault 拉取待处理任务，处理锁定冲突和错误
- **并发控制**：内存任务队列、优先级排序、失败重试（指数退避）、优雅关闭

## Capabilities

### New Capabilities
- `worker-task-fetch`: Worker 从 Vault 获取待处理任务的机制
- `worker-concurrency-control`: Worker 并发控制和任务队列管理
- `vault-task-lock`: Vault 侧任务锁定机制
- `vault-audio-metadata`: Vault 音频元数据管理

### Modified Capabilities
- `spec.local.vault.inf_storage`: 扩展 audio 目录的元数据格式，增加任务状态字段
- `spec.local.worker.app_batch`: 补充完整的批处理需求（任务队列、并发控制、失败重试）

## Impact

**新增代码**:
- `worker/` 目录：Worker 服务骨架（Python 3.11+, FastAPI）
- `worker/src/hemory_worker/`: task_fetch, batch, config, cli

**修改代码**:
- `vault/src/hemory_vault/core_data/filesystem.py`: 扩展 audio 元数据格式
- `vault/src/hemory_vault/ingest/api.py`: 新增任务分配端点

**API 变更**:
- Vault 新增：`GET /ingest/tasks`, `POST /ingest/tasks/{id}/claim`, `POST /ingest/tasks/{id}/heartbeat`, `POST /ingest/tasks/{id}/complete`, `POST /ingest/tasks/{id}/fail`

**依赖变更**:
- Worker 新增：`fastapi`, `uvicorn`, `pydantic-settings`
