## ADDED Requirements

### Requirement: 技术栈约束
Router SHALL 使用以下技术栈：
- 语言：Python 3.11+
- Web 框架：FastAPI 0.100+
- ASGI 服务器：Uvicorn
- 数据验证：Pydantic 2.x
- 异步运行时：asyncio

#### Scenario: Python 版本检查
- **WHEN** 编写新的 Router 代码
- **THEN** MUST 使用 Python 3.11+ 语法特性

#### Scenario: 异步优先
- **WHEN** 定义 API 端点
- **THEN** MUST 使用 async def，MUST NOT 使用同步函数（除非有特殊原因）

### Requirement: DDD 子域划分约束
Router SHALL 按 DDD 子域组织代码：
- **auth**: 认证与会话管理
- **transcription**: 语音转写调度
- **agent**: AI Agent 服务
- **health**: 健康检查
- **shared**: 共享基础设施

每个子域 MUST 包含：api.py、models.py、services.py（health 除外，仅需 api.py）

#### Scenario: 新增功能归属
- **WHEN** 需要新增功能
- **THEN** MUST 先确定归属子域，在对应目录下实现

#### Scenario: 子域目录结构
- **WHEN** 创建新的子域
- **THEN** MUST 包含 `__init__.py`、`api.py`、`models.py`、`services.py` 四个文件（health 除外）

#### Scenario: 共享基础设施归属
- **WHEN** 某个模块被多个子域使用
- **THEN** MUST 放入 `shared/` 目录，MUST NOT 放在任何业务子域内

### Requirement: API 设计约束
Router API SHALL 遵循以下约束：
- 路径格式：`/api/v{version}/{domain}/{resource}`
- 版本号 MUST 在路径中体现
- 资源名 MUST 使用复数形式（如 `/sessions`）
- 动作 MUST 使用 HTTP 动词表达，避免动词路径

#### Scenario: API 路径设计
- **WHEN** 设计新的 API 端点
- **THEN** MUST 遵循 `/api/v1/{domain}/{resource}` 格式

#### Scenario: 资源命名
- **WHEN** 定义资源端点
- **THEN** MUST 使用复数名词（如 `/sessions`，非 `/session`）

### Requirement: 请求响应模型约束
Router SHALL 使用 Pydantic 定义请求响应模型：
- 请求模型 MUST 继承 BaseModel
- 响应模型 MUST 定义 model_config 启用 from_attributes
- 字段 MUST 使用 snake_case 命名
- 可选字段 MUST 使用 `| None` 语法

#### Scenario: 请求模型定义
- **WHEN** 定义 API 请求体
- **THEN** MUST 使用 Pydantic BaseModel，字段使用 snake_case

#### Scenario: 响应模型定义
- **WHEN** 定义 API 响应体
- **THEN** MUST 启用 from_attributes 以支持 ORM 转换

### Requirement: 错误处理约束
Router SHALL 使用统一的错误处理：
- 业务错误 MUST 定义为自定义 Exception
- HTTP 错误 MUST 使用 HTTPException
- 错误响应格式：`{"code": "ERROR_CODE", "message": "描述", "detail": {}}`
- 500 错误 MUST NOT 暴露内部堆栈

#### Scenario: 业务错误定义
- **WHEN** 定义业务错误
- **THEN** MUST 继承自定义 BaseException，包含 code 和 message

#### Scenario: 错误响应格式
- **WHEN** 返回错误响应
- **THEN** MUST 包含 code、message 字段，可选 detail

### Requirement: 中间件约束
Router SHALL 使用以下中间件：
- 认证中间件：验证 Bearer Token
- 日志中间件：记录请求/响应
- CORS 中间件：配置允许的来源
- 中间件顺序：CORS → Logging → Auth

#### Scenario: 认证中间件
- **WHEN** 请求需要认证的端点
- **THEN** MUST 通过认证中间件验证 Token

#### Scenario: 中间件顺序
- **WHEN** 配置中间件
- **THEN** MUST 按 CORS → Logging → Auth 顺序注册

### Requirement: 依赖注入约束
Router SHALL 使用 FastAPI 依赖注入：
- Service MUST 通过 Depends() 注入
- 配置 MUST 通过 shared/config.py 的 get_config() 获取
- 认证 MUST 通过 shared/auth_middleware.py 的 verify_token 注入

#### Scenario: Service 注入
- **WHEN** API 端点需要 Service
- **THEN** MUST 使用 Depends() 注入，MUST NOT 直接实例化

#### Scenario: 配置获取
- **WHEN** 需要读取配置
- **THEN** MUST 通过 `from app.shared.config import get_config` 获取

#### Scenario: 认证注入
- **WHEN** API 端点需要认证
- **THEN** MUST 通过 `from app.shared.auth_middleware import verify_token` 注入

### Requirement: 外部服务集成约束
Router 集成外部服务 SHALL 遵循：
- Azure Blob：通过 shared/blob_storage.py
- Azure Speech：通过 shared/azure_speech.py
- Redis：通过 shared/redis.py
- LLM：通过 shared/llm.py
- 外部调用 MUST 有超时设置和重试机制

#### Scenario: Azure Blob 调用
- **WHEN** 需要操作 Azure Blob
- **THEN** MUST 通过 shared/blob_storage.py，设置超时和重试

#### Scenario: Redis 调用
- **WHEN** 需要缓存操作
- **THEN** MUST 通过 shared/redis.py，处理连接异常

#### Scenario: LLM 调用
- **WHEN** 需要调用 LLM 服务
- **THEN** MUST 通过 shared/llm.py，设置超时和重试

#### Scenario: Azure Speech 调用
- **WHEN** 需要调用 Azure Speech 服务
- **THEN** MUST 通过 shared/azure_speech.py，设置超时和重试

### Requirement: Agent 检查清单
Agent 在实现 Router 代码前 SHALL 检查：
- [ ] 使用 Python 3.11+ 语法
- [ ] API 端点使用 async def
- [ ] 代码放在正确的子域目录（auth/transcription/agent/health/shared）
- [ ] 使用 Pydantic 定义模型
- [ ] 错误使用统一格式
- [ ] Service 通过 Depends() 注入
- [ ] 外部调用有超时和重试
- [ ] API 路径符合规范
- [ ] 共享基础设施从 shared/ 导入
- [ ] 依赖方向为 `业务子域 → shared`

#### Scenario: 代码审查
- **WHEN** Agent 完成 Router 代码实现
- **THEN** MUST 逐项检查清单，确保全部通过
