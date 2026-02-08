# spec.local.iosapp.inf.local-first

> Local First 存储：目录结构、meta.json、iCloud 同步

## Requirements

### Requirement: 本地目录结构
iOS 端 SHALL 采用统一的本地目录结构存储用户数据。所有录音、转写、元数据 MUST 按会话（Session）组织在本地文件系统中。

#### Scenario: 会话目录创建
- **WHEN** 用户开始一次新的录音会话
- **THEN** 系统 MUST 在本地存储中创建以 session_id 命名的目录，包含 `audio/`、`transcript/`、`meta.json` 子结构

#### Scenario: 目录结构可发现性
- **WHEN** 用户通过文件管理器浏览本地存储
- **THEN** 目录结构 MUST 清晰可读，文件名 MUST 包含人类可读的时间戳或标题信息

### Requirement: meta.json 元数据管理
每个会话 SHALL 包含一个 `meta.json` 文件，记录会话的完整元数据。meta.json MUST 使用标准 JSON 格式，包含足够信息使数据可独立理解。

#### Scenario: meta.json 内容完整性
- **WHEN** 系统创建或更新会话元数据
- **THEN** meta.json MUST 包含：session_id、created_at（ISO 8601）、duration、title、tags、sync_status、device_source

#### Scenario: meta.json 离线可用
- **WHEN** 用户在离线状态下查看会话信息
- **THEN** 系统 MUST 从本地 meta.json 读取所有元数据，不依赖云端

### Requirement: iCloud 同步策略
iOS 端 SHALL 利用 iCloud 实现用户自有设备间的数据同步。iCloud 同步 MUST 作为 Local-First 架构的一部分，确保数据主副本始终在用户设备上。

#### Scenario: iCloud 自动同步
- **WHEN** 用户在 iPhone 上完成录音并连接网络
- **THEN** 数据 MUST 通过 iCloud 自动同步到用户的其他 Apple 设备

#### Scenario: iCloud 不可用时的降级
- **WHEN** iCloud 服务不可用或用户未登录 iCloud
- **THEN** 本地数据 MUST 保持完整可用，同步功能降级但核心功能不受影响

#### Scenario: iCloud 与 Vault 同步的关系
- **WHEN** 数据同时配置了 iCloud 同步和 Vault 同步
- **THEN** iCloud 同步用于用户自有 Apple 设备间的数据同步，Vault 同步用于跨平台或服务端备份，两者独立运行互不干扰
