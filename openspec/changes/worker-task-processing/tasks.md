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

## 5. Worker 音频预处理模块

- [x] 5.1 实现 pipeline/preprocess.py，使用 FFmpeg 转码音频为 16kHz mono WAV
- [x] 5.2 支持多种输入格式（ADTS .aac, M4A, WAV, MP3）
- [x] 5.3 实现降噪处理（使用 FFmpeg afftdn 滤镜或 noisereduce 库）
- [x] 5.4 实现 VAD 检测（使用 Silero VAD），输出语音活动区间
- [x] 5.5 处理全静音音频，生成空 SRT 文件
- [x] 5.6 输出预处理结果到临时目录（preprocessed.wav, vad_segments.json）
- [x] 5.7 验证输出音频格式（16000Hz, mono, 16-bit PCM）
- [x] 5.8 添加单元测试：格式转换、降噪、VAD 检测、全静音处理

## 6. Worker 语音转写模块

- [ ] 6.1 实现 pipeline/transcribe.py，使用 faster-whisper 进行语音识别
- [ ] 6.2 在 Worker 启动时预加载 Whisper 模型（默认 large-v3）
- [ ] 6.3 支持 GPU 推理（device="cuda"），CPU 推理作为备选
- [ ] 6.4 实现自动语言检测和指定语言转写
- [ ] 6.5 生成标准 SRT 格式输出（时间戳精度毫秒，UTF-8 编码）
- [ ] 6.6 处理长音频分片转写，合并 SRT 时调整时间戳偏移
- [ ] 6.7 处理空音频（VAD 结果为空），生成空 SRT 文件
- [ ] 6.8 添加单元测试：模型加载、转写、SRT 生成、分片合并

## 7. Worker 声纹识别模块

- [ ] 7.1 实现 pipeline/voiceprint.py，使用 WeSpeaker 提取 embedding
- [ ] 7.2 在 Worker 启动时预加载 WeSpeaker 模型（voxceleb_resnet34）
- [ ] 7.3 实现说话人分离（Speaker Diarization），标注 spk_00, spk_01 等
- [ ] 7.4 实现声纹匹配逻辑，与 Vault 的 voiceprints/registry.json 比较
- [ ] 7.5 生成 speakers.json（speaker_id → name/voiceprint_id）
- [ ] 7.6 在 SRT 中将 [spk_NN] 替换为 [已知姓名]（若匹配成功）
- [ ] 7.7 支持禁用声纹识别（voiceprint_enabled=false）
- [ ] 7.8 输出声纹处理结果到临时目录（speakers.json, embeddings.json）
- [ ] 7.9 添加单元测试：embedding 提取、说话人分离、声纹匹配

## 8. Worker 流水线编排

- [ ] 8.1 实现 pipeline/orchestrator.py，按顺序执行预处理 → 转写 → 声纹识别
- [ ] 8.2 实现断点恢复，检查临时目录中的中间结果
- [ ] 8.3 实现长音频分片处理（超过 30 分钟按 10 分钟切割）
- [ ] 8.4 记录每个步骤的开始、结束、耗时、状态日志
- [ ] 8.5 实现内存监控，处理前检查可用内存（低于 2GB 拒绝新任务）
- [ ] 8.6 实现内存溢出保护（超过 90% 终止任务）
- [ ] 8.7 清理临时文件（任务完成或达到最大重试次数后）
- [ ] 8.8 添加单元测试：流水线执行、断点恢复、长音频分片、内存监控

## 9. Worker 结果提交模块

- [ ] 9.1 实现 result_submit/submitter.py，调用 Vault 的 POST /ingest/transcription API
- [ ] 9.2 组装 IngestTranscriptionRequest（user_id, conv_id, srt_content, speakers.json, 元数据）
- [ ] 9.3 实现提交失败重试（指数退避：30s, 2m, 5m，最多 3 次）
- [ ] 9.4 处理幂等性（Vault 返回 200 已存在，视为成功）
- [ ] 9.5 提交成功后调用 POST /ingest/tasks/{task_id}/complete
- [ ] 9.6 提交失败后保留临时目录，调用 POST /ingest/tasks/{task_id}/fail
- [ ] 9.7 验证 Vault 响应格式（包含 conv_id, path, status, utterance_count）
- [ ] 9.8 实现 POST /tasks/{task_id}/retry 接口，支持手动重试
- [ ] 9.9 添加单元测试：结果组装、提交、重试、幂等性处理

## 10. Worker 心跳更新

- [ ] 10.1 实现后台线程，每 5 分钟调用 POST /ingest/tasks/{task_id}/heartbeat
- [ ] 10.2 处理心跳失败（网络错误、404），记录警告日志并重试
- [ ] 10.3 处理 Worker ID 不匹配（403），停止处理任务
- [ ] 10.4 任务完成或失败后停止心跳线程
- [ ] 10.5 添加单元测试：心跳更新、失败处理、停止逻辑

## 11. Worker HTTP API

- [ ] 11.1 实现 api.py，创建 FastAPI 应用
- [ ] 11.2 实现 GET /health 端点（status, worker_id, gpu_available, models_loaded, queue_size, current_task, uptime_seconds）
- [ ] 11.3 实现 GET /metrics 端点（tasks_completed, tasks_failed, tasks_retried, avg_processing_time_ms, total_audio_duration_ms, uptime_seconds）
- [ ] 11.4 实现 GET /tasks/queue 端点（返回队列中的任务列表）
- [ ] 11.5 实现 GET /tasks/current 端点（返回当前处理任务详情）
- [ ] 11.6 实现 POST /tasks/{task_id}/retry 端点（手动重试失败任务）
- [ ] 11.7 添加单元测试：所有 API 端点

## 12. 集成测试

- [ ] 12.1 搭建测试环境（Vault + Worker，使用测试数据）
- [ ] 12.2 端到端测试：上传音频 → Worker 拉取 → 处理 → 提交结果 → Vault 创建 conversation
- [ ] 12.3 测试任务锁定冲突（多个 Worker 同时拉取任务）
- [ ] 12.4 测试心跳超时接管（Worker A 崩溃，Worker B 接管任务）
- [ ] 12.5 测试失败重试（模拟 Whisper 推理失败）
- [ ] 12.6 测试长音频处理（2 小时音频分片转写）
- [ ] 12.7 测试内存监控和溢出保护
- [ ] 12.8 测试优雅关闭（SIGTERM 信号）

## 13. 性能测试

- [ ] 13.1 测试单任务处理时间（10 分钟音频的端到端耗时）
- [ ] 13.2 测试 GPU 利用率（使用 nvidia-smi 监控）
- [ ] 13.3 测试内存使用峰值（长音频处理时的内存占用）
- [ ] 13.4 测试并发处理吞吐量（多个 Worker 实例并行处理）
- [ ] 13.5 测试 Vault 任务分配 API 性能（高并发请求）

## 14. 部署和文档

- [ ] 14.1 编写 Dockerfile（包含 FFmpeg、CUDA、Python 依赖）
- [ ] 14.2 编写 docker-compose.yml（Worker + Vault 联合部署）
- [ ] 14.3 编写 start.sh 启动脚本（环境变量配置、模型下载、服务启动）
- [ ] 14.4 编写配置示例（.env.example）
- [ ] 14.5 编写部署文档（单机部署、多实例部署、GPU 配置）
- [ ] 14.6 编写运维文档（日志查看、指标监控、故障排查）
- [ ] 14.7 更新 README.md（功能介绍、快速开始、配置说明）

## 15. Spec 同步和归档

- [ ] 15.1 运行 `openspec sync` 将 delta specs 同步到主 specs 目录
- [ ] 15.2 验证同步后的 specs 路径正确（arch/worker, local/worker/*, local/vault/*）
- [ ] 15.3 运行 `openspec archive` 归档 change
- [ ] 15.4 验证归档后 change 目录已移至 openspec/archived/
