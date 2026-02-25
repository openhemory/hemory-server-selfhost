# Vault Audio Upload — Delta Spec

> spec.local.watchapp.inf.vault-audio-upload

## MODIFIED Requirements

### Requirement: 上传前文件校验
上传前系统 MUST 校验待上传文件存在且可读。

#### Scenario: 文件不存在时跳过上传
- **WHEN** 上传触发时发现文件不存在或不可读
- **THEN** MUST 从队列中永久移除该任务
- **THEN** MUST 持久化更新后的队列
- **THEN** MUST 记录警告日志

#### Scenario: 文件损坏时跳过上传
- **WHEN** 文件存在但无法读取或大小为 0
- **THEN** MUST 从队列中永久移除该任务
- **THEN** MUST 持久化更新后的队列
- **THEN** MUST 记录错误日志

### Requirement: 幂等性保证
上传队列 MUST 以 conv_id + segment_index 去重，避免重复上传。

#### Scenario: 同一文件重复失败只保留一个队列项
- **WHEN** 同一 conv_id + segment_index 的文件连续上传失败
- **THEN** 队列中仅保留一个对应任务
- **THEN** MUST 更新该任务的重试次数和最后尝试时间

#### Scenario: 已上传成功的文件不再重复上传
- **WHEN** 队列中的任务上传成功
- **THEN** MUST 从队列中移除该任务
- **THEN** MUST 更新持久化存储

#### Scenario: 正在上传的文件不被并发处理
- **WHEN** 同一 deduplicationKey 的文件已在上传中（processingKeys 包含该 key）
- **THEN** MUST 跳过该项，不发起新的上传请求
- **THEN** MUST 记录 warning 日志

### Requirement: App 生命周期自动触发上传同步
系统 MUST 在 App 进入前台时自动触发上传状态同步和队列处理，确保后台上传正常工作。

#### Scenario: App 启动时自动触发同步
- **WHEN** App 启动且 scenePhase 变为 .active
- **THEN** MUST 检查是否有有效 JWT token
- **THEN** MUST 检查是否正在录音（录音中不触发）
- **THEN** MUST 调用 syncUploadStatus()（受节流保护，5 秒最小间隔）
- **THEN** MUST 在 syncUploadStatus() 完成后调用 forceRetryAll()

#### Scenario: 从后台返回前台时自动触发同步
- **WHEN** App 从后台返回前台且 scenePhase 变为 .active
- **THEN** MUST 检查是否有有效 JWT token
- **THEN** MUST 检查是否正在录音（录音中不触发）
- **THEN** MUST 调用 syncUploadStatus()（受节流保护，5 秒最小间隔）
- **THEN** MUST 在 syncUploadStatus() 完成后调用 forceRetryAll()

#### Scenario: 录音中不触发自动同步
- **WHEN** scenePhase 变为 .active 但正在录音
- **THEN** MUST NOT 触发上传同步，避免干扰录音

#### Scenario: 短时间内多次 active 事件合并
- **WHEN** scenePhase 在短时间内（< 5 秒）多次变为 .active（如 deep link 触发）
- **THEN** syncUploadStatus() 节流机制 MUST 确保只执行一次
- **THEN** 后续调用 MUST 被跳过并记录 debug 日志
