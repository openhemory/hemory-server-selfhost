## ADDED Requirements

### Requirement: 错误处理原则
系统 SHALL 采用统一的错误处理模式，所有端点 MUST 遵循以下原则：
- 错误 MUST 包含错误码、错误消息、可选的调试信息
- 错误 MUST NOT 暴露内部实现细节给最终用户
- 错误日志 MUST 包含足够的上下文信息用于调试

#### Scenario: 错误响应格式
- **WHEN** 系统发生错误
- **THEN** 返回结构化错误，包含 code、message 字段

#### Scenario: 敏感信息保护
- **WHEN** 错误涉及敏感信息（如数据库连接、内部路径）
- **THEN** 错误消息 MUST NOT 包含敏感信息，仅记录到内部日志

### Requirement: 日志规范
所有端点 SHALL 采用统一的日志规范：
- 日志级别：DEBUG、INFO、WARN、ERROR
- 日志 MUST 包含时间戳、级别、模块、消息
- 敏感数据（Token、密码、个人信息）MUST 脱敏后记录

#### Scenario: 日志级别使用
- **WHEN** 记录正常业务流程
- **THEN** 使用 INFO 级别

#### Scenario: 日志脱敏
- **WHEN** 日志包含 Token 或密码
- **THEN** MUST 用 `***` 替换敏感部分，仅保留前后各 4 字符

### Requirement: 命名约定
跨端共享的命名约定 SHALL 保持一致：
- API 端点：kebab-case（如 `/api/v1/upload-token`）
- JSON 字段：snake_case（如 `session_id`）
- 文件名：kebab-case（如 `audio-upload.md`）
- Spec ID：点分隔（如 `spec.local.iosapp.ui.conversation`）

#### Scenario: API 端点命名
- **WHEN** 定义新的 API 端点
- **THEN** MUST 使用 kebab-case 命名

#### Scenario: JSON 字段命名
- **WHEN** 定义 API 请求/响应的 JSON 字段
- **THEN** MUST 使用 snake_case 命名

### Requirement: 安全基线
所有端点 SHALL 遵循以下安全基线：
- 传输层 MUST 使用 HTTPS/TLS 1.2+
- 敏感数据存储 MUST 加密
- 认证凭证 MUST NOT 硬编码在代码中
- 第三方依赖 MUST 定期检查安全漏洞

#### Scenario: 传输加密
- **WHEN** 客户端与服务端通信
- **THEN** MUST 使用 HTTPS，禁止 HTTP

#### Scenario: 凭证管理
- **WHEN** 代码需要使用 API Key 或密码
- **THEN** MUST 从环境变量或安全存储读取，MUST NOT 硬编码

### Requirement: 幂等性原则
所有写操作 SHALL 定义幂等键：
- 幂等键 MUST 在 API 文档中明确定义
- 服务端 MUST 检测重复请求并返回已有结果
- 客户端重试时 MUST 携带相同幂等键

#### Scenario: 幂等请求处理
- **WHEN** 客户端使用相同幂等键重复请求
- **THEN** 服务端返回首次请求的结果，不重复执行

### Requirement: 版本兼容性
API 版本管理 SHALL 遵循以下原则：
- API 路径 MUST 包含版本号（如 `/api/v1/`）
- 破坏性变更 MUST 升级主版本号
- 废弃的 API MUST 保留至少一个版本周期

#### Scenario: API 版本升级
- **WHEN** 需要引入破坏性变更
- **THEN** MUST 创建新版本（如 v2），旧版本保持可用

### Requirement: Local-First 设计原则
所有端点 SHALL 遵循 Local-First 设计原则，以用户数据主权为核心，确保数据主副本存储在用户本地设备。具体原则定义于 `spec.arch.local-first-principles`，本 spec 作为全局约束引用。

#### Scenario: 新功能 Local-First 合规检查
- **WHEN** 设计新功能或新 spec
- **THEN** MUST 验证该功能满足离线可用、本地优先的要求，不依赖云端服务的可用性

#### Scenario: Vault 服务角色约束
- **WHEN** Vault 服务参与数据流
- **THEN** Vault MUST 仅作为服务端同步副本（Secondary Copy），MUST NOT 成为数据的主副本或唯一来源

#### Scenario: 离线场景验证
- **WHEN** 编写新 spec 的 Scenario
- **THEN** MUST 包含至少一个离线场景，验证功能在无网络环境下的行为
