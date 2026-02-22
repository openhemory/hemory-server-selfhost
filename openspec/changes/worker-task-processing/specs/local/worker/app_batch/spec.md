# spec.local.worker.app_batch

> 批处理治理：任务队列、并发控制、失败重试

## ADDED Requirements

### Requirement: Worker SHALL 提供 HTTP 健康检查端点
Worker MUST 提供 `GET /health` 端点，返回服务状态和资源使用情况。

#### Scenario: 健康检查
- **WHEN** 管理员或负载均衡器调用 `GET /health`
- **THEN** Worker MUST 返回 JSON：`{"status": "healthy|degraded|unhealthy", "worker_id": "...", "gpu_available": true|false, "models_loaded": true|false, "queue_size": N, "current_task": "task_id|null", "uptime_seconds": N}`

#### Scenario: 降级状态
- **WHEN** Worker 内存使用超过 80% 或 GPU 不可用
- **THEN** MUST 返回 `status=degraded`

#### Scenario: 不健康状态
- **WHEN** Worker 模型未加载或 Vault 不可达
- **THEN** MUST 返回 `status=unhealthy`

### Requirement: Worker SHALL 提供指标查询端点
Worker MUST 提供 `GET /metrics` 端点，返回任务处理统计信息。

#### Scenario: 指标查询
- **WHEN** 管理员调用 `GET /metrics`
- **THEN** Worker MUST 返回 JSON：`{"tasks_completed": N, "tasks_failed": N, "tasks_retried": N, "avg_processing_time_ms": N, "total_audio_duration_ms": N, "uptime_seconds": N}`

#### Scenario: 指标重置
- **WHEN** Worker 重启
- **THEN** 指标 MUST 从零开始计数

### Requirement: Worker SHALL 使用 pydantic-settings 管理配置
Worker MUST 通过环境变量或 .env 文件加载配置，前缀为 `HEMORY_WORKER_`。

#### Scenario: 配置加载
- **WHEN** Worker 启动
- **THEN** MUST 从环境变量加载以下配置：
  - `HEMORY_WORKER_VAULT_URL`：Vault 服务地址（必填）
  - `HEMORY_WORKER_VAULT_SECRET`：Vault 认证密钥（必填）
  - `HEMORY_WORKER_WORKER_ID`：Worker 唯一标识（默认自动生成 UUID）
  - `HEMORY_WORKER_POLL_INTERVAL`：轮询间隔秒数（默认 10）
  - `HEMORY_WORKER_MAX_CONCURRENT_TASKS`：最大并发任务数（默认 1）
  - `HEMORY_WORKER_MAX_QUEUE_SIZE`：最大队列长度（默认 10）
  - `HEMORY_WORKER_WHISPER_MODEL`：Whisper 模型名称（默认 large-v3）
  - `HEMORY_WORKER_VOICEPRINT_ENABLED`：是否启用声纹识别（默认 true）
  - `HEMORY_WORKER_DENOISE_ENABLED`：是否启用降噪（默认 true）
  - `HEMORY_WORKER_TEMP_DIR`：临时文件目录（默认系统临时目录）
  - `HEMORY_WORKER_HOST`：HTTP 服务监听地址（默认 0.0.0.0）
  - `HEMORY_WORKER_PORT`：HTTP 服务监听端口（默认 8035）

#### Scenario: 配置验证
- **WHEN** 必填配置缺失
- **THEN** MUST 在启动时抛出 ValidationError，MUST NOT 运行时才报错

### Requirement: Worker SHALL 提供 CLI 入口
Worker MUST 提供 `hemory-worker` CLI 命令。

#### Scenario: 启动命令
- **WHEN** 执行 `hemory-worker serve`
- **THEN** MUST 启动 Worker 服务，包括 HTTP 服务器、任务轮询器、处理流水线

#### Scenario: 启动参数
- **WHEN** 执行 `hemory-worker serve --host 0.0.0.0 --port 8035`
- **THEN** MUST 使用指定的 host 和 port 启动 HTTP 服务器

#### Scenario: 版本查询
- **WHEN** 执行 `hemory-worker --version`
- **THEN** MUST 输出当前版本号

### Requirement: Worker SHALL 使用 src layout 项目结构
Worker MUST 遵循标准 Python 项目结构。

#### Scenario: 项目结构
- **WHEN** 组织 Worker 代码
- **THEN** MUST 使用以下结构：
```
worker/
├── pyproject.toml
├── start.sh
├── src/
│   └── hemory_worker/
│       ├── __init__.py
│       ├── cli.py
│       ├── config.py
│       ├── task_fetch/
│       │   ├── __init__.py
│       │   ├── fetcher.py
│       │   └── models.py
│       ├── pipeline/
│       │   ├── __init__.py
│       │   ├── preprocess.py
│       │   ├── transcribe.py
│       │   ├── voiceprint.py
│       │   └── orchestrator.py
│       ├── result_submit/
│       │   ├── __init__.py
│       │   └── submitter.py
│       └── api.py
└── tests/
```
