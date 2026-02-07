## Why

Router 当前代码结构采用传统的分层架构（api/services/models），缺乏清晰的业务边界和子域划分。参考 vault 的 DDD 实践（按 ingest/core_data/voiceprint/summarize 子域组织），需要将 router 重构为 DDD 架构，提升代码可维护性、子域独立性和跨端协作清晰度。

## What Changes

- 将 `app/api/v1/` 下的端点按业务子域重新组织为 `app/{subdomain}/api.py`
- 将 `app/services/` 下的服务按子域归属迁移到对应子域目录
- 将 `app/models/requests.py` 拆分为各子域的 `models.py`
- 新增 `app/shared/` 目录存放跨子域共享的基础设施（redis、blob_storage、config）
- 保持 `app/main.py` 作为应用入口，但路由注册改为从各子域导入
- 更新 `app/config.py` 移至 `app/shared/config.py`
- 子域划分：
  - `auth/`: 认证与会话管理（auth.py, sessions.py）
  - `transcription/`: 语音转写调度（upload.py, download.py）
  - `voiceprint/`: 声纹管理（voiceprints.py）
  - `agent/`: AI Agent 服务（agents.py, summary.py）
  - `shared/`: 共享基础设施（redis, blob_storage, azure_speech, llm, config, logger, validators）

## Capabilities

### New Capabilities
- `router-ddd-structure`: Router DDD 子域划分和目录结构规范

### Modified Capabilities
- `spec.arch.router`: 更新 Router 架构约束，添加 DDD 子域划分要求

## Impact

- **代码结构**：所有 `app/api/v1/*.py` 和 `app/services/*.py` 文件需要迁移到新的子域目录
- **导入路径**：所有模块导入路径需要更新（如 `from app.services.redis_service import` → `from app.shared.redis import`）
- **测试**：如果存在测试文件，需要同步更新导入路径
- **部署**：无影响，仅代码组织变更，不涉及 API 接口变更
- **依赖**：无新增外部依赖
