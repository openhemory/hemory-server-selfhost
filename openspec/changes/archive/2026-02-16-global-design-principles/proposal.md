## Why 

Hemory 作为一款以录音、转写、记忆为核心的产品，用户数据（录音、笔记、对话记录）具有极高的私密性和长期价值。当前架构中已有 `inf_local-first` 的占位 spec，但缺乏系统性的 Local-First 设计原则来指导全端实现。需要在全局层面确立 Local-First 设计原则，作为所有端点和功能开发的顶层约束，确保数据主权归用户、体验极致流畅、架构安全可协作。

## What Changes

- **新增全局 Local-First 设计原则**：在 `arch/global` 层面增加 9 条核心设计原则，覆盖数据主权、用户体验、技术架构三大维度
- **数据主权原则**：明确数据主副本存储在用户本地设备、摆脱云端依赖、数据长久存续、数据可迁移
- **用户体验原则**：离线完全可用、零延迟即时响应、多端无缝同步
- **技术架构原则（后续 TODO）**：实时协作（CRDT）、端到端加密
- **BREAKING**：此原则将约束后续所有功能设计——任何新功能必须满足离线可用、本地优先的要求

## Capabilities

### New Capabilities
- `local-first-principles`: 全局 Local-First 设计原则清单，包含数据主权（4 条）、用户体验（3 条）、技术架构（2 条，标记为后续 TODO）共 9 条原则，作为全端顶层设计约束

### Modified Capabilities
- `spec.arch.global`：在现有全局规范（错误处理、日志、命名、安全、幂等性、版本兼容）基础上，新增 Local-First 设计原则章节
- `spec.local.iosapp.inf.local-first`：当前为空占位，需根据全局原则填充 iOS 端 Local-First 存储的具体实现要求（目录结构、meta.json、iCloud 同步）

## Impact

- **全局架构**：所有端点（iosapp、watchapp、router、worker）的功能设计必须以 Local-First 原则为前提
- **iOS 端**：直接影响 `inf_local-first` 的存储架构设计，包括本地目录结构、iCloud 同步策略
- **Watch 端**：影响 `inf_file-management`、`inf_azure-segment-upload` 的数据流设计——录音数据应先本地持久化再同步
- **Vault 端**：影响 `inf_storage`、`dom_core-data` 的数据存储策略——vault 仅作为服务端同步的副本（Secondary Copy），不持有数据主副本，其职责限于接收、存储和分发客户端同步过来的加密数据块
- **Sync 域**：影响 `domain/sync/watch-phone-transfer` 的同步机制——需确保冲突解决符合 Local-First 原则
- **Auth 域**：端到端加密原则将影响 `domain/auth` 相关 spec 的安全要求
- **后续功能开发**：所有新 spec 的 Requirements 必须包含离线场景验证
