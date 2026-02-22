# spec.local.worker.app_concurrency-control

> Worker 并发控制和任务队列管理

## ADDED Requirements

### Requirement: Worker SHALL 维护内存任务队列
Worker MUST 使用内存队列（FIFO + 优先级）管理待处理任务，支持配置最大队列长度。

#### Scenario: 队列初始化
- **WHEN** Worker 启动时
- **THEN** MUST 创建内存队列，读取配置的最大队列长度（默认 10）

#### Scenario: 任务入队
- **WHEN** Worker 从 Vault 获取新任务
- **THEN** MUST 将任务加入队列尾部，若队列已满则暂停轮询

#### Scenario: 任务出队
- **WHEN** Worker 处理线程空闲
- **THEN** MUST 从队列头部取出任务，开始处理

### Requirement: Worker SHALL 支持任务优先级
Worker MUST 根据任务优先级排序队列，高优先级任务优先处理。

#### Scenario: 优先级计算
- **WHEN** Worker 将任务加入队列
- **THEN** MUST 根据以下规则计算优先级：1) 用户付费等级（高 > 低），2) 音频时长（短 > 长），3) 上传时间（早 > 晚）

#### Scenario: 优先级排序
- **WHEN** 队列中有多个任务
- **THEN** MUST 按优先级降序排列，出队时取优先级最高的任务

### Requirement: Worker SHALL 限制并发任务数
Worker MUST 配置最大并发任务数，避免资源耗尽。

#### Scenario: 并发限制
- **WHEN** Worker 配置 `max_concurrent_tasks=1`（默认）
- **THEN** MUST 同时只处理 1 个任务，其他任务在队列中等待

#### Scenario: 多并发支持
- **WHEN** Worker 配置 `max_concurrent_tasks=2`（多 GPU 场景）
- **THEN** MUST 启动 2 个处理线程，每个线程独立从队列取任务

### Requirement: Worker SHALL 实现失败重试
Worker MUST 对失败任务进行指数退避重试，最多 3 次。

#### Scenario: 第一次失败
- **WHEN** 任务处理失败
- **THEN** MUST 等待 30 秒后将任务重新加入队列，标记 `retry_count=1`

#### Scenario: 第二次失败
- **WHEN** 任务第二次处理失败
- **THEN** MUST 等待 2 分钟后将任务重新加入队列，标记 `retry_count=2`

#### Scenario: 第三次失败
- **WHEN** 任务第三次处理失败
- **THEN** MUST 等待 5 分钟后将任务重新加入队列，标记 `retry_count=3`

#### Scenario: 达到最大重试次数
- **WHEN** 任务第四次处理失败
- **THEN** MUST 调用 `POST /ingest/tasks/{task_id}/fail`，从队列移除，MUST NOT 再重试

### Requirement: Worker SHALL 支持优雅关闭
Worker MUST 在收到 SIGTERM 信号时，完成当前任务后再退出。

#### Scenario: 接收关闭信号
- **WHEN** Worker 收到 SIGTERM 信号
- **THEN** MUST 停止轮询新任务，等待当前任务完成，释放资源后退出

#### Scenario: 强制关闭
- **WHEN** Worker 收到 SIGKILL 信号
- **THEN** 立即退出，任务锁将在心跳超时后自动释放

### Requirement: Worker SHALL 提供任务状态查询
Worker MUST 提供 API 查询当前队列状态和正在处理的任务。

#### Scenario: 查询队列状态
- **WHEN** 管理员调用 `GET /tasks/queue`
- **THEN** Worker MUST 返回队列中的任务列表（task_id、优先级、入队时间）

#### Scenario: 查询当前任务
- **WHEN** 管理员调用 `GET /tasks/current`
- **THEN** Worker MUST 返回正在处理的任务详情（task_id、步骤、进度、已耗时）
