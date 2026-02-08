## Context

Hemory 当前架构包含 5 个端点（iosapp、watchapp、router、worker、vault）和多个跨端域（transcription、sync、voiceprint、agent、auth）。现有全局 spec（`spec.arch.global`）已定义错误处理、日志、命名、安全、幂等性、版本兼容等运维层面的约束，但缺乏产品层面的顶层设计原则。

Vault 已采用 "filesystem as source of truth" 的设计，iOS 端有 `inf_local-first` 占位 spec，但这些是零散的实现细节，缺乏统一的 Local-First 设计原则来约束全端行为。

本次变更将 Local-First 确立为全局架构原则，影响所有端点的设计决策。

### 当前状态

| 端点 | Local-First 现状 | 差距 |
|------|------------------|------|
| iOS App | 有占位 spec，数据按目录结构存储，SRT 为唯一数据源 | 缺乏完整的离线策略和同步冲突解决 |
| Watch App | 本地录音后上传 Azure | 数据流以上传为主，非本地优先 |
| Vault | Filesystem-first + SQLite index | 定位为"数据真相源"，需调整为"同步副本" |
| Router | API 网关，无状态 | 无需存储数据，但需支持离线客户端的重连同步 |
| Worker | 处理转写任务 | 无需存储数据，处理结果需回写到客户端本地 |

## Goals / Non-Goals

**Goals:**
- 确立 9 条 Local-First 设计原则作为全局顶层约束
- 明确 Vault 的角色为服务端同步副本（Secondary Copy），而非数据主副本
- 为 iOS 端 `inf_local-first` 填充具体实现要求（目录结构、meta.json、iCloud 同步）
- 将离线场景验证纳入所有新 spec 的必检项
- 为后续 CRDT 协作和端到端加密预留架构空间（标记为 TODO）

**Non-Goals:**
- 不实现 CRDT 实时协作（标记为后续 TODO）
- 不实现端到端加密（标记为后续 TODO）
- 不重构现有 Vault 代码——仅调整架构定位描述
- 不实现数据导出功能——仅定义原则和接口要求
- 不改变 Watch → Azure 的现有上传流程——后续单独变更

## Decisions

### Decision 1: 原则分层 — 全局原则 vs 端点实现

**选择**: Local-First 原则定义在 `spec.arch.global` 层，各端点 spec 引用全局原则并定义端点特定的实现约束。

**理由**: 全局原则确保一致性，端点 spec 保持实现灵活性。例如 iOS 用 iCloud 同步，Watch 用 WatchConnectivity，但都遵循"本地优先写入"的全局原则。

**替代方案**: 在每个端点 spec 中重复定义 Local-First 原则 → 拒绝，因为会导致不一致和维护负担。

### Decision 2: Vault 角色重新定位 — 从 "Source of Truth" 到 "Secondary Copy"

**选择**: Vault 保持 filesystem-first 的内部架构，但在全局语义上重新定位为"服务端同步副本"。Vault 的 filesystem 是服务端侧的数据副本，不是用户数据的主副本。

**理由**: Vault 现有的 `spec.arch.vault` 定义了 "filesystem as source of truth"，这在 Vault 内部是正确的（相对于 index.db），但在全局视角下，用户设备上的数据才是主副本。两个层次的"真相源"不矛盾：
- **Vault 内部**: filesystem > index.db（index 可从 filesystem 重建）
- **全局架构**: 用户本地设备 > Vault（Vault 是同步副本）

**替代方案**: 修改 Vault 的 filesystem-first 描述 → 拒绝，因为 Vault 内部的 filesystem-first 设计仍然正确且有价值。

### Decision 3: 数据格式 — 开放标准优先

**选择**: 所有用户数据采用开放格式存储：
- 元数据: JSON（meta.json）
- 转写文本: SRT（已有）
- 录音: 标准音频格式（m4a/wav）
- 笔记/摘要: Markdown

**理由**: 确保数据长久存续和可迁移性。用户即使不使用 Hemory，也能用标准工具打开和理解自己的数据。这与 iOS 端现有的 SRT-as-source-of-truth 设计一致。

**替代方案**: 使用 SQLite 或 Core Data 作为主存储 → 拒绝，虽然查询性能更好，但违反数据可读性和可迁移原则。

### Decision 4: 同步架构 — iCloud + Vault 双通道

**选择**: iOS 端采用 iCloud 和 Vault 双通道同步：
- **iCloud**: 用户自有 Apple 设备间的数据同步（零配置、系统级）
- **Vault**: 跨平台同步和服务端处理（转写、声纹、摘要）的数据通道

两个通道独立运行，互不干扰。

**理由**: iCloud 提供 Apple 生态内最自然的同步体验，且数据始终在用户控制下。Vault 通道用于需要服务端计算的场景（如 AI 转写）。即使 Vault 不可用，iCloud 同步仍然工作。

**替代方案**: 仅使用 Vault 同步 → 拒绝，因为增加了对自有服务的依赖，且 iCloud 同步对用户更透明。

### Decision 5: 技术架构原则延后 — CRDT 和 E2EE 标记为 TODO

**选择**: 实时协作（CRDT）和端到端加密（E2EE）作为原则写入 spec，但标记为 TODO，不在本次变更中实现。

**理由**: 
- CRDT 需要深入的数据模型设计，当前产品阶段以单用户为主
- E2EE 需要密钥管理基础设施，与现有 auth 体系有复杂交互
- 先确立原则方向，后续独立变更逐步实现

**替代方案**: 完全不提及 → 拒绝，因为这些是 Local-First 的核心技术支柱，需要在架构层面预留空间。

## Risks / Trade-offs

**[离线优先可能增加同步复杂度]** → 通过明确的同步状态机（pending/syncing/synced/conflict）和冲突解决策略来管理。初期采用 last-write-wins，后续引入 CRDT。

**[Vault 角色调整可能引起理解混淆]** → 在 spec 中明确区分"Vault 内部的 filesystem-first"和"全局的 Local-First"两个层次，避免概念冲突。

**[iCloud 同步不可控]** → iCloud 同步由系统管理，应用无法精确控制同步时机和优先级。通过合理的文件组织和 meta.json 设计来适配 iCloud 的行为。

**[开放格式可能影响查询性能]** → 使用本地索引（iOS 端可用 SQLite/Spotlight）加速查询，索引可从文件系统重建，与 Vault 的 index.db 设计一致。

**[100ms 响应要求可能在大数据量下难以满足]** → 通过分页加载、本地索引、懒加载等策略确保 UI 响应性。对于首屏数据优先加载，长列表使用虚拟滚动。

## Open Questions

1. **Watch 端数据流调整**: Watch 当前直接上传 Azure，是否需要改为先传 iPhone 再由 iPhone 同步？这涉及 `inf_azure-segment-upload` 和 `domain/sync/watch-phone-transfer` 的重新设计。
2. **iCloud 容器选择**: 使用 iCloud Documents（用户可见）还是 CloudKit（应用管理）？前者更符合数据透明原则，后者更灵活。
3. **数据导出格式**: 导出为 ZIP 包还是标准格式目录？是否需要支持增量导出？
4. **冲突解决策略**: 在 CRDT 引入前，多端编辑冲突采用 last-write-wins 还是保留双版本让用户选择？
