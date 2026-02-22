# spec.local.iosapp.ui_watch-log-viewer

> iPhone 端 Watch 日志查看界面，展示日志内容并支持分享

## ADDED Requirements

### Requirement: Watch 日志查看入口
SettingsView SHALL 在设备区域（deviceSection）提供 Watch 日志查看入口。

#### Scenario: 显示入口
- **WHEN** 用户进入设置页面
- **THEN** 设备区域 MUST 显示 "Watch 日志" 入口行
- **THEN** 入口 MUST 使用 SF Symbol `doc.text.magnifyingglass` 图标
- **THEN** 入口 MUST 显示已接收的日志文件数量作为副标题（如 "3 份日志"）

#### Scenario: 无日志时显示
- **WHEN** `Documents/watch-logs/` 目录为空或不存在
- **THEN** 入口副标题 MUST 显示 "暂无日志"

### Requirement: Watch 日志列表界面
WatchLogListView SHALL 展示所有已接收的 Watch 日志文件列表。

#### Scenario: 显示日志列表
- **WHEN** 用户点击 "Watch 日志" 入口
- **THEN** MUST 展示 `Documents/watch-logs/` 目录下所有 `.log` 文件
- **THEN** 列表 MUST 按日期降序排列（最新的在最上面）
- **THEN** 每行 MUST 显示日期（从文件名解析）和文件大小

#### Scenario: 空列表
- **WHEN** 无已接收的日志文件
- **THEN** MUST 显示空状态提示："暂无 Watch 日志，请在 Watch 日志界面点击发送"

#### Scenario: 自动刷新列表
- **WHEN** iPhone 接收到新的 Watch 日志文件（收到 `watchLogReceived` 通知）
- **THEN** WatchLogListView MUST 自动重新加载日志列表
- **THEN** 新接收的日志文件 MUST 立即显示在列表中

### Requirement: Watch 日志详情界面
WatchLogDetailView SHALL 展示单个日志文件的完整内容。

#### Scenario: 显示日志内容
- **WHEN** 用户点击列表中的某个日志文件
- **THEN** MUST 以等宽字体显示日志文件的完整文本内容
- **THEN** ERROR 级别日志行 MUST 以红色显示
- **THEN** WARN 级别日志行 MUST 以橙色显示
- **THEN** 其他日志行 MUST 以白色/默认色显示

#### Scenario: 分享日志文件
- **WHEN** 用户在日志详情界面
- **THEN** 界面 MUST 提供分享按钮（使用 SwiftUI ShareLink）
- **THEN** 分享 MUST 将原始 `.log` 文件作为附件分享
- **THEN** 用户可通过 AirDrop、邮件、消息等系统分享方式发送

#### Scenario: 删除日志文件
- **WHEN** 用户在日志列表界面左滑某个日志文件
- **THEN** MUST 显示删除选项
- **THEN** 确认删除后 MUST 从本地删除该文件并刷新列表
