## ADDED Requirements

### Requirement: 技术栈约束
iOS App SHALL 使用以下技术栈：
- 语言：Swift 5.9+
- UI 框架：SwiftUI 5.0+
- 最低系统：iOS 17.0+
- 架构模式：Clean Architecture + MVVM
- 并发模型：Swift Concurrency (async/await, Actor)

#### Scenario: Swift 版本检查
- **WHEN** 编写新的 Swift 代码
- **THEN** MUST 使用 Swift 5.9+ 语法特性

#### Scenario: 并发模型选择
- **WHEN** 需要处理异步操作
- **THEN** MUST 使用 async/await，MUST NOT 使用 completion handler（新代码）

### Requirement: 分层架构约束
iOS App SHALL 遵循 Clean Architecture 分层：
- **Presentation**: Views (SwiftUI) + ViewModels (@Observable)
- **Domain**: Entities + Repository Protocols + UseCases
- **Data**: Services (Actor) + DataSources + Repository Implementations
- **Core**: DI Container + Configuration + Utilities

依赖方向：Presentation → Domain ← Data，Core 被所有层依赖

#### Scenario: 层级依赖方向
- **WHEN** Presentation 层需要数据
- **THEN** MUST 通过 Domain 层的 Protocol 访问，MUST NOT 直接依赖 Data 层

#### Scenario: ViewModel 定义
- **WHEN** 创建新的 ViewModel
- **THEN** MUST 使用 @Observable 宏，MUST NOT 使用 ObservableObject

### Requirement: 依赖注入约束
iOS App SHALL 使用 DIContainer 管理依赖：
- 所有 Service MUST 通过 DIContainer 注入
- ViewModel MUST NOT 直接实例化 Service
- 测试时 MUST 能够替换为 Mock 实现

#### Scenario: Service 获取
- **WHEN** ViewModel 需要使用 Service
- **THEN** MUST 通过 DIContainer 获取，MUST NOT 直接 init

#### Scenario: Mock 注入
- **WHEN** 编写单元测试
- **THEN** MUST 能够通过 DIContainer 注入 Mock Service

### Requirement: 文件组织约束
iOS App 代码文件 SHALL 按以下结构组织：
```
Hemory/
├── Core/           # 核心层
├── Domain/         # 领域层
│   ├── Entities/
│   ├── Repositories/  # Protocol 定义
│   └── UseCases/
├── Data/           # 数据层
│   ├── DataSources/
│   ├── Repositories/  # Protocol 实现
│   └── Services/
└── Presentation/   # 表现层
    ├── ViewModels/
    └── Views/
```

#### Scenario: 新增 Entity
- **WHEN** 需要定义新的业务实体
- **THEN** MUST 放在 Domain/Entities/ 目录

#### Scenario: 新增 Service
- **WHEN** 需要实现新的服务
- **THEN** MUST 放在 Data/Services/ 目录，并在 Domain/Repositories/ 定义 Protocol

### Requirement: 命名约定
iOS App 代码 SHALL 遵循以下命名约定：
- 类型名：PascalCase（如 `ConversationViewModel`）
- 变量/函数：camelCase（如 `fetchConversations()`）
- 常量：camelCase 或 UPPER_SNAKE_CASE（静态常量）
- 文件名：与主类型名一致（如 `ConversationViewModel.swift`）

#### Scenario: ViewModel 命名
- **WHEN** 创建新的 ViewModel
- **THEN** MUST 以 `ViewModel` 后缀命名（如 `HomeViewModel`）

#### Scenario: Service 命名
- **WHEN** 创建新的 Service
- **THEN** MUST 以 `Service` 或 `Manager` 后缀命名

### Requirement: 错误处理约束
iOS App SHALL 使用 Swift Error 处理：
- 可恢复错误 MUST 使用 throws/try
- 异步错误 MUST 使用 async throws
- 错误类型 MUST 定义为 enum 实现 Error 协议
- UI 层 MUST 捕获错误并展示用户友好消息

#### Scenario: 异步错误处理
- **WHEN** 调用可能失败的异步方法
- **THEN** MUST 使用 do-catch 或 try? 处理错误

#### Scenario: 错误类型定义
- **WHEN** 定义新的错误类型
- **THEN** MUST 使用 enum 并实现 LocalizedError 协议

### Requirement: 数据持久化约束
iOS App 本地数据 SHALL 遵循 Local First 原则：
- 数据以目录和纯文件形式存储
- SRT 文件是转录的唯一数据源
- 文件名 MUST 包含 ISO8601 时间戳
- 敏感数据 MUST 存储在 Keychain

#### Scenario: 会话数据存储
- **WHEN** 存储会话数据
- **THEN** MUST 按 `conversations/YYYY/MM/DD/conv_YYYYMMDD_HHmmss/` 结构组织

#### Scenario: Token 存储
- **WHEN** 存储认证 Token
- **THEN** MUST 使用 Keychain，MUST NOT 使用 UserDefaults

### Requirement: Agent 检查清单
Agent 在实现 iOS App 代码前 SHALL 检查：
- [ ] 使用 Swift 5.9+ 语法
- [ ] 遵循 Clean Architecture 分层
- [ ] 通过 DIContainer 注入依赖
- [ ] 使用 async/await 处理异步
- [ ] 使用 @Observable 定义 ViewModel
- [ ] 错误类型实现 LocalizedError
- [ ] 敏感数据存储在 Keychain
- [ ] 文件放置在正确的目录层级

#### Scenario: 代码审查
- **WHEN** Agent 完成代码实现
- **THEN** MUST 逐项检查清单，确保全部通过
