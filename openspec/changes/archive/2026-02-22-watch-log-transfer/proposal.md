## Why

Watch App 出现问题时，用户无法方便地将日志发送给开发者进行分析。当前日志只能在 Watch 小屏幕上查看，无法导出。需要通过 WatchConnectivity 将日志传输到 iPhone，在 iPhone 上查看并分享给开发者。

## What Changes

- Watch 端 `LogViewerView` 新增"发送日志到 iPhone"按钮，用户点击后将当前日期的日志文件通过 WatchConnectivity `transferFile` 发送到 iPhone
- Watch 端 `WatchSessionManager` 新增日志文件传输能力
- iPhone 端 `WatchConnectivityService` 新增接收 Watch 日志文件的处理逻辑，存储到本地
- iPhone 端新增 Watch 日志查看界面，支持查看收到的日志内容并通过系统分享功能发送

## Capabilities

### New Capabilities
- `local/watchapp/app_log-transfer`: Watch 端日志传输逻辑，通过 WatchConnectivity transferFile 将日志文件发送到 iPhone
- `local/watchapp/ui_log-viewer`: Watch 端日志查看界面，新增发送按钮和发送状态反馈
- `local/iosapp/app_watch-log-receiver`: iPhone 端接收 Watch 日志文件，存储到本地目录
- `local/iosapp/ui_watch-log-viewer`: iPhone 端 Watch 日志查看界面，展示日志内容并支持分享

### Modified Capabilities
_(无需修改现有 spec 的需求)_

## Impact

- **Watch 端代码**: `LogViewerView.swift`（新增发送按钮）、`WatchSessionManager.swift`（新增 transferFile 调用）
- **iPhone 端代码**: `WatchConnectivityService.swift`（新增 `didReceive` file 处理）、新增日志查看 View
- **依赖**: WatchConnectivity 框架（已在使用）
- **存储**: iPhone 端需要本地目录存放接收到的 Watch 日志文件
