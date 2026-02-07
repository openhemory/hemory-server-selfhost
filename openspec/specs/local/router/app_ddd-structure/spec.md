# spec.local.router.app_ddd-structure

> Router DDD 子域划分和目录结构规范

## Purpose

定义 Router 的 DDD 子域划分、目录结构、模块命名和依赖关系约束，确保代码按业务边界组织，与 vault 的 DDD 架构风格对齐。

## Requirements

### Requirement: 子域划分约束
Router SHALL 按 DDD 子域组织代码，每个子域对应一个业务边界。

#### Scenario: 子域定义
- **WHEN** 组织 Router 代码
- **THEN** MUST 划分为以下子域：
  - **auth**: 认证与会话管理
  - **transcription**: 语音转写调度
  - **agent**: AI Agent 服务
  - **health**: 健康检查（运维探针）
  - **shared**: 共享基础设施

#### Scenario: 子域职责边界
- **WHEN** 新增功能
- **THEN** MUST 先确定归属子域：
  - **auth**: Apple ID 登录、Token 管理、会话 CRUD
  - **transcription**: 上传凭证生成、转写任务调度、下载凭证生成、转写状态查询
  - **agent**: Agent 配置管理、AI 对话、图像生成
  - **health**: 健康检查端点
  - **shared**: Redis、Blob Storage、Azure Speech、LLM、Config、Logger、Validators、Auth Middleware

#### Scenario: 子域独立性
- **WHEN** 修改某个子域
- **THEN** MUST 只修改该子域内的代码，MUST NOT 影响其他子域（除非接口变更）

### Requirement: 目录结构约束
Router SHALL 使用以下目录结构：

```
app/
├── main.py                      # 应用入口
├── auth/                        # 认证与会话管理子域
│   ├── __init__.py
│   ├── api.py                   # API 端点
│   ├── models.py                # 请求/响应模型
│   └── services.py              # 业务逻辑
├── transcription/               # 语音转写调度子域
│   ├── __init__.py
│   ├── api.py
│   ├── models.py
│   └── services.py
├── agent/                       # AI Agent 服务子域
│   ├── __init__.py
│   ├── api.py
│   ├── models.py
│   └── services.py
├── health/                      # 健康检查子域
│   ├── __init__.py
│   └── api.py
└── shared/                      # 共享基础设施
    ├── __init__.py
    ├── config.py                # 配置管理
    ├── redis.py                 # Redis 服务
    ├── blob_storage.py          # Blob Storage 服务
    ├── azure_speech.py          # Azure Speech 服务
    ├── llm.py                   # LLM 服务
    ├── auth_middleware.py       # 认证中间件
    ├── logger.py                # 日志工具
    └── validators.py            # 验证工具
```

#### Scenario: 子域目录结构
- **WHEN** 创建新的子域
- **THEN** MUST 包含 `__init__.py`、`api.py`、`models.py`、`services.py` 四个文件（health 除外，仅需 api.py）

#### Scenario: 共享基础设施归属
- **WHEN** 某个模块被多个子域使用
- **THEN** MUST 放入 `shared/` 目录，MUST NOT 放在任何业务子域内

#### Scenario: 文件命名规范
- **WHEN** 在子域内创建文件
- **THEN** MUST 使用以下命名：
  - `api.py`: FastAPI router 定义
  - `models.py`: Pydantic 请求/响应模型
  - `services.py`: 业务逻辑和外部服务调用

### Requirement: 模块导入约束
Router SHALL 使用绝对导入，路径格式为 `from app.{subdomain}.{module} import {name}`。

#### Scenario: 子域内部导入
- **WHEN** 在子域内导入其他模块
- **THEN** MUST 使用绝对导入：`from app.auth.models import AppleLoginRequest`

#### Scenario: 使用共享基础设施
- **WHEN** 子域需要使用共享服务
- **THEN** MUST 从 shared 导入：`from app.shared.redis import RedisService`

#### Scenario: 跨子域导入
- **WHEN** 一个子域需要使用另一个子域的功能
- **THEN** MUST 通过 shared 层或 API 调用，MUST NOT 直接导入其他子域的 services

### Requirement: 依赖方向约束
Router 子域依赖 SHALL 遵循单向依赖原则。

#### Scenario: 依赖方向
- **WHEN** 子域之间有依赖关系
- **THEN** MUST 遵循依赖方向：`业务子域 → shared`，MUST NOT 反向依赖

#### Scenario: shared 不依赖业务子域
- **WHEN** 在 shared 中编写代码
- **THEN** MUST NOT 导入任何业务子域（auth/transcription/agent/health）

#### Scenario: 业务子域间隔离
- **WHEN** 业务子域需要协作
- **THEN** MUST 通过 shared 层的服务或 API 调用，MUST NOT 直接导入其他业务子域

### Requirement: API 路由注册约束
Router SHALL 在 main.py 中注册各子域的 API 路由。

#### Scenario: 路由注册
- **WHEN** 在 main.py 中注册路由
- **THEN** MUST 从各子域的 api 模块导入 router：
  ```python
  from app.auth.api import router as auth_router
  from app.transcription.api import router as transcription_router
  from app.agent.api import router as agent_router
  from app.health.api import router as health_router
  ```

#### Scenario: 路由 prefix 保持不变
- **WHEN** 注册子域路由
- **THEN** MUST 保持原有 API 路径不变：
  - auth: `/api/v1`
  - transcription: `/api/v1`
  - agent: `/api/v1`
  - health: `/` (根路径)

### Requirement: 迁移原则约束
Router 重构 SHALL 遵循以下迁移原则。

#### Scenario: 纯文件移动
- **WHEN** 执行重构
- **THEN** MUST 仅移动文件和更新导入路径，MUST NOT 修改业务逻辑

#### Scenario: API 接口不变
- **WHEN** 重构完成
- **THEN** 所有 API 端点路径、请求/响应格式 MUST 保持不变

#### Scenario: 旧目录清理
- **WHEN** 迁移完成
- **THEN** MUST 删除旧目录：`app/api/`、`app/services/`、`app/models/`、`app/utils/`

#### Scenario: 导入路径全量检查
- **WHEN** 迁移完成
- **THEN** MUST 全量搜索旧导入路径（`from app.services.`、`from app.api.v1.`、`from app.utils.`、`from app.config`），确保无残留

### Requirement: Agent 检查清单
Agent 在执行 Router DDD 重构前 SHALL 检查：
- [ ] 子域划分符合规范（auth/transcription/agent/health/shared）
- [ ] 每个子域包含 api.py、models.py、services.py（health 除外）
- [ ] 共享基础设施放在 shared/ 目录
- [ ] 使用绝对导入路径
- [ ] 依赖方向为 `业务子域 → shared`
- [ ] main.py 路由注册正确
- [ ] API 路径保持不变
- [ ] 旧目录已删除

#### Scenario: 代码审查
- **WHEN** Agent 完成 Router DDD 重构
- **THEN** MUST 逐项检查清单，确保全部通过
