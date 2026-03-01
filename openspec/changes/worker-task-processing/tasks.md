## 1. Vault 任务分配 API

- [x] 1.1 扩展 audio metadata JSON 格式，增加 `processing` 字段（status, worker_id, claimed_at, last_heartbeat, completed_at, error）
- [x] 1.2 实现 `GET /ingest/tasks` 端点，扫描 audio 目录返回待处理任务列表（按优先级排序）
- [x] 1.3 实现 `POST /ingest/tasks/{task_id}/claim` 端点，使用文件锁更新任务状态为 processing
- [x] 1.4 实现 `POST /ingest/tasks/{task_id}/heartbeat` 端点，更新 last_heartbeat 时间戳
- [x] 1.5 实现 `POST /ingest/tasks/{task_id}/complete` 端点，标记任务完成
- [x] 1.6 实现 `POST /ingest/tasks/{task_id}/fail` 端点，标记任务失败并记录错误信息
- [x] 1.7 实现后台清理任务，定期重置超时任务锁（heartbeat 超过 24 小时）
- [x] 1.8 在 `POST /ingest/audio` 完成时初始化 processing.status=pending
- [x] 1.9 添加单元测试：任务锁定、冲突、超时接管、心跳更新

## 2. Worker 项目初始化

- [x] 2.1 创建 `worker/` 目录，初始化 pyproject.toml（Python 3.11+, src layout）
- [x] 2.2 配置依赖：fastapi, uvicorn, pydantic-settings, ffmpeg-python, faster-whisper, wespeaker, torch, silero-vad
- [x] 2.3 创建 src/hemory_worker/ 目录结构（cli.py, config.py, task_fetch/, pipeline/, result_submit/, api.py）
- [x] 2.4 实现 config.py，使用 pydantic-settings 管理配置（HEMORY_WORKER_ 前缀）
- [x] 2.5 实现 cli.py，提供 `hemory-worker serve` 命令
- [x] 2.6 创建 start.sh 启动脚本
- [x] 2.7 添加 .gitignore（忽略 .venv, __pycache__, *.pyc, temp/）

## 3. Worker 任务拉取模块

- [x] 3.1 实现 task_fetch/models.py，定义 Task、TaskStatus 等数据模型
- [x] 3.2 实现 task_fetch/fetcher.py，定期调用 Vault 的 GET /ingest/tasks API
- [x] 3.3 实现任务轮询逻辑（默认 10 秒间隔，队列为空时立即轮询）
- [x] 3.4 实现任务锁定逻辑，调用 POST /ingest/tasks/{task_id}/claim
- [x] 3.5 处理锁定冲突（409 Conflict），跳过已被锁定的任务
- [x] 3.6 处理 Vault 不可达错误（网络错误、5xx），记录日志并等待下次轮询
- [x] 3.7 处理认证失败（401），停止轮询并记录严重错误
- [x] 3.8 添加单元测试：轮询、锁定、冲突处理、错误处理

## 4. Worker 任务队列和并发控制

- [x] 4.1 实现内存任务队列（FIFO + 优先级），支持配置最大队列长度
- [x] 4.2 实现任务优先级计算（用户付费等级 > 音频时长 > 上传时间）
- [x] 4.3 实现并发控制，支持配置 max_concurrent_tasks（默认 1）
- [x] 4.4 实现任务出队逻辑，处理线程空闲时从队列头部取任务
- [x] 4.5 实现失败重试机制（指数退避：30s, 2m, 5m，最多 3 次）
- [x] 4.6 实现优雅关闭（SIGTERM），完成当前任务后退出
- [x] 4.7 实现 GET /tasks/queue 端点，查询队列状态
- [x] 4.8 实现 GET /tasks/current 端点，查询当前处理任务
- [x] 4.9 添加单元测试：队列操作、优先级排序、并发控制、重试逻辑


