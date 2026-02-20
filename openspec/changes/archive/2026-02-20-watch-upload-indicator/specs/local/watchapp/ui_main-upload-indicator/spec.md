# Main Upload Indicator

> spec.local.watchapp.ui_main-upload-indicator

## Purpose

定义 Watch 主界面左下角的 3 方块上传状态指示器，提供录音上传状态的即时可见性，包括进度、成功、失败三种状态的视觉表现。

## ADDED Requirements

### Requirement: 主界面显示 3 方块上传状态指示器
Watch 主界面（BreathingAuraView）左下角 MUST 显示一个由 3 个横向排列的方块组成的上传状态指示器。

#### Scenario: 指示器显示在左下角
- **WHEN** 用户在主界面（BreathingAuraView）
- **THEN** 左下角显示 3 个横向排列的方块（每个方块尺寸 12x8pt，间距 4pt）
- **AND** 指示器背景为半透明黑色（opacity 0.3），圆角 6pt，内边距 6pt

#### Scenario: 指示器不遮挡时长显示
- **WHEN** 主界面显示录音时长文字
- **THEN** 指示器位于时长文字左侧，保持至少 12pt 的左边距和 8pt 的底边距
- **AND** 指示器与时长文字不重叠

### Requirement: 方块颜色根据上传状态动态变化
指示器的 3 个方块 MUST 根据当前上传状态显示不同颜色：绿色表示已上传，红色表示失败，灰色表示待上传。

#### Scenario: 无上传任务时显示全绿
- **WHEN** 系统无待上传任务（`VaultUploader.pendingSegments + uploadedSegments == 0`）
- **THEN** 3 个方块全部显示绿色（opacity 0.9）

#### Scenario: 部分上传完成显示进度
- **WHEN** 系统有上传任务且部分已完成（0 < 进度 < 100%）
- **THEN** 根据进度百分比计算填充的绿色方块数量：`ceil(progress * 3)`
- **AND** 已完成的方块显示绿色（opacity 0.9），未完成的方块显示灰色（opacity 0.3）

#### Scenario: 全部上传完成显示全绿
- **WHEN** 所有上传任务完成（进度 = 100%）
- **THEN** 3 个方块全部显示绿色（opacity 0.9）

#### Scenario: 任何上传失败显示全红
- **WHEN** 任何录音组中存在上传失败的录音（`RecordingViewModel.recordingGroups` 中任一 `recording.uploadStatus == .failed`）
- **THEN** 3 个方块全部显示红色（opacity 0.9）
- **AND** 失败状态优先级高于进度状态

### Requirement: 正在上传时显示动态效果
当前正在上传文件时，对应进度的方块 MUST 显示视觉反馈，表示"进行中"状态。

#### Scenario: 上传中方块降低透明度
- **WHEN** 系统正在上传文件（`VaultUploader.currentUploadFileName != nil`）
- **THEN** 当前进度对应的方块（最后一个绿色方块）透明度降低至 0.6
- **AND** 其他已完成方块保持 0.9 透明度

### Requirement: 指示器实时响应状态变化
指示器 MUST 监听 `VaultUploader` 和 `RecordingViewModel` 的状态变化，自动更新显示，无需用户手动刷新。

#### Scenario: 上传完成后自动更新
- **WHEN** 某个文件上传完成（`VaultUploader.uploadedSegments` 增加）
- **THEN** 指示器自动增加绿色方块数量，无需用户操作

#### Scenario: 上传失败后自动变红
- **WHEN** 某个文件上传失败（`recording.uploadStatus` 变为 `.failed`）
- **THEN** 指示器自动将所有方块变为红色

### Requirement: 指示器不支持交互
指示器 MUST 仅作为状态显示，不响应用户点击或手势操作。

#### Scenario: 点击指示器无响应
- **WHEN** 用户点击或触摸指示器区域
- **THEN** 指示器不响应，不触发任何操作
- **AND** 用户可以通过上滑手势进入录音列表查看详细上传状态

### Requirement: 进度计算基于总任务数
指示器的进度 MUST 基于所有上传任务的总数计算，而非单个录音组。

#### Scenario: 计算整体上传进度
- **WHEN** 系统需要显示上传进度
- **THEN** 进度 = `VaultUploader.uploadedSegments / (uploadedSegments + pendingSegments)`
- **AND** 方块数量 = `ceil(进度 * 3)`，确保有任何进度时至少显示 1 个绿块
