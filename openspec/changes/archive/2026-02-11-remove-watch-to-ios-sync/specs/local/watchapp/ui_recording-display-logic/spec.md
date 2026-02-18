# Recording Display Logic (delta)

> spec.local.watchapp.ui.recording-display-logic — 移除同步状态显示

## REMOVED Requirements

### Requirement: 15 分钟上传不得影响子录音拆分
**Reason**: 此需求描述的是旧的 Azure 15 分钟上传与子录音拆分的隔离约束。Azure 上传已被 VaultUploader 替代，且 VaultUploader 在录音完成后才上传，不存在录音中触发上传的场景。
**Migration**: VaultUploader 在 `finalizeRecording` / `enqueueCompletedSegment` 时入队上传，不干扰录音进行中的分段逻辑。

## ADDED Requirements

### Requirement: 录音列表不显示同步状态
录音列表 MUST NOT 显示任何与 iPhone 同步相关的状态图标或文字。

#### Scenario: 列表条目无同步图标
- **WHEN** 用户查看录音列表
- **THEN** 每条录音仅显示时间、时长、子录音数量，MUST NOT 显示 checkmark 或 arrow 同步图标

### Requirement: 播放详情页无同步功能
播放详情页 MUST NOT 包含同步按钮、同步进度环或任何与 iPhone 同步相关的 UI 元素。

#### Scenario: 详情页中心按钮为纯播放
- **WHEN** 用户打开录音详情页
- **THEN** 中心按钮 MUST 仅用于播放/暂停当前子录音
- **THEN** MUST NOT 显示同步进度环或同步状态文字
