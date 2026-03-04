# spec.local.vault.app_orchestrator

> DAG 编排引擎：五步流水线状态机、并发控制、条件触发、重试补偿、外部服务保护

## ADDED Requirements

### Requirement: Orchestrator SHALL 管理五步流水线 DAG 生命周期
Orchestrator MUST 根据 job type 生成五步流水线 DAG，按依赖关系调度执行。

#### Scenario: DAG 生成
- **WHEN** 创建 type=audio_processing 的 job
- **THEN** MUST 生成五步 DAG：
  1. preprocess_asr（无前置）
  2. conversation_segmentation（depends_on: preprocess_asr）
  3. professional_asr（depends_on: conversation_segmentation，trigger_mode=manual）
  4. voiceprint_clustering（depends_on: professional_asr）
  5. voiceprint_matching（depends_on: voiceprint_clustering）
- **THEN** 每个步骤 MUST 记录 depends_on（前置步骤 ID 列表）

#### Scenario: 步骤就绪判定
- **WHEN** 步骤的所有 depends_on 步骤均为 succeeded
- **AND** 步骤的 trigger_mode 为 auto
- **THEN** 该步骤 MUST 变为 queued，可被 Worker 领取

#### Scenario: 条件触发步骤
- **WHEN** 步骤的 trigger_mode 为 manual
- **AND** 步骤的所有 depends_on 步骤均为 succeeded
- **THEN** 该步骤 MUST 变为 queued_conditional（等待外部触发）
- **THEN** 外部触发后 MUST 变为 queued

#### Scenario: Step 3 fan-out 展开
- **WHEN** conversation_segmentation 步骤完成，产出多个 conversation
- **AND** professional_asr 步骤被触发（star 或策略自动）
- **THEN** MUST 根据 conversation 的时间范围，动态创建 N 个 asr_segment 分片步骤
- **THEN** 每个分片步骤 MUST 独立调度、独立重试

#### Scenario: Step 3 fan-in 收集
- **WHEN** 某个 conversation 的所有 asr_segment 分片步骤均 succeeded
- **THEN** merge 步骤 MUST 变为 queued
- **THEN** merge 步骤的 input_artifacts MUST 包含所有分片的 output artifact URI

#### Scenario: Job 完成判定
- **WHEN** DAG 中所有 auto 步骤均为 succeeded
- **AND** 所有 manual 步骤均为 succeeded 或 queued_conditional（未触发视为可选）
- **THEN** job status MUST 变为 succeeded

#### Scenario: Job 失败判定
- **WHEN** 任一步骤 failed 且 retry_count >= max_retries
- **THEN** job status MUST 变为 failed，error 记录失败步骤信息

### Requirement: Orchestrator SHALL 支持条件触发 API
Orchestrator MUST 提供外部触发 API，将 queued_conditional 步骤激活为 queued。

#### Scenario: 用户手动触发（star）
- **WHEN** 客户端调用 `POST /api/jobs/{job_id}/trigger-step?step=professional_asr`
- **AND** 该步骤当前为 queued_conditional
- **THEN** MUST 将该步骤变为 queued，开始调度

#### Scenario: 策略自动触发
- **WHEN** conversation 满足自动触发条件（如 duration > 阈值）
- **THEN** Orchestrator MUST 自动将对应的 professional_asr 步骤激活

#### Scenario: 重复触发
- **WHEN** 步骤已为 queued 或更后续状态
- **THEN** MUST 返回幂等成功（不重复创建分片）

### Requirement: Orchestrator SHALL 按资源档位匹配步骤到 Worker
Orchestrator MUST 根据步骤类型的资源需求和 Worker 能力进行匹配。

#### Scenario: 资源匹配
- **WHEN** Worker 请求 lease 步骤
- **THEN** MUST 满足：Worker.capabilities 包含 step.type AND Worker.resource_profile >= step.min_profile AND Worker.available_slots > 0

#### Scenario: 优选档位
- **WHEN** 多个 Worker 满足最低要求
- **THEN** MUST 优先分配给 resource_profile 匹配 preferred_profile 的 Worker

#### Scenario: CPU 降级
- **WHEN** 无 GPU Worker 可用且 step.fallback_to_cpu=true
- **THEN** MUST 允许分配给 cpu-only Worker，记录 WARNING 日志

### Requirement: Orchestrator SHALL 处理步骤超时和重试
Orchestrator MUST 自动检测超时步骤并重新入队。

#### Scenario: 租约超时
- **WHEN** 步骤 status=leased 超过 step_lease_timeout_s 且无进度更新
- **THEN** MUST 重置 status=queued，retry_count += 1

#### Scenario: 最大重试
- **WHEN** retry_count >= max_retries
- **THEN** MUST 标记 status=failed

#### Scenario: Worker 离线重分配
- **WHEN** Worker 被标记为 offline 且有 leased/running 步骤
- **THEN** MUST 将 retryable 步骤重置为 queued，non-retryable 标记 failed

#### Scenario: 部分失败重跑
- **WHEN** fan-out 中部分分片失败
- **THEN** MUST 只重跑失败分片，已 succeeded 分片的产物保留

### Requirement: Orchestrator SHALL 保护外部服务调用
Orchestrator MUST 对 ASR 服务和 OpenRouter LLM 分别实施限流、熔断、重试。

#### Scenario: ASR 令牌桶限流
- **WHEN** 同时有多个 professional_asr 步骤就绪
- **THEN** MUST 限制同时 leased 的 ASR 步骤数不超过 asr_max_concurrent

#### Scenario: LLM 令牌桶限流
- **WHEN** 同时有多个 conversation_segmentation 步骤就绪
- **THEN** MUST 限制同时 leased 的 LLM 步骤数不超过 llm_max_concurrent

#### Scenario: 熔断
- **WHEN** 某 provider 连续 N 个步骤失败（N = circuit_breaker_threshold）
- **THEN** MUST 暂停该 provider 的步骤调度 circuit_breaker_cooldown_s 秒
- **THEN** 冷却后 MUST 半开探测（放行 1 个步骤），成功则恢复

#### Scenario: 指数退避
- **WHEN** 步骤返回 429 或 5xx
- **THEN** Worker MUST 以指数退避重试（1s, 2s, 4s, 8s...），上限 60s

### Requirement: Orchestrator SHALL 维护 Artifact 引用
Orchestrator MUST 管理步骤间的 artifact 传递，仅传 URI 不传文件内容。

#### Scenario: 产物注册
- **WHEN** 步骤完成并上报 output_artifacts
- **THEN** MUST 在 artifacts 表记录 artifact_id、step_id、name、uri、content_hash、size_bytes

#### Scenario: 产物传递
- **WHEN** 下游步骤就绪
- **THEN** MUST 将上游步骤的 output artifact URI 作为 input_artifacts 传给 Worker

#### Scenario: URI 格式
- **WHEN** Phase 1
- **THEN** artifact URI MUST 使用 `fs://` scheme
- **WHEN** Phase 2
- **THEN** artifact URI MUST 支持 `s3://` scheme，Worker 通过 StorageClient 自动路由

### Requirement: Orchestrator SHALL 计算 Job 级进度
Orchestrator MUST 根据步骤完成情况计算 job 整体进度。

#### Scenario: 进度计算
- **WHEN** 客户端查询 job 进度
- **THEN** progress MUST = succeeded_steps / total_steps（fan-out 按分片计数，queued_conditional 不计入分母直到被触发）

#### Scenario: current_step
- **WHEN** job 有 running 步骤
- **THEN** current_step MUST 返回当前正在执行的步骤 name
