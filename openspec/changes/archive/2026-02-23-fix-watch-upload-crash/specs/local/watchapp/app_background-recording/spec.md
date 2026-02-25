# Background Recording — Delta Spec

> spec.local.watchapp.app.background-recording

## MODIFIED Requirements

### Requirement: 强制中断后文件恢复
Watch App MUST 在启动时自动检测并恢复强制中断产生的临时录音文件。

#### Scenario: 检测临时文件
- **WHEN** App 启动时
- **THEN** MUST 扫描录音目录下所有以 `_` 开头的 `.aac` 文件（临时文件标记）
- **THEN** MUST 对每个临时文件执行 ADTS 完整性校验

#### Scenario: ADTS 完整性校验与截断恢复
- **WHEN** 检测到临时 ADTS 文件
- **THEN** MUST 调用 ADTSVerificationService.recoverADTSFile()
- **THEN** MUST 解析 ADTS 帧头（syncword 0xFFF），定位最后一个完整帧的结束位置
- **THEN** 如果文件尾部存在不完整帧，MUST 截断到最后完整帧位置
- **THEN** MUST 保留所有完整帧的原始比特流，不做任何转码
- **THEN** 恢复成功后将文件移动到正式目录（移除 `_` 前缀）

#### Scenario: 恢复失败处理
- **WHEN** ADTS 文件没有任何完整帧（完全损坏）
- **THEN** MUST 删除该文件并记录错误日志
- **THEN** MUST NOT 尝试转码或其他修复手段

#### Scenario: 历史 M4A 文件兼容
- **WHEN** 检测到临时 `.m4a` 文件（历史遗留）
- **THEN** MUST 使用 M4ARepairService 尝试修复（保留向后兼容）
- **THEN** 新录音 MUST 使用 ADTS 格式，不再产生 M4A 临时文件

#### Scenario: orphan recovery 完成后发布就绪状态
- **WHEN** fixOrphanedRecordings() 完成所有孤儿文件的处理
- **THEN** MUST 设置 RecordingViewModel.isInitialized = true
- **THEN** MUST 在主线程上更新该状态
- **THEN** 无论是否有孤儿文件，完成后都 MUST 设置 isInitialized = true

## ADDED Requirements

### Requirement: auto-record 延迟到初始化完成后
deep link 或 App Intent 触发的自动录音 MUST 等待 orphan recovery 完成后再启动。

#### Scenario: 初始化完成后立即开始录音
- **WHEN** handleAutoRecord() 被调用且 RecordingViewModel.isInitialized == true
- **THEN** MUST 正常启动录音（保持现有 0.3 秒 UI 就绪延迟）

#### Scenario: 初始化未完成时等待
- **WHEN** handleAutoRecord() 被调用且 RecordingViewModel.isInitialized == false
- **THEN** MUST 等待 isInitialized 变为 true
- **THEN** 等待方式：每 0.5 秒检查一次，最多等待 5 秒
- **THEN** 等待期间 MUST 记录 debug 日志 "handleAutoRecord: waiting for initialization..."

#### Scenario: 等待超时后强制开始
- **WHEN** handleAutoRecord() 等待 isInitialized 超过 5 秒仍为 false
- **THEN** MUST 强制开始录音（不再等待）
- **THEN** MUST 记录 warning 日志 "handleAutoRecord: initialization timeout, starting anyway"
