## Context

Watch App 当前有完整的日志系统（`LogManager`）和日志查看界面（`LogViewerView`），按日期存储日志文件到本地 `Documents/logs/` 目录。但日志只能在 Watch 小屏幕上查看，无法导出给开发者分析问题。

现有 WatchConnectivity 通道已建立：
- Watch 端 `WatchSessionManager` 管理 WCSession，当前处理 auth token 接收和 intent 消息
- iPhone 端 `WatchConnectivityService` 管理 WCSession，当前处理 auth token 推送和录音状态消息

需要复用这条通道，新增日志文件传输能力。

## Goals / Non-Goals

**Goals:**
- 用户在 Watch 日志界面点击按钮，将当天日志发送到 iPhone
- iPhone 端接收并存储日志文件，提供查看和分享功能
- 传输可靠，即使 iPhone 当前不可达也能排队等待

**Non-Goals:**
- 不做自动日志同步（仅用户手动触发）
- 不做日志实时流式传输
- 不做日志压缩或加密（日志内容不含敏感数据）
- 不修改现有 LogManager 的日志记录逻辑

## Decisions

### D1: 使用 transferFile 而非 sendMessage

**选择**: `WCSession.transferFile(_:metadata:)` 传输日志文件

**理由**: 
- 日志文件可能较大（几十 KB ~ 几 MB），`sendMessage` 适合小数据量实时通信
- `transferFile` 支持后台传输，即使 iPhone 当前不可达也会排队，系统会在合适时机自动投递
- 与现有录音文件传输模式一致（arch spec 中已规定文件传输用 transferFile）

**替代方案**: `transferUserInfo` — 不适合，设计用于小量字典数据，不适合文件

### D2: Watch 端在 WatchSessionManager 中新增 transferLogFile 方法

**选择**: 在现有 `WatchSessionManager` 中添加日志传输方法，不新建 Service

**理由**:
- WatchSessionManager 已持有 WCSession 实例
- 日志传输逻辑简单（读取文件 + transferFile），不需要独立 Service
- 保持 Watch 端代码精简（arch spec 要求简化版 MVVM）

### D3: iPhone 端日志存储在 Documents/watch-logs/ 目录

**选择**: 接收到的日志文件存储在 `Documents/watch-logs/` 目录，保留原始文件名

**理由**:
- 与 Local First 原则一致，纯文件存储
- 文件名已包含日期信息（`hemory_YYYYMMDD.log`），天然去重
- 同名文件直接覆盖（用户可能多次发送同一天的日志，取最新版本）

### D4: iPhone 端日志查看入口放在 SettingsView 的设备区域

**选择**: 在 SettingsView 的 `deviceSection` 中新增 "Watch 日志" 入口

**理由**:
- 日志查看是调试功能，放在设置页合理
- deviceSection 已有 Watch 相关内容（蓝牙录音卡等设备管理）
- 不需要在主界面增加入口，避免干扰普通用户

### D5: 使用系统 ShareLink 分享日志

**选择**: iPhone 端日志查看界面使用 SwiftUI `ShareLink` 分享日志文件

**理由**:
- 系统原生分享，支持 AirDrop、邮件、消息、文件等多种方式
- 无需自建分享逻辑
- 用户可以选择最方便的方式发送给开发者

## Risks / Trade-offs

- **[日志文件大小]** → 日志保留 7 天，单日文件通常在几十 KB 级别，transferFile 完全能处理。若极端情况下文件过大，transferFile 也支持大文件后台传输。
- **[传输延迟]** → transferFile 不保证即时送达，系统会在合适时机传输。用户点击发送后给予"已排队"反馈即可，不需要等待传输完成。
- **[重复发送]** → 同名文件覆盖策略，不会产生重复文件堆积。
