## 1. 创建目录结构

- [x] 1.1 创建 `app/shared/` 目录及 `__init__.py`
- [x] 1.2 创建 `app/auth/` 目录及 `__init__.py`
- [x] 1.3 创建 `app/transcription/` 目录及 `__init__.py`
- [x] 1.4 创建 `app/voiceprint/` 目录及 `__init__.py`
- [x] 1.5 创建 `app/agent/` 目录及 `__init__.py`
- [x] 1.6 创建 `app/health/` 目录及 `__init__.py`

## 2. 迁移 shared 基础设施

- [x] 2.1 迁移 `app/config.py` → `app/shared/config.py`，保持 `load_config()` 和 `get_config()` 接口不变
- [x] 2.2 迁移 `app/services/redis_service.py` → `app/shared/redis.py`
- [x] 2.3 迁移 `app/services/blob_storage_service.py` → `app/shared/blob_storage.py`
- [x] 2.4 迁移 `app/services/azure_speech_service.py` → `app/shared/azure_speech.py`
- [x] 2.5 迁移 `app/services/llm_service.py` → `app/shared/llm.py`
- [x] 2.6 迁移 `app/auth/middleware.py` → `app/shared/auth_middleware.py`，更新内部导入路径
- [x] 2.7 迁移 `app/utils/logger.py` → `app/shared/logger.py`
- [x] 2.8 迁移 `app/utils/validators.py` → `app/shared/validators.py`

## 3. 迁移 auth 子域

- [x] 3.1 创建 `app/auth/models.py`：从 `api/v1/auth.py` 和 `api/v1/sessions.py` 提取 Pydantic 模型（AppleLoginRequest/Response, CreateSessionRequest/Response, TranscribeStatusResponse）
- [x] 3.2 创建 `app/auth/services.py`：从 `api/v1/auth.py` 提取 `generate_token()` 业务逻辑
- [x] 3.3 创建 `app/auth/api.py`：合并 `api/v1/auth.py` 和 `api/v1/sessions.py` 的路由端点，更新导入路径指向 shared 和本子域 models/services

## 4. 迁移 transcription 子域

- [x] 4.1 创建 `app/transcription/models.py`：从 `api/v1/upload.py` 和 `api/v1/download.py` 提取 Pydantic 模型（UploadTokenRequest/Response, UploadCompleteRequest, DownloadTokenRequest/Response）
- [x] 4.2 创建 `app/transcription/services.py`：提取转写调度编排逻辑（触发转写、下载结果等）
- [x] 4.3 创建 `app/transcription/api.py`：合并 `api/v1/upload.py`、`api/v1/download.py` 和 sessions 中的 `transcribe-status` 端点，更新导入路径

## 5. 迁移 voiceprint 子域

- [x] 5.1 创建 `app/voiceprint/models.py`：从 `api/v1/voiceprints.py` 提取 Pydantic 模型（CreateUserRequest, CreateProfileRequest, SearchEmbeddingRequest 等）
- [x] 5.2 迁移 `app/services/voiceprint_service.py` → `app/voiceprint/services.py`，更新内部导入路径
- [x] 5.3 创建 `app/voiceprint/api.py`：从 `api/v1/voiceprints.py` 迁移路由端点，更新导入路径

## 6. 迁移 agent 子域

- [x] 6.1 创建 `app/agent/models.py`：从 `api/v1/agents.py` 和 `api/v1/summary.py` 提取 Pydantic 模型（ChatMessage, ChatRequest, GenerateImageRequest, SummaryRequest/Response）
- [x] 6.2 迁移 `app/services/agent_service.py` → `app/agent/services.py`，更新内部导入路径
- [x] 6.3 创建 `app/agent/api.py`：合并 `api/v1/agents.py` 和 `api/v1/summary.py` 的路由端点，更新导入路径

## 7. 迁移 health 子域

- [x] 7.1 创建 `app/health/api.py`：从 `api/v1/health.py` 迁移路由端点

## 8. 更新 main.py

- [x] 8.1 更新 `app/main.py`：修改所有 import 语句，从各子域的 api 模块导入 router，保持 prefix 不变

## 9. 清理与验证

- [x] 9.1 删除旧目录：`app/api/`、`app/services/`、`app/models/`、`app/utils/`、旧 `app/auth/`（已迁移到新 auth 子域）
- [x] 9.2 删除 `app/config.py`（已迁移到 shared）
- [x] 9.3 全量搜索旧导入路径（`from app.services.`、`from app.api.v1.`、`from app.utils.`、`from app.config `、`from app.auth.middleware`），确保无残留
- [x] 9.4 验证 `uvicorn app.main:app` 能正常启动
- [x] 9.5 验证所有 API 端点路径和行为不变（手动或自动测试）
