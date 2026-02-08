# spec.arch.local-first-principles

> Local-First 设计原则：数据主权、用户体验、技术架构

## ADDED Requirements

### Requirement: 数据主权 - 用户拥有数据
数据的主副本（Primary Copy）SHALL 存储在用户本地设备上，而非云端。所有端点 MUST 确保用户数据的主副本始终在用户控制的设备中（iOS、Watch 等），云端服务（Vault）仅作为同步副本（Secondary Copy）。

#### Scenario: 数据主副本存储位置
- **WHEN** 用户创建新的录音、笔记或对话记录
- **THEN** 数据 MUST 首先写入本地设备存储，云端同步为异步操作

#### Scenario: 云端服务角色定位
- **WHEN** Vault 服务接收客户端同步的数据
- **THEN** Vault MUST 仅作为同步副本存储，MUST NOT 成为数据的唯一来源或主副本

### Requirement: 数据主权 - 摆脱云端依赖
用户 SHALL 能够在云服务商倒闭、服务器关停或账号被锁定的情况下，依然拥有并访问所有数据。系统 MUST NOT 依赖云端服务的可用性来保证核心功能。

#### Scenario: 云服务不可用时的数据访问
- **WHEN** 云端服务（Vault、Router）完全不可用
- **THEN** 用户 MUST 能够访问本地设备上的所有历史数据

#### Scenario: 账号锁定时的数据保护
- **WHEN** 用户账号被云服务商锁定或删除
- **THEN** 本地设备上的数据 MUST 保持完整可访问，不受云端账号状态影响

### Requirement: 数据主权 - 长久存续
软件和数据的寿命 SHALL 长于开发它的公司，能够跨越数十年使用。数据格式 MUST 采用开放标准或易于解析的格式，避免专有格式锁定。

#### Scenario: 数据格式开放性
- **WHEN** 系统存储用户数据（录音、转写文本、元数据）
- **THEN** MUST 使用开放格式（如 JSON、Markdown、标准音频格式），避免专有二进制格式

#### Scenario: 数据可读性保证
- **WHEN** 用户在 10 年后尝试访问历史数据
- **THEN** 数据格式 MUST 仍可被标准工具解析，不依赖特定版本的 Hemory 软件

### Requirement: 数据主权 - 数据可迁移
用户 SHALL 能够自由导出所有数据，从一个服务商迁移到另一个。系统 MUST 提供完整的数据导出功能，包括原始数据和元数据。

#### Scenario: 完整数据导出
- **WHEN** 用户请求导出所有数据
- **THEN** 系统 MUST 导出所有录音文件、转写文本、元数据（时间戳、标签、关联关系）为标准格式

#### Scenario: 导出数据的独立性
- **WHEN** 用户获得导出的数据包
- **THEN** 数据包 MUST 包含足够的元数据和结构信息，使其可被第三方工具或服务导入使用

### Requirement: 用户体验 - 离线可用
系统 SHALL 在无网络环境下（如隧道、无信号区）功能完全正常，可随时读写。所有核心功能 MUST 支持离线操作。

#### Scenario: 离线录音和保存
- **WHEN** 用户在无网络环境下使用 Watch 或 iOS 录音
- **THEN** 录音功能 MUST 正常工作，数据 MUST 保存到本地存储

#### Scenario: 离线查看历史数据
- **WHEN** 用户在无网络环境下浏览历史录音和转写
- **THEN** 所有本地已同步的数据 MUST 完全可访问和搜索

#### Scenario: 离线编辑和标注
- **WHEN** 用户在无网络环境下编辑笔记或添加标签
- **THEN** 编辑操作 MUST 立即生效，待网络恢复后自动同步

### Requirement: 用户体验 - 即时响应
系统 SHALL 拒绝"加载转圈"，所有交互基于本地数据，响应速度极快，仅受限于设备性能而非网络延迟。UI 操作 MUST 在 100ms 内响应。

#### Scenario: UI 交互响应时间
- **WHEN** 用户点击查看录音详情、搜索、切换视图
- **THEN** UI MUST 在 100ms 内响应，显示本地数据

#### Scenario: 禁止网络等待阻塞 UI
- **WHEN** 系统正在后台同步数据到云端
- **THEN** UI 操作 MUST NOT 被阻塞或显示加载指示器，用户可继续操作

#### Scenario: 搜索即时响应
- **WHEN** 用户在搜索框输入关键词
- **THEN** 搜索结果 MUST 基于本地索引即时返回，不依赖云端搜索服务

### Requirement: 用户体验 - 多端同步
系统 SHALL 支持在电脑上编辑，手机上无缝接续，数据在所有设备间自动同步。同步 MUST 在后台自动进行，不干扰用户操作。

#### Scenario: 跨设备数据同步
- **WHEN** 用户在 Watch 上完成录音
- **THEN** 数据 MUST 自动同步到 iPhone，用户无需手动触发

#### Scenario: 同步冲突解决
- **WHEN** 用户在两台设备上离线编辑同一条笔记
- **THEN** 系统 MUST 自动合并或提示用户解决冲突，不丢失任何一方的修改

#### Scenario: 同步状态透明
- **WHEN** 数据正在同步中
- **THEN** 系统 MAY 显示同步状态指示器，但 MUST NOT 阻止用户继续操作

### Requirement: 技术架构 - 实时协作（TODO）
系统 SHALL 在拥有本地数据控制权的同时，支持类似 Google Docs 的多人协同编辑。协作功能 SHOULD 基于 CRDT（Conflict-free Replicated Data Types）技术实现。

#### Scenario: 多人协同编辑（TODO）
- **WHEN** 多个用户同时编辑共享笔记
- **THEN** 系统 SHOULD 实时合并所有用户的修改，无需中央服务器协调

### Requirement: 技术架构 - 端到端加密（TODO）
服务器 SHALL 仅作为同步加密数据块（Blobs）的管道，无法查看文件具体内容。所有用户数据在离开设备前 MUST 加密，服务端仅存储和转发加密数据。

#### Scenario: 数据传输加密（TODO）
- **WHEN** 客户端向 Vault 同步数据
- **THEN** 数据 MUST 在客户端加密后传输，Vault MUST NOT 持有解密密钥

#### Scenario: 服务端数据不可读（TODO）
- **WHEN** Vault 存储用户同步的数据
- **THEN** Vault MUST 仅存储加密的数据块，MUST NOT 能够解密或读取数据内容
