# spec.local.iosapp.inf_local-first (delta)

> Local First 存储 — 增强本地数据与 Apple User ID 的绑定关系，支持多用户数据隔离

## ADDED Requirements

### Requirement: 本地数据按用户隔离
iOS App SHALL 将本地数据按 Apple User ID 隔离存储，确保不同用户的数据互不干扰。

#### Scenario: 用户数据目录结构
- **WHEN** 用户登录成功（在线或离线）
- **THEN** App MUST 使用 SHA-256(apple_user_id) 的前 16 位 hex 作为用户目录名
- **THEN** 用户数据 MUST 存储在 `Documents/Hemory/users/<hashed_user_id>/` 下
- **THEN** 目录结构 MUST 为：
  ```
  Documents/Hemory/users/<hashed_user_id>/
  ├── conversations/YYYY/MM/DD/session_*/
  ├── cache/search_index.db
  ├── voiceprints/
  └── task_queue.json
  ```

#### Scenario: 用户目录自动创建
- **WHEN** 用户首次登录（在线或离线）
- **THEN** App MUST 检查 `Documents/Hemory/users/<hashed_user_id>/` 是否存在
- **THEN** 如果不存在 MUST 创建该目录及子目录（conversations、cache、voiceprints）
- **THEN** 创建失败时 MUST 记录错误日志并阻止进入主界面

#### Scenario: 切换用户时加载对应数据
- **WHEN** 用户登出后重新登录，且新的 Apple User ID 与上次不同
- **THEN** App MUST 切换到新用户的数据目录
- **THEN** FileSystemService.baseDirectory MUST 返回 `Documents/Hemory/users/<new_hashed_user_id>/`
- **THEN** 所有数据读写操作 MUST 自动使用新用户的目录

#### Scenario: 用户数据隔离验证
- **WHEN** 用户 A 登录后查看录音列表
- **THEN** App MUST 仅显示 `Documents/Hemory/users/<hash_A>/conversations/` 下的录音
- **THEN** MUST NOT 显示其他用户目录下的录音

### Requirement: 数据迁移（从无隔离到用户隔离）
iOS App SHALL 在首次升级到支持用户隔离的版本时，自动迁移现有数据。

#### Scenario: 检测是否需要迁移
- **WHEN** App 启动且检测到 `Documents/Hemory/conversations/` 存在（旧目录结构）
- **WHEN** Keychain 中存在 `last_apple_user_id`
- **THEN** App MUST 触发数据迁移流程

#### Scenario: 迁移现有数据到用户目录
- **WHEN** 触发数据迁移
- **THEN** App MUST 计算当前用户的 hashed_user_id
- **THEN** MUST 创建 `Documents/Hemory/users/<hashed_user_id>/` 目录
- **THEN** MUST 将以下目录移动到新位置：
  - `conversations/` → `users/<hashed_user_id>/conversations/`
  - `cache/` → `users/<hashed_user_id>/cache/`
  - `voiceprints/` → `users/<hashed_user_id>/voiceprints/`
  - `task_queue.json` → `users/<hashed_user_id>/task_queue.json`
- **THEN** 迁移成功后 MUST 删除旧的空目录

#### Scenario: 迁移失败处理
- **WHEN** 数据迁移过程中发生错误（磁盘空间不足、权限问题等）
- **THEN** App MUST 记录详细错误日志
- **THEN** MUST 保留原目录结构不变
- **THEN** MUST 在下次启动时重试迁移
- **THEN** MUST NOT 阻止用户使用 App（降级到旧目录结构）

#### Scenario: 无法确定用户时的迁移
- **WHEN** 检测到旧目录结构但 Keychain 中无 `last_apple_user_id`
- **THEN** App MUST 保留旧目录结构不变
- **THEN** MUST 在用户下次成功登录后触发迁移

### Requirement: FileSystemService 适配用户隔离
FileSystemService SHALL 根据当前用户动态返回数据目录路径。

#### Scenario: baseDirectory 返回用户目录
- **WHEN** 调用 `FileSystemService.baseDirectory`
- **THEN** MUST 从 Keychain 读取 `last_apple_user_id`
- **THEN** MUST 计算 hashed_user_id = SHA-256(apple_user_id) 前 16 位 hex
- **THEN** MUST 返回 `Documents/Hemory/users/<hashed_user_id>/`

#### Scenario: 无用户时的降级处理
- **WHEN** 调用 `FileSystemService.baseDirectory` 但 Keychain 中无 `last_apple_user_id`
- **THEN** MUST 返回 `Documents/Hemory/`（旧目录结构）
- **THEN** MUST 记录 WARNING 日志："No user ID found, using legacy directory"

#### Scenario: sessionDirectoryURL 自动使用用户目录
- **WHEN** 调用 `FileSystemService.sessionDirectoryURL(sessionId:createdAt:)`
- **THEN** MUST 基于 `baseDirectory` 构建路径
- **THEN** 返回的路径 MUST 为 `Documents/Hemory/users/<hashed_user_id>/conversations/YYYY/MM/DD/session_*/`

### Requirement: iCloud 同步与用户隔离
iOS App SHALL 确保 iCloud 同步遵循用户隔离原则。

#### Scenario: iCloud 容器天然按 Apple ID 隔离
- **WHEN** 用户 A 在设备 1 登录并同步数据到 iCloud
- **WHEN** 用户 A 在设备 2 登录（同一 Apple ID）
- **THEN** iCloud 容器 MUST 自动同步用户 A 的数据到设备 2
- **THEN** 用户 B 在设备 1 登录时 MUST NOT 看到用户 A 的 iCloud 数据

#### Scenario: 本地多用户与 iCloud 单用户的协调
- **WHEN** 设备本地存在多个用户的数据目录（用户 A、用户 B）
- **WHEN** 当前 iCloud 账号为用户 A
- **THEN** iCloud 同步 MUST 仅同步 `users/<hash_A>/` 目录
- **THEN** MUST NOT 同步其他用户的目录到 iCloud

## MODIFIED Requirements

### Requirement: 本地目录结构
iOS 端 SHALL 采用统一的本地目录结构存储用户数据。所有录音、转写、元数据 MUST 按会话（Session）组织在本地文件系统中。

#### Scenario: 会话目录创建
- **WHEN** 用户开始一次新的录音会话
- **THEN** 系统 MUST 在当前用户的数据目录中创建以 session_id 命名的目录
- **THEN** 路径 MUST 为 `Documents/Hemory/users/<hashed_user_id>/conversations/YYYY/MM/DD/session_<timestamp>_<session_id>/`
- **THEN** 目录 MUST 包含 `audio/`、`transcript/`、`meta.json` 子结构

#### Scenario: 目录结构可发现性
- **WHEN** 用户通过文件管理器浏览本地存储
- **THEN** 目录结构 MUST 清晰可读，文件名 MUST 包含人类可读的时间戳或标题信息
- **THEN** 用户目录名使用 hash 以保护隐私

### Requirement: meta.json 元数据管理
每个会话 SHALL 包含一个 `meta.json` 文件，记录会话的完整元数据。meta.json MUST 使用标准 JSON 格式，包含足够信息使数据可独立理解。

#### Scenario: meta.json 内容完整性
- **WHEN** 系统创建或更新会话元数据
- **THEN** meta.json MUST 包含：session_id、created_at（ISO 8601）、duration、title、tags、sync_status、device_source
- **THEN** meta.json MUST NOT 包含 Apple User ID（隐私保护，用户身份通过目录路径隐式表达）

#### Scenario: meta.json 离线可用
- **WHEN** 用户在离线状态下查看会话信息
- **THEN** 系统 MUST 从本地 meta.json 读取所有元数据，不依赖云端

### Requirement: iCloud 同步策略
iOS 端 SHALL 利用 iCloud 实现用户自有设备间的数据同步。iCloud 同步 MUST 作为 Local-First 架构的一部分，确保数据主副本始终在用户设备上。

#### Scenario: iCloud 自动同步
- **WHEN** 用户在 iPhone 上完成录音并连接网络
- **THEN** 数据 MUST 通过 iCloud 自动同步到用户的其他 Apple 设备
- **THEN** 同步路径 MUST 包含用户目录结构（`users/<hashed_user_id>/`）

#### Scenario: iCloud 不可用时的降级
- **WHEN** iCloud 服务不可用或用户未登录 iCloud
- **THEN** 本地数据 MUST 保持完整可用，同步功能降级但核心功能不受影响

#### Scenario: iCloud 与 Vault 同步的关系
- **WHEN** 数据同时配置了 iCloud 同步和 Vault 同步
- **THEN** iCloud 同步用于用户自有 Apple 设备间的数据同步，Vault 同步用于跨平台或服务端备份，两者独立运行互不干扰
