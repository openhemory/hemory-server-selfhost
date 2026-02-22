# spec.local.watchapp.app_log-transfer

> Watch 端日志传输逻辑，通过 WatchConnectivity transferFile 将日志文件发送到 iPhone

## ADDED Requirements

### Requirement: Watch 端发送日志文件到 iPhone
WatchSessionManager SHALL 提供日志文件传输方法，通过 `WCSession.transferFile` 将指定日期的日志文件发送到 iPhone。

#### Scenario: 发送当天日志文件
- **WHEN** 用户在 LogViewerView 点击"发送到 iPhone"按钮
- **THEN** Watch MUST 读取当前选中日期的日志文件（通过 `LogManager.getLogFileURL(for:)`）
- **THEN** Watch MUST 调用 `WCSession.default.transferFile(_:metadata:)` 发送文件
- **THEN** metadata MUST 包含 `{ "type": "watchLog", "date": "YYYYMMDD", "filename": "hemory_YYYYMMDD.log" }`

#### Scenario: 日志文件不存在
- **WHEN** 用户尝试发送某天的日志但该日期无日志文件
- **THEN** Watch MUST 返回失败状态，不调用 transferFile
- **THEN** Watch MUST 记录 WARNING 日志："No log file for date: YYYYMMDD"

#### Scenario: WCSession 未激活
- **WHEN** WCSession 未激活或不可用
- **THEN** Watch MUST 返回失败状态
- **THEN** Watch MUST 记录 ERROR 日志："WCSession not available for log transfer"

### Requirement: 传输状态反馈
WatchSessionManager SHALL 提供日志传输的状态回调，供 UI 层显示反馈。

#### Scenario: 传输已排队
- **WHEN** `transferFile` 调用成功
- **THEN** Watch MUST 返回成功状态表示文件已排队传输
- **THEN** 状态 MUST 为枚举值：`.queued`

#### Scenario: 传输失败
- **WHEN** `transferFile` 调用失败（session 不可用或文件不存在）
- **THEN** Watch MUST 返回失败状态
- **THEN** 状态 MUST 为枚举值：`.failed(reason: String)`
