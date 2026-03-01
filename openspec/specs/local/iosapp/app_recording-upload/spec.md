## ADDED Requirements

### Requirement: 录音完成后自动入队上传
iPhone 录音上传服务 SHALL 在录音完成后自动将文件加入上传队列。

#### Scenario: 录音完成入队
- **WHEN** 录音分段完成（`finalizeRecording()` 成功）
- **THEN** MUST 在后台线程调用上传入队
- **THEN** `convId` MUST 为 `"conv_" + sessionBaseFileName`（如 `conv_20260227_143000`）
- **THEN** `recordedAt` MUST 使用 `sessionStartTime`（会话开始时间），MUST NOT 使用录音结束时的 `Date()` 或 `recording.createdAt`
- **THEN** MUST 携带 `segmentIndex`、文件路径、文件大小、CRC32 校验和
- **THEN** MUST 按 `convId + segmentIndex` 去重，避免重复入队
- **THEN** MUST NOT 阻塞主线程

#### Scenario: 上传队列持久化
- **WHEN** 录音入队上传
- **THEN** MUST 将待上传列表持久化到 `pending_uploads.json`
- **THEN** App 重启后 MUST 自动恢复未完成的上传任务

### Requirement: 分块上传协议
iPhone 录音上传 SHALL 使用与 Watch App 一致的三步分块上传协议。

#### Scenario: 上传流程
- **WHEN** 开始上传一个录音文件
- **THEN** 第 1 步 MUST 调用 `POST /ingest/audio/init` 创建上传会话，获取 `upload_id`
- **THEN** 第 2 步 MUST 调用 `PUT /ingest/audio/chunk` 上传 256KB 分块，每块携带 CRC32
- **THEN** 第 3 步 MUST 调用 `POST /ingest/audio/complete` 完成上传，携带文件级 CRC32

#### Scenario: 最后一段标记
- **WHEN** 上传会话的最后一个 segment
- **THEN** MUST 设置 `isLastSegment = true`
- **THEN** 服务端收到后 MUST 触发会话处理流程

### Requirement: Vault 端点发现
iPhone 录音上传 SHALL 支持 LAN 优先的端点发现。

#### Scenario: LAN 优先上传
- **WHEN** 开始上传
- **THEN** MUST 从 Router 获取 Vault 端点列表
- **THEN** MUST 优先探测 LAN 端点（`GET /health`，2 秒超时）
- **THEN** LAN 可达时 MUST 使用 LAN 端点上传
- **THEN** LAN 不可达时 MUST 回退到 tunnel 端点

#### Scenario: 端点缓存
- **WHEN** 成功获取 Vault 端点
- **THEN** MUST 缓存 5 分钟，避免频繁查询

### Requirement: Wi-Fi Only 上传模式
iPhone 录音上传 SHALL 支持仅 Wi-Fi 上传模式。

#### Scenario: Wi-Fi Only 开关
- **WHEN** `UserDefaults["wifiOnlyUpload"] = true`
- **THEN** MUST 仅在 Wi-Fi 网络下执行上传
- **THEN** 蜂窝网络下 MUST 暂停上传队列

#### Scenario: 手动覆盖蜂窝上传
- **WHEN** 用户在录音列表中手动触发上传且当前为蜂窝网络
- **THEN** MUST 设置 `allowCellularOnce = true` 临时允许本次上传
- **THEN** 本次上传完成后 MUST 恢复 Wi-Fi Only 限制

### Requirement: 上传重试与错误处理
iPhone 录音上传 SHALL 支持自动重试和错误恢复。

#### Scenario: 自动重试
- **WHEN** 上传失败（网络错误、服务端错误）
- **THEN** MUST 使用指数退避重试，最多 10 次
- **THEN** 网络恢复时 MUST 重置所有项目的重试计数

#### Scenario: 认证失败处理
- **WHEN** 上传返回 401 错误
- **THEN** MUST 触发 token 刷新
- **THEN** 刷新成功后 MUST 重试上传
- **THEN** 刷新失败后 MUST 暂停上传队列

#### Scenario: 网络状态监控
- **WHEN** 上传服务启动
- **THEN** MUST 使用 `NWPathMonitor` 监控网络状态变化
- **THEN** 网络恢复时 MUST 自动恢复上传队列
- **THEN** 上传队列为空时 MUST 停止网络监控

### Requirement: 上传状态追踪
iPhone 录音上传 SHALL 提供上传状态供 UI 展示。

#### Scenario: 上传状态查询
- **WHEN** 录音列表视图请求上传状态
- **THEN** MUST 返回每个录音文件的上传状态（pending / uploading / uploaded / failed）
- **THEN** uploading 状态 MUST 包含上传进度百分比

#### Scenario: 上传状态同步
- **WHEN** App 启动或网络恢复
- **THEN** MUST 调用 `syncUploadStatus()` 与服务端对账
- **THEN** 服务端已确认的文件 MUST 标记为 uploaded
- **THEN** 服务端缺失的文件 MUST 重新入队上传

### Requirement: 会话终结
iPhone 录音上传 SHALL 支持会话终结通知。

#### Scenario: 用户放弃恢复时终结会话
- **WHEN** 用户在中断警告中点击"停止录音"放弃恢复
- **THEN** MUST 调用 `POST /ingest/audio/{userId}/{baseName}/finalize` 通知服务端会话结束
- **THEN** 服务端 MUST 开始处理已上传的分段
