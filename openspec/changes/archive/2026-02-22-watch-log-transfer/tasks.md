## 1. Watch 端日志传输逻辑

- [x] 1.1 在 `WatchSessionManager` 中新增 `LogTransferStatus` 枚举（`.queued`, `.failed(reason:)`）
- [x] 1.2 在 `WatchSessionManager` 中新增 `transferLogFile(for date: Date)` 方法，读取日志文件并调用 `WCSession.transferFile` 发送，metadata 包含 `type: "watchLog"`, `date`, `filename`
- [x] 1.3 处理 session 未激活和日志文件不存在的错误情况，返回对应的失败状态

## 2. Watch 端 LogViewerView 发送按钮

- [x] 2.1 在 `LogViewerView` 底部新增"发送到 iPhone"按钮（`square.and.arrow.up` 图标），仅在有日志内容时显示
- [x] 2.2 新增 `@State` 变量管理发送状态（idle / sending / success / failed），按钮在 sending 状态时禁用并显示 ProgressView
- [x] 2.3 发送成功/失败后显示短暂文字提示，2 秒后自动消失

## 3. iPhone 端接收日志文件

- [x] 3.1 在 `WatchConnectivityService` 中实现 `session(_:didReceive:)` 代理方法，检查 metadata `type == "watchLog"`
- [x] 3.2 创建 `Documents/watch-logs/` 目录（如不存在），将接收到的文件移动到该目录，同名文件覆盖
- [x] 3.3 新增 `Notification.Name.watchLogReceived` 通知，接收成功后发送
- [x] 3.4 接收新文件时清理超过 30 天的旧日志文件

## 4. iPhone 端 Watch 日志查看界面

- [x] 4.1 新建 `WatchLogListView`，读取 `Documents/watch-logs/` 目录下所有 `.log` 文件，按日期降序展示列表（日期 + 文件大小）
- [x] 4.2 新建 `WatchLogDetailView`，以等宽字体展示日志内容，ERROR 行红色、WARN 行橙色
- [x] 4.3 在 `WatchLogDetailView` 中添加 ShareLink 按钮，分享原始 `.log` 文件
- [x] 4.4 在 `WatchLogListView` 中支持左滑删除日志文件
- [x] 4.5 在 `SettingsView` 的 `deviceSection` 中新增 "Watch 日志" 入口行，显示已接收日志数量，点击跳转到 `WatchLogListView`
