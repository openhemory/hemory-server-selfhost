# Upload Status Display

> spec.local.watchapp.ui_upload-status-display

## Purpose

定义录音列表与播放详情页的 Vault 上传状态指示器显示逻辑，包括已上传、上传中、待上传三种状态的视觉表现与交互。

## ADDED Requirements

### Requirement: 录音列表显示上传状态指示器
录音列表中每一行 MUST 显示该录音的上传状态指示器，区分已上传、上传中、待上传三种状态。

#### Scenario: 已上传录音显示绿色对勾
- **WHEN** 录音的所有子录音均已成功上传到 Vault（不在 pendingUploads 队列中）
- **THEN** 列表行右侧显示绿色对勾图标（`checkmark.circle.fill`，颜色 `.green`）

#### Scenario: 上传中录音显示圆形进度条
- **WHEN** 录音的部分子录音已上传，部分仍在上传队列中
- **THEN** 列表行右侧显示圆形进度条，进度值为（已上传子录音数 / 总子录音数）
- **AND** 进度条颜色为 `.blue`

#### Scenario: 待上传录音显示橙色上传图标
- **WHEN** 录音的所有子录音均在上传队列中（尚未开始上传）
- **THEN** 列表行右侧显示橙色上传图标（`arrow.up.circle`，颜色 `.orange`）

### Requirement: 上传状态实时更新
上传状态指示器 MUST 随 VaultUploader 队列变化实时更新，无需用户手动刷新。

#### Scenario: 上传完成后图标自动切换
- **WHEN** 某录音从待上传变为已上传
- **THEN** 列表中该行的图标自动从待上传切换为已上传

### Requirement: 播放详情页显示当前录音组上传状态
播放详情页右下角 MUST 显示当前录音组的上传状态，包括进度条、绿色对勾或待上传图标。

#### Scenario: 录音组上传中显示圆形进度条
- **WHEN** 用户在详情页查看某录音组且该组部分子录音已上传、部分待上传
- **THEN** 右下角显示圆形进度条，进度值为（已上传子录音数 / 总子录音数）
- **AND** 进度条颜色为 `.blue`，不可点击

#### Scenario: 录音组已全部上传显示绿色对勾
- **WHEN** 用户在详情页查看某录音组且该组所有子录音已上传
- **THEN** 右下角显示绿色对勾（`checkmark.circle.fill`，颜色 `.green`），不可点击

#### Scenario: 录音组待上传显示橙色图标
- **WHEN** 用户在详情页查看某录音组且该组所有子录音均在队列中未开始上传
- **THEN** 右下角显示橙色上传图标（`arrow.up.circle` + "Pending"），可点击

### Requirement: 待上传状态支持手动重传
当详情页显示待上传状态时，用户 MUST 能够点击该状态区域手动触发重新上传整个录音组的所有子录音。

#### Scenario: 点击待上传状态触发重传
- **WHEN** 用户在详情页点击待上传状态区域（橙色上传图标）
- **THEN** 系统调用 VaultUploader 的重传 API，将该录音组的所有子录音文件重新加入上传队列
- **AND** 播放触觉反馈（`WKInterfaceDevice.current().play(.click)`）

#### Scenario: 已上传或上传中状态不可点击
- **WHEN** 详情页显示已上传状态（绿色对勾）或上传中状态（圆形进度条）
- **THEN** 该状态区域不响应点击事件

### Requirement: 上传进度计算基于录音组
系统 MUST 基于录音组（RecordingGroup）的所有子录音计算上传进度，而非单个子录音。

#### Scenario: 计算录音组上传进度
- **WHEN** 系统需要显示某录音组的上传状态
- **THEN** 遍历该组的 `allRecordings` 数组，统计不在 `VaultUploader.pendingUploads` 中的子录音数量
- **AND** 进度值 = 已上传子录音数 / 总子录音数
- **AND** 当进度值 = 1.0 时显示绿色对勾，0 < 进度值 < 1.0 时显示圆形进度条，进度值 = 0 时显示橙色上传图标

### Requirement: 认证失败时显示手动重新登录按钮
当上传因认证失败（session/token 失效）而暂停时，录音列表 MUST 在 Upload 按钮下方显示 "Re-login" 按钮，供用户手动触发重新登录。

#### Scenario: 认证失败显示 Re-login 按钮
- **WHEN** `VaultUploader.status` 为 `.failed(error: "Authentication failed")` 或 `.failed(error: "Not logged in")`
- **THEN** 录音列表的 Upload 按钮下方 MUST 显示红色 "Re-login" 按钮
- **AND** 按钮包含图标 `person.crop.circle.badge.exclamationmark` 和文字 "Re-login"
- **AND** 按钮样式为红色前景、红色半透明背景、红色边框

#### Scenario: 点击 Re-login 按钮弹出登录页
- **WHEN** 用户点击 "Re-login" 按钮
- **THEN** App MUST 弹出 `WatchAuthView` 登录 sheet，提示文字为"重新登录以恢复上传"
- **AND** 登录模式为完整登录（Tier 3，调用后端获取 token）
- **AND** 登录成功后 MUST 自动刷新上传状态并恢复上传队列

#### Scenario: 首次认证失败后禁用自动弹出登录
- **WHEN** 上传触发认证失败，且用户首次尝试重新登录也失败（登录 sheet 关闭但 token 仍无效）
- **THEN** App MUST 设置 `authAutoLoginDisabled = true`，后续 Upload 按钮点击 MUST NOT 自动弹出登录 sheet
- **AND** 用户只能通过手动点击 "Re-login" 按钮触发重新登录
- **AND** 登录成功后 MUST 重置 `authAutoLoginDisabled`，恢复正常上传流程
