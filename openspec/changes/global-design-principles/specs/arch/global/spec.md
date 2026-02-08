## ADDED Requirements

### Requirement: Local-First 设计原则
所有端点 SHALL 遵循 Local-First 设计原则，以用户数据主权为核心，确保数据主副本存储在用户本地设备。具体原则定义于 `spec.local-first-principles`，本 spec 作为全局约束引用。

#### Scenario: 新功能 Local-First 合规检查
- **WHEN** 设计新功能或新 spec
- **THEN** MUST 验证该功能满足离线可用、本地优先的要求，不依赖云端服务的可用性

#### Scenario: Vault 服务角色约束
- **WHEN** Vault 服务参与数据流
- **THEN** Vault MUST 仅作为服务端同步副本（Secondary Copy），MUST NOT 成为数据的主副本或唯一来源

#### Scenario: 离线场景验证
- **WHEN** 编写新 spec 的 Scenario
- **THEN** MUST 包含至少一个离线场景，验证功能在无网络环境下的行为
