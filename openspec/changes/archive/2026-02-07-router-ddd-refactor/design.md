## Context

Router 当前采用传统分层架构：

```
app/
├── api/v1/          # 所有 API 端点平铺
│   ├── auth.py, sessions.py, upload.py, download.py
│   ├── voiceprints.py, agents.py, summary.py, health.py
├── services/        # 所有服务平铺
│   ├── redis_service.py, blob_storage_service.py
│   ├── azure_speech_service.py, voiceprint_service.py
│   ├── llm_service.py, agent_service.py
├── models/          # 全局模型
├── auth/            # 认证中间件
├── utils/           # 工具函数
├── config.py
└── main.py
```

问题：
1. 业务边界模糊 — `services/` 下混合了基础设施（redis、blob）和业务逻辑（voiceprint、agent）
2. 跨端协作困难 — 无法快速定位 router 中哪些代码对应 vault/worker 的哪个子域
3. 与 vault 架构不一致 — vault 已按 DDD 子域组织（ingest/core_data/voiceprint/summarize），router 仍是平铺结构

约束：
- `spec.arch.router` 已定义 DDD 子域划分要求（auth/transcription/voiceprint/agent/shared）
- 每个子域 MUST 包含 api.py、models.py、services.py
- 纯重构，不改变任何 API 接口行为

## Goals / Non-Goals

**Goals:**
- 按 DDD 子域重组 router 代码，与 vault 架构风格对齐
- 每个子域内聚：api + models + services 在同一目录
- 共享基础设施（redis、blob、config、llm）集中到 `shared/`
- 保持所有 API 端点路径和行为不变

**Non-Goals:**
- 不重写业务逻辑（仅移动文件 + 更新导入路径）
- 不引入新的外部依赖
- 不修改 API 接口签名或响应格式
- 不迁移到 src layout（保持 `app/` 根目录，与当前一致）
- 不重构 config.yaml 或 .env 配置格式

## Decisions

### Decision 1: 子域划分方案

**选择**: 5 个子域 — auth / transcription / voiceprint / agent / shared

```
app/
├── main.py                      # 应用入口，注册各子域路由
├── auth/                        # 认证与会话管理
│   ├── __init__.py
│   ├── api.py                   # POST /auth/apple-login, CRUD /sessions
│   ├── models.py                # AppleLoginRequest/Response, CreateSessionRequest/Response
│   └── services.py              # token 生成逻辑（从 auth.py 提取）
├── transcription/               # 语音转写调度
│   ├── __init__.py
│   ├── api.py                   # upload-token, upload-complete, download-token, transcribe-status
│   ├── models.py                # UploadTokenRequest/Response, DownloadTokenRequest/Response
│   └── services.py              # azure_speech 调用编排（从 azure_speech_service 提取业务逻辑）
├── voiceprint/                  # 声纹管理
│   ├── __init__.py
│   ├── api.py                   # CRUD voiceprints, enroll, search
│   ├── models.py                # CreateUserRequest, SearchEmbeddingRequest 等
│   └── services.py              # voiceprint_service 迁移
├── agent/                       # AI Agent 服务
│   ├── __init__.py
│   ├── api.py                   # agents CRUD, chat, generate_image, summary
│   ├── models.py                # ChatRequest, SummaryRequest 等
│   └── services.py              # agent_service 迁移
├── shared/                      # 共享基础设施
│   ├── __init__.py
│   ├── config.py                # Config + load_config（从 app/config.py 迁移）
│   ├── redis.py                 # RedisService（从 services/redis_service.py 迁移）
│   ├── blob_storage.py          # BlobStorageService（从 services/blob_storage_service.py 迁移）
│   ├── azure_speech.py          # AzureSpeechService（从 services/azure_speech_service.py 迁移）
│   ├── llm.py                   # LLMService（从 services/llm_service.py 迁移）
│   ├── auth_middleware.py       # verify_token（从 auth/middleware.py 迁移）
│   ├── logger.py                # setup_logger（从 utils/logger.py 迁移）
│   └── validators.py            # 工具函数（从 utils/validators.py 迁移）
└── health/                      # 健康检查（独立，不属于业务子域）
    ├── __init__.py
    └── api.py                   # GET /health, GET /ready
```

**理由**: 与 `spec.arch.router` 定义的子域一致，与 vault 的 DDD 风格对齐。health 独立是因为它不包含业务逻辑，仅做运维探针。

**备选方案**:
- A) 将 health 合并到 shared → 不合适，health 有自己的 API 端点
- B) 将 summary 独立为子域 → 过度拆分，summary 本质是 agent 的一种能力
- C) 将 azure_speech 放在 transcription/services.py 内 → azure_speech 是基础设施级别的 SDK 封装，可能被其他子域复用，放 shared 更合理

### Decision 2: 共享基础设施归属

**选择**: redis、blob_storage、azure_speech、llm、config、logger、validators 全部放入 `shared/`

**理由**:
- `RedisService` 被 auth（token 管理）、transcription（任务状态）、agent（结果缓存）三个子域使用
- `BlobStorageService` 被 transcription（上传/下载）使用，但未来可能被 agent 使用
- `LLMService` 被 agent 使用，但作为外部 API 封装属于基础设施
- `AzureSpeechService` 被 transcription 使用，但作为外部 API 封装属于基础设施
- 统一放 shared 避免循环依赖，保持子域间依赖方向清晰：`子域 → shared`

### Decision 3: 导入路径规范

**选择**: 使用绝对导入，路径格式 `from app.{subdomain}.{module} import {name}`

示例：
```python
# 子域内部
from app.auth.models import AppleLoginRequest
from app.auth.services import generate_token

# 使用共享基础设施
from app.shared.config import get_config
from app.shared.redis import RedisService
from app.shared.auth_middleware import verify_token
from app.shared.logger import setup_logger
```

**理由**: 保持与当前 `from app.xxx import` 风格一致，仅改变中间路径。

### Decision 4: main.py 路由注册

**选择**: 从各子域的 api 模块导入 router，保持 prefix 不变

```python
from app.auth.api import router as auth_router
from app.transcription.api import router as transcription_router
from app.voiceprint.api import router as voiceprint_router
from app.agent.api import router as agent_router
from app.health.api import router as health_router

app.include_router(auth_router, prefix="/api/v1")
app.include_router(transcription_router, prefix="/api/v1")
app.include_router(voiceprint_router, prefix="/api/v1/voiceprint")
app.include_router(agent_router, prefix="/api/v1")
app.include_router(health_router)
```

**理由**: API 路径完全不变，对客户端零影响。

### Decision 5: 迁移策略

**选择**: 一次性迁移，不做渐进式

**理由**:
- Router 代码量小（~26 个源文件，不含 venv）
- 纯文件移动 + 导入路径替换，无逻辑变更
- 渐进式迁移会导致中间状态混乱（部分在旧目录、部分在新目录）

## Risks / Trade-offs

- **[导入路径遗漏]** → 迁移后全量搜索旧路径（`from app.services.`、`from app.api.v1.`、`from app.auth.`、`from app.utils.`、`from app.config`），确保无残留
- **[start.sh 入口]** → `uvicorn app.main:app` 不变，因为 main.py 位置不变，无风险
- **[旧目录残留]** → 迁移完成后删除 `app/api/`、`app/services/`、`app/models/`、`app/utils/` 旧目录
- **[config.yaml 路径]** → config.yaml 在 router 根目录，通过环境变量加载，与代码目录无关，无影响
