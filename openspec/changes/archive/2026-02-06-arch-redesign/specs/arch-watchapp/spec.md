## ADDED Requirements

### Requirement: 技术栈约束
Watch App SHALL 使用以下技术栈：
- 语言：Swift 5.9+
- UI 框架：SwiftUI + WatchKit
- 最低系统：watchOS 10.0+
- 架构模式：MVVM（简化版，无 Clean Architecture）
- 并发模型：Swift Concurrency (async/await)

#### Scenario: Swift 版本检查
- **WHEN** 编写新的 Watch App 代码
- **THEN** MUST 使用 Swift 5.9+ 语法特性

#### Scenario: 架构简化
- **WHEN** Watch App 需要访问数据
- **THEN** MAY 直接在 ViewModel 中调用 Service，无需 UseCase 层

### Requirement: 资源限制约束
Watch App SHALL 遵循 watchOS 资源限制：
- 内存使用 MUST 控制在 50MB 以内
- 后台任务 MUST 使用 ExtendedRuntimeSession
- 单次录音 MUST 在 55 分钟内自动切分
- 文件操作 MUST 异步执行，避免阻塞 UI

#### Scenario: 长时间录音
- **WHEN** 录音时长接近 55 分钟
- **THEN** MUST 自动切分并开始新片段

#### Scenario: 内存监控
- **WHEN** 内存使用接近限制
- **THEN** MUST 释放非必要资源，优先保证录音功能

### Requirement: 后台任务约束
Watch App 后台录音 SHALL 遵循以下约束：
- MUST 使用 ExtendedRuntimeSession 维持后台运行
- MUST 监听 session 过期事件并优雅处理
- MUST 在 session 即将过期前保存当前录音
- MUST NOT 在后台执行非录音相关的重计算

#### Scenario: Session 过期处理
- **WHEN** ExtendedRuntimeSession 即将过期
- **THEN** MUST 保存当前录音片段，准备切换到新 session

#### Scenario: 后台任务限制
- **WHEN** 在后台运行
- **THEN** MUST NOT 执行音频处理、网络请求等重操作

### Requirement: 与 iOS 通信约束
Watch App 与 iOS App 通信 SHALL 遵循以下约束：
- 文件传输 MUST 使用 WCSession.transferFile
- 消息传递 MUST 使用 WCSession.sendMessage（前台）或 transferUserInfo（后台）
- 传输数据 MUST 包含 CRC32 校验
- 接收端 MUST 发送 ACK 确认

#### Scenario: 文件传输
- **WHEN** 需要传输录音文件到 iOS
- **THEN** MUST 使用 transferFile，包含 metadata（recordingID, crc32, duration）

#### Scenario: ACK 确认
- **WHEN** iOS 端成功接收文件
- **THEN** MUST 发送 ACK 消息，Watch 端收到后标记为 synced

### Requirement: 文件管理约束
Watch App 本地文件 SHALL 遵循以下约束：
- 录音文件 MUST 存储在 Documents 目录
- 文件名格式：`rec_YYYYMMDD_HHmmss_NNN.m4a`（NNN 为片段序号）
- 临时文件 MUST 在传输完成后清理
- MUST 保留未同步文件直到收到 ACK

#### Scenario: 文件命名
- **WHEN** 创建新的录音文件
- **THEN** MUST 使用 `rec_YYYYMMDD_HHmmss_NNN.m4a` 格式命名

#### Scenario: 文件清理
- **WHEN** 收到 iOS 端的 ACK 确认
- **THEN** MAY 删除已同步的本地文件以释放空间

### Requirement: UI 约束
Watch App UI SHALL 遵循以下约束：
- 录音界面 MUST 显示呼吸光环动画
- 时长显示 MUST 实时更新
- 停止操作 MUST 使用长按手势（防误触）
- 界面 MUST 支持 Always-On Display

#### Scenario: 录音界面
- **WHEN** 用户进入录音界面
- **THEN** MUST 显示呼吸光环、时长、停止提示

#### Scenario: 防误触
- **WHEN** 用户想要停止录音
- **THEN** MUST 长按 2 秒以上才能停止

### Requirement: 错误恢复约束
Watch App SHALL 具备错误恢复能力：
- 录音中断 MUST 自动恢复或保存已录制内容
- 传输失败 MUST 自动重试（最多 5 次）
- 崩溃恢复 MUST 能够找回未完成的录音

#### Scenario: 录音中断恢复
- **WHEN** 录音因系统原因中断
- **THEN** MUST 保存已录制内容，并在可能时自动恢复

#### Scenario: 传输重试
- **WHEN** 文件传输失败
- **THEN** MUST 自动重试，最多 5 次，使用指数退避

### Requirement: Agent 检查清单
Agent 在实现 Watch App 代码前 SHALL 检查：
- [ ] 使用 Swift 5.9+ 语法
- [ ] 内存使用控制在 50MB 以内
- [ ] 后台任务使用 ExtendedRuntimeSession
- [ ] 录音 55 分钟自动切分
- [ ] 文件传输包含 CRC32 校验
- [ ] 文件命名符合规范
- [ ] UI 支持 Always-On Display
- [ ] 具备错误恢复能力

#### Scenario: 代码审查
- **WHEN** Agent 完成 Watch App 代码实现
- **THEN** MUST 逐项检查清单，确保全部通过
