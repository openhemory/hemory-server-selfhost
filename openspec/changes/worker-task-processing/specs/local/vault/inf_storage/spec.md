# spec.local.vault.inf_storage

> vault 存储基础设施扩展：audio 目录增加任务处理状态

## MODIFIED Requirements

### Requirement: 用户数据空间初始化
vault SHALL 为每个用户创建标准的功能域目录结构。

#### Scenario: 用户空间初始化
- **WHEN** 首次为某 user_id 创建数据空间
- **THEN** MUST 创建以下结构：
  - `{user_id}/hemory.md`（全局用户上下文，空模板）
  - `{user_id}/index.db`（SQLite 索引）
  - `{user_id}/conversations/`（会话转写功能域）
  - `{user_id}/audio/`（音频存储功能域）
  - `{user_id}/voiceprints/`（声纹档案功能域，含空 `registry.json`）

#### Scenario: 用户空间已存在
- **WHEN** 用户目录已存在
- **THEN** MUST 校验目录结构完整性，缺失的功能域目录（包括 `audio/`）MUST 自动补建

#### Scenario: 预留功能域目录
- **WHEN** 未来需要新增功能域（如 notes/、documents/）
- **THEN** 只需在用户目录下创建新子目录，MUST NOT 影响已有功能域数据

## ADDED Requirements

### Requirement: Vault SHALL 在 audio metadata 中维护任务处理状态
Vault MUST 在 audio session 的 metadata JSON 中增加 `processing` 字段，记录 Worker 任务处理状态。

#### Scenario: processing 字段初始化
- **WHEN** Watch App 上传音频完成（所有 segments 的 status 为 completed）
- **THEN** Vault MUST 在 metadata JSON 中初始化 `processing` 字段：`{"status": "pending", "worker_id": null, "claimed_at": null, "last_heartbeat": null, "completed_at": null, "error": null}`

#### Scenario: 向后兼容
- **WHEN** Vault 读取旧版 audio metadata JSON（无 `processing` 字段）
- **THEN** MUST 视为 `processing.status=pending`

#### Scenario: 状态流转
- **WHEN** Worker 声明锁定任务
- **THEN** Vault MUST 更新 `processing.status` 为 `processing`，记录 `worker_id` 和 `claimed_at`

#### Scenario: 任务完成
- **WHEN** Worker 标记任务完成
- **THEN** Vault MUST 更新 `processing.status` 为 `completed`，记录 `completed_at`

#### Scenario: 任务失败
- **WHEN** Worker 标记任务失败
- **THEN** Vault MUST 更新 `processing.status` 为 `failed`，记录 `error` 信息
