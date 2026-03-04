## ADDED Requirements

### Requirement: 技术栈约束
Worker SHALL 使用以下技术栈：
- 语言：Python 3.11+
- 音频处理：FFmpeg (ffmpeg-python)
- 语音识别：Whisper (faster-whisper)
- 声纹识别：WeSpeaker
- VAD：Silero VAD
- 任务队列：可选 Celery 或内置队列

#### Scenario: Python 版本检查
- **WHEN** 编写新的 Worker 代码
- **THEN** MUST 使用 Python 3.11+ 语法特性

#### Scenario: 模型选择
- **WHEN** 需要语音识别
- **THEN** MUST 使用 faster-whisper，MUST NOT 使用原版 whisper（性能原因）

### Requirement: 处理流水线约束
Worker 音频处理 SHALL 遵循标准流水线：
```
原始音频 → 格式转换 → 降噪 → VAD切割 → 语音识别 → 声纹识别 → SRT输出
```
- 每个阶段 MUST 独立可测试
- 阶段间 MUST 通过标准格式传递数据
- 失败 MUST 能够从断点恢复

#### Scenario: 流水线执行
- **WHEN** 处理音频文件
- **THEN** MUST 按流水线顺序执行各阶段

#### Scenario: 断点恢复
- **WHEN** 处理中途失败
- **THEN** MUST 能够从最后成功的阶段恢复

### Requirement: 音频格式约束
Worker 音频处理 SHALL 遵循以下格式约束：
- 输入格式：ADTS (`.aac`)、M4A、WAV、MP3
- 内部处理格式：WAV 16kHz mono
- 输出格式：SRT（带说话人标注）
- 格式转换 MUST 使用 FFmpeg

#### Scenario: 格式标准化
- **WHEN** 接收到音频文件（ADTS、M4A、WAV、MP3）
- **THEN** MUST 先转换为 16kHz mono WAV 再处理

#### Scenario: SRT 输出
- **WHEN** 处理完成
- **THEN** MUST 输出标准 SRT 格式，包含时间戳和说话人标注

### Requirement: 模型推理约束
Worker 模型推理 SHALL 遵循以下约束：
- Whisper 模型：large-v3（默认）或 medium（资源受限时）
- WeSpeaker 模型：voxceleb_resnet34
- 模型文件 MUST 预加载，避免每次推理重新加载
- GPU 可用时 MUST 优先使用 GPU

#### Scenario: 模型加载
- **WHEN** Worker 启动
- **THEN** MUST 预加载所有模型到内存/显存

#### Scenario: GPU 使用
- **WHEN** 系统有可用 GPU
- **THEN** MUST 使用 GPU 推理，MUST NOT 回退到 CPU

### Requirement: 资源管理约束
Worker SHALL 遵循以下资源管理约束：
- 内存使用 MUST 监控，超过阈值时暂停接收新任务
- 临时文件 MUST 在任务完成后清理
- 长音频 MUST 分片处理，避免内存溢出
- 并发任务数 MUST 可配置

#### Scenario: 内存监控
- **WHEN** 内存使用超过 80%
- **THEN** MUST 暂停接收新任务，等待现有任务完成

#### Scenario: 长音频处理
- **WHEN** 音频时长超过 30 分钟
- **THEN** MUST 分片处理，每片不超过 10 分钟

### Requirement: 任务管理约束
Worker 任务管理 SHALL 遵循：
- 任务 MUST 有唯一 ID
- 任务状态：pending → processing → completed | failed
- 失败任务 MUST 支持重试（最多 3 次）
- 任务进度 MUST 可查询

#### Scenario: 任务状态流转
- **WHEN** 任务开始处理
- **THEN** 状态从 pending 变为 processing

#### Scenario: 任务重试
- **WHEN** 任务处理失败
- **THEN** MUST 自动重试，最多 3 次，使用指数退避

### Requirement: Worker 身份持久化
Worker SHALL 持久化 worker_id，确保重启后复用同一身份。

#### Scenario: 首次启动
- **WHEN** Worker 首次启动且未配置 WORKER_ID 环境变量
- **THEN** MUST 生成随机 worker_id（格式 `worker-{8位hex}`）
- **THEN** MUST 将 worker_id 写入 `~/.hemory/worker_id` 文件

#### Scenario: 后续启动
- **WHEN** Worker 启动且 `~/.hemory/worker_id` 文件存在
- **THEN** MUST 从文件读取并复用已有的 worker_id

#### Scenario: 环境变量覆盖
- **WHEN** 配置了 WORKER_ID 环境变量
- **THEN** MUST 使用环境变量值，不读写文件

### Requirement: Worker 启动自清理
Worker SHALL 在启动时清理自己上次遗留的 processing 任务。

#### Scenario: 启动清理流程
- **WHEN** Worker 启动，队列和轮询启动之前
- **THEN** MUST 查询 Vault `GET /ingest/tasks?status=processing` 获取所有 processing 任务
- **THEN** MUST 筛选 `processing.worker_id == 自己的 worker_id` 的任务
- **THEN** MUST 逐个调用 release 端点将这些任务重置为 pending
- **THEN** 清理失败 MUST NOT 阻止 Worker 正常启动

### Requirement: Worker 优雅关闭
Worker SHALL 在关闭时尽力释放持有的任务。

#### Scenario: 关闭流程
- **WHEN** Worker 收到关闭信号（SIGTERM/SIGINT）
- **THEN** MUST 立即停止轮询（不再 claim 新任务）
- **THEN** MUST 等待活跃任务完成（最多 5 秒）
- **THEN** MUST 尝试将未完成的活跃任务和队列中的任务 release 回 pending
- **THEN** 最后关闭 HTTP client

#### Scenario: 关闭释放失败
- **WHEN** 关闭时 release 请求失败（Vault 不可达、超时等）
- **THEN** Worker 仍然正常退出
- **THEN** 遗留任务将由下次启动时的自清理机制或 Vault 的 30 分钟超时自动清理

### Requirement: Worker 轮询时自报身份
Worker SHALL 在轮询任务列表时携带自己的 worker_id。

#### Scenario: 轮询携带 worker_id
- **WHEN** Worker 调用 `GET /ingest/tasks?status=pending`
- **THEN** 请求参数 MUST 包含 `worker_id={自己的 worker_id}`
- **THEN** Vault 将利用此参数更新该 Worker 的心跳记录

### Requirement: 输出格式约束
Worker SRT 输出 SHALL 遵循以下格式：
```srt
1
00:00:00,000 --> 00:00:05,000
[Speaker_1] 这是第一句话。

2
00:00:05,500 --> 00:00:10,000
[Speaker_2] 这是第二句话。
```
- 时间戳精度：毫秒
- 说话人标注：`[Speaker_N]` 或 `[已知姓名]`
- 编码：UTF-8

#### Scenario: SRT 格式
- **WHEN** 生成 SRT 文件
- **THEN** MUST 遵循标准 SRT 格式，包含说话人标注

#### Scenario: 说话人标注
- **WHEN** 识别到已注册声纹
- **THEN** MUST 使用声纹档案中的姓名替换 Speaker_N

### Requirement: 部署模式约束
Worker SHALL 支持两种部署模式：
- **私有部署**：Mac mini / Linux，24h 待命，单用户
- **SaaS 模式**：容器化部署，多用户，负载均衡

两种模式 MUST 使用相同的处理代码，仅配置不同。

#### Scenario: 私有部署
- **WHEN** 部署为私有模式
- **THEN** MUST 支持本地文件系统输入输出

#### Scenario: SaaS 部署
- **WHEN** 部署为 SaaS 模式
- **THEN** MUST 支持从 Azure Blob 读取输入，写入输出

### Requirement: Agent 检查清单
Agent 在实现 Worker 代码前 SHALL 检查：
- [ ] 使用 Python 3.11+ 语法
- [ ] 遵循标准处理流水线
- [ ] 音频转换为 16kHz mono WAV
- [ ] 使用 faster-whisper 而非原版
- [ ] 模型预加载
- [ ] GPU 优先使用
- [ ] 长音频分片处理
- [ ] SRT 输出包含说话人标注
- [ ] 任务支持重试和断点恢复

#### Scenario: 代码审查
- **WHEN** Agent 完成 Worker 代码实现
- **THEN** MUST 逐项检查清单，确保全部通过
