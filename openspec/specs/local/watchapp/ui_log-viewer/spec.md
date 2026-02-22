# spec.local.watchapp.ui_log-viewer

> Watch 端日志查看界面，新增发送按钮和发送状态反馈

## ADDED Requirements

### Requirement: LogViewerView 新增发送按钮
LogViewerView SHALL 在界面中提供"发送到 iPhone"按钮，允许用户将当前日期的日志发送到 iPhone。

#### Scenario: 显示发送按钮
- **WHEN** 用户进入 LogViewerView 且当前日期有日志内容
- **THEN** 界面底部 MUST 显示"发送到 iPhone"按钮
- **THEN** 按钮 MUST 使用 SF Symbol `square.and.arrow.up` 图标
- **THEN** 按钮样式 MUST 与 Aura 主题一致（使用 AuraTheme 颜色）

#### Scenario: 无日志时隐藏发送按钮
- **WHEN** 当前日期无日志内容（logContent 为空）
- **THEN** 发送按钮 MUST 隐藏

### Requirement: 发送状态反馈
LogViewerView SHALL 在用户点击发送后显示状态反馈。

#### Scenario: 发送成功（已排队）
- **WHEN** 用户点击发送按钮且 transferFile 调用成功
- **THEN** 界面 MUST 显示短暂的成功提示（如 "已发送" 文字，2 秒后自动消失）
- **THEN** 按钮 MUST 在发送过程中显示为禁用状态，防止重复点击

#### Scenario: 发送失败
- **WHEN** 用户点击发送按钮但传输失败（session 不可用等）
- **THEN** 界面 MUST 显示短暂的失败提示（如 "发送失败" 文字，2 秒后自动消失）

#### Scenario: 发送中状态
- **WHEN** 用户点击发送按钮后正在处理
- **THEN** 按钮 MUST 显示为禁用状态
- **THEN** MUST 显示 ProgressView 指示正在处理
