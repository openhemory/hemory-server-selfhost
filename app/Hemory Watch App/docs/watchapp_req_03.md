# 全局日志管理系统

## 概述

实现一个全局日志管理系统，将所有操作日志保存到每日日志文件中，并自动同步到 iCloud Drive，支持在 Settings 中查看日志。

## 功能需求

### 1. 日志管理器 (LogManager)

- **单例模式**：全局访问 `LogManager.shared`
- **日志级别**：`debug`, `info`, `warning`, `error`
- **每日文件**：按日期存储，格式 `hemory_YYYYMMDD.log`
- **自动清理**：保留最近 7 天的日志文件
- **线程安全**：使用串行队列确保写入安全
- **iCloud 同步**：自动将日志文件同步到 iCloud Drive

### 2. iCloud 同步

#### 存储位置
- **本地**：`Documents/logs/hemory_YYYYMMDD.log`
- **iCloud**：`iCloud Drive/Hemory/logs/hemory_YYYYMMDD.log`

#### 同步策略
- 日志写入时同时写入本地和 iCloud
- 使用 `FileManager.default.ubiquityIdentityToken` 检查 iCloud 可用性
- 使用 `NSFileCoordinator` 确保文件写入安全
- 网络不可用时仅写入本地，下次启动时同步

#### 权限配置
Watch App 需要添加以下 entitlements：
```xml
<key>com.apple.developer.icloud-container-identifiers</key>
<array>
    <string>iCloud.app.hemory</string>
</array>
<key>com.apple.developer.icloud-services</key>
<array>
    <string>CloudDocuments</string>
</array>
<key>com.apple.developer.ubiquity-container-identifiers</key>
<array>
    <string>iCloud.app.hemory</string>
</array>
```

### 3. 日志格式

```
[2025-01-29 14:30:25.123] [INFO] [Recording] Started recording: 20250129_143025.m4a
[2025-01-29 14:30:25.456] [ERROR] [Azure] Upload failed: Network unavailable
```

格式：`[时间戳] [级别] [模块] 消息`

### 3. 日志记录点

需要在以下位置添加日志：

#### 录音模块 (RecordingViewModel)
- 开始录音
- 暂停/恢复录音
- 停止录音
- Segment 切分
- 音频中断处理
- 错误情况

#### Azure 上传模块 (AzureBlobUploader)
- 开始流式上传
- Segment 上传开始/成功/失败
- 网络状态变化
- 离线缓存操作
- 重试操作

#### 同步模块 (WatchSessionManager)
- 同步开始/完成/失败
- 文件传输进度

#### 存储模块 (StorageManager)
- 文件创建/删除
- 存储空间检查

#### 其他
- App 启动/进入后台
- ExtendedRuntime 会话状态
- 电池状态变化

### 4. Settings 日志查看界面

#### LogViewerView
- 显示当前日期的日志
- 左右滑动或按钮切换日期（今天/昨天）
- 日志内容可滚动查看
- 错误日志高亮显示（红色）
- 警告日志高亮显示（橙色）

#### 分享功能
- AirDrop 分享当前日志文件
- 使用 `ShareLink` 或 `UIActivityViewController`

### 5. UI 设计

```
┌─────────────────────────────┐
│  ← Logs          📤 Share   │
├─────────────────────────────┤
│  ◀ Yesterday │ Today ▶      │
├─────────────────────────────┤
│ [14:30:25] INFO Recording   │
│ Started recording...        │
│                             │
│ [14:30:26] ERROR Azure      │
│ Upload failed: Network...   │
│                             │
│ [14:45:00] INFO Recording   │
│ Segment 0 uploaded          │
│                             │
│         ...                 │
└─────────────────────────────┘
```

## 技术实现

### 文件结构

```
Hemory Watch App/
├── Services/
│   └── LogManager.swift      # 日志管理器
├── Views/
│   └── LogViewerView.swift   # 日志查看界面
```

### 日志存储位置

```
Documents/
└── logs/
    ├── hemory_20250129.log
    ├── hemory_20250128.log
    └── hemory_20250127.log
```

### API 设计

```swift
// 日志级别
enum LogLevel: String {
    case debug = "DEBUG"
    case info = "INFO"
    case warning = "WARN"
    case error = "ERROR"
}

// 日志模块
enum LogModule: String {
    case app = "App"
    case recording = "Recording"
    case azure = "Azure"
    case sync = "Sync"
    case storage = "Storage"
    case runtime = "Runtime"
    case network = "Network"
}

// 日志管理器
class LogManager {
    static let shared = LogManager()
    
    func log(_ level: LogLevel, module: LogModule, _ message: String)
    func debug(_ module: LogModule, _ message: String)
    func info(_ module: LogModule, _ message: String)
    func warning(_ module: LogModule, _ message: String)
    func error(_ module: LogModule, _ message: String)
    
    func getLogContent(for date: Date) -> String?
    func getLogFileURL(for date: Date) -> URL?
    func getAvailableLogDates() -> [Date]
}

// 便捷全局函数
func Log(_ message: String, level: LogLevel = .info, module: LogModule = .app)
```

### 使用示例

```swift
// 在代码中使用
LogManager.shared.info(.recording, "Started recording: \(fileName)")
LogManager.shared.error(.azure, "Upload failed: \(error.localizedDescription)")

// 或使用便捷函数
Log("App launched", module: .app)
Log("Network unavailable", level: .warning, module: .network)
```

## 实现步骤

1. 创建 `LogManager.swift` - 日志管理器核心
2. 创建 `LogViewerView.swift` - 日志查看界面
3. 修改 `AuraSettingsView.swift` - 添加日志入口
4. 在各模块中添加日志调用
5. 测试日志记录和查看功能

## 注意事项

1. **性能**：日志写入使用异步队列，避免阻塞主线程
2. **存储**：自动清理 7 天前的日志，避免占用过多空间
3. **隐私**：不记录敏感信息（如 Azure 密钥）
4. **watchOS 限制**：AirDrop 在 watchOS 上通过 `ShareLink` 实现
