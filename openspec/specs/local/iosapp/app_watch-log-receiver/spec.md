# spec.local.iosapp.app_watch-log-receiver

> iPhone 端接收 Watch 日志文件，存储到本地目录

## ADDED Requirements

### Requirement: iPhone 端接收 Watch 日志文件
WatchConnectivityService SHALL 处理从 Watch 传输过来的日志文件，存储到本地 `Documents/watch-logs/` 目录。

#### Scenario: 接收日志文件
- **WHEN** iPhone 端 `session(_:didReceive:)` 收到 WCSessionFile
- **THEN** iPhone MUST 检查 file.metadata 中 `type` 字段是否为 `"watchLog"`
- **THEN** iPhone MUST 对 metadata 中的 `filename` 进行安全校验（见文件名校验场景）
- **THEN** iPhone MUST 将文件从临时路径移动到 `Documents/watch-logs/` 目录
- **THEN** 目标文件名 MUST 使用校验后的安全文件名

#### Scenario: 文件名安全校验
- **WHEN** 收到 metadata 中的 `filename` 字段
- **THEN** iPhone MUST 取路径最后一段（`lastPathComponent`），防止 `../` 路径穿越
- **THEN** iPhone MUST 只允许字母、数字、下划线、连字符、点号字符
- **THEN** iPhone MUST 验证文件名非空且以 `.log` 结尾
- **THEN** iPhone MUST 二次确认目标路径仍在 `watch-logs` 目录内（防御性检查）
- **THEN** 校验失败时 MUST 拒绝该文件并打印日志

#### Scenario: 同名文件覆盖
- **WHEN** `Documents/watch-logs/` 中已存在同名日志文件
- **THEN** iPhone MUST 使用 `FileManager.replaceItemAt` 原子替换旧文件，避免先删后移导致数据丢失

#### Scenario: 新文件写入
- **WHEN** `Documents/watch-logs/` 中不存在同名日志文件
- **THEN** iPhone MUST 使用 `FileManager.moveItem` 将文件移动到目标路径

#### Scenario: 非日志文件忽略
- **WHEN** 收到的文件 metadata 中 `type` 不是 `"watchLog"` 或无 `type` 字段
- **THEN** iPhone MUST 不做日志相关处理（交给其他逻辑处理）

### Requirement: Watch 日志目录管理
WatchConnectivityService SHALL 管理 `Documents/watch-logs/` 目录。

#### Scenario: 目录自动创建
- **WHEN** 首次接收 Watch 日志文件且 `watch-logs` 目录不存在
- **THEN** iPhone MUST 自动创建 `Documents/watch-logs/` 目录

#### Scenario: 日志文件清理
- **WHEN** `watch-logs` 目录中的日志文件超过 30 天
- **THEN** iPhone MAY 在接收新文件时清理超过 30 天的旧文件

### Requirement: 接收通知
WatchConnectivityService SHALL 在成功接收日志文件后发送通知。

#### Scenario: 发送接收通知
- **WHEN** 日志文件成功存储到本地
- **THEN** iPhone MUST 发送 `Notification.Name.watchLogReceived` 通知
- **THEN** 通知 userInfo MUST 包含 `{ "filename": "<filename>", "date": "<YYYYMMDD>" }`
