## 1. Vault MCP 模块基础设施

- [x] 1.1 在 `vault/pyproject.toml` 的 dependencies 中新增 `mcp>=1.8.0`
- [x] 1.2 创建 `vault/src/hemory_vault/mcp/__init__.py`
- [x] 1.3 创建 `vault/src/hemory_vault/mcp/server.py`：初始化 FastMCP 实例，配置 SSE transport
- [x] 1.4 创建 `vault/src/hemory_vault/mcp/auth.py`：实现双重认证（设备 API Key + JWT fallback）

## 2. MCP Tools 实现

- [x] 2.1 创建 `vault/src/hemory_vault/mcp/tools.py`：注册 4 个 MCP tools
- [x] 2.2 实现 `list_conversations` tool：调用 `core_data/queries.list_conversations()`，支持 `start_date`、`end_date`、`limit`、`offset` 参数
- [x] 2.3 实现 `get_conversation` tool：调用 `core_data/queries.get_conversation()`，返回 meta、speakers、summary、srt_content
- [x] 2.4 实现 `get_timeline` tool：调用 `core_data/filesystem.read_timeline()`，支持 `date` 参数（YYYY-MM-DD 格式）
- [x] 2.5 实现 `search_utterances` tool：调用 `core_data/search.search_utterances()`，支持 `keyword`、`start_date`、`end_date`、`speaker`、`context_window`、`limit` 参数

## 3. MCP 端点挂载

- [x] 3.1 在 `vault/src/hemory_vault/ingest/api.py` 的 `create_app()` 中挂载 MCP SSE 端点到 `/mcp/sse` 路径
- [x] 3.2 确保 MCP 端点与现有 REST API 共存，不影响已有路由
- [x] 3.3 确保 `/mcp/keys` router 在 `/mcp` SSE mount 之前注册（避免路由拦截）

## 4. 设备 API Key 管理

- [x] 4.1 创建 `vault/src/hemory_vault/mcp/keys.py`：API Key CRUD（创建/验证/列表/撤销/删除），使用 `{user_id}/mcp.json` + `mcp_keys_index.json` 存储
- [x] 4.2 创建 `vault/src/hemory_vault/mcp/api.py`：REST 端点 `POST/GET/DELETE /mcp/keys`（需 JWT 认证）
- [x] 4.3 更新 `auth.py`：`authenticate_token()` 支持 `hmk_` 前缀走 API Key 验证，其余走 JWT
- [x] 4.4 更新 `server.py`：SSE 连接和消息认证使用 `authenticate_token` 统一入口

## 5. iOS App MCP 设备管理

- [x] 5.1 创建 `app/Hemory/Presentation/Views/MCPServerShareView.swift`：设备连接管理视图
- [x] 5.2 实现创建设备连接：输入设备名称 → `POST /mcp/keys` → 显示配置 JSON + 复制按钮
- [x] 5.3 实现已连接设备列表：`GET /mcp/keys` → 显示设备名、脱敏 Key、最近使用时间
- [x] 5.4 实现撤销设备：`DELETE /mcp/keys/{prefix}` → 刷新列表
- [x] 5.5 在 `SettingsView.swift` 的「数据」section 新增「MCP 服务器」行，点击弹出 MCPServerShareView sheet

## 6. 测试与验证

- [x] 6.1 编写 MCP tools 单元测试（19 个）：验证 list_conversations、get_conversation、get_timeline、search_utterances
- [x] 6.2 编写 MCP 认证测试（7 个）：验证 Bearer token 提取、JWT 验证、过期处理
- [x] 6.3 编写 API Key 管理测试（10 个）：验证创建、验证、列表脱敏、撤销、删除、多设备独立、last_used_at 更新
- [x] 6.4 编写双重认证测试（3 个）：验证 API Key 认证、撤销后拒绝、JWT fallback
- [x] 6.5 使用 MCP Inspector 或 Claude Desktop 进行端到端测试：验证 SSE 连接、tool 调用、数据返回
- [x] 6.6 运行现有 Vault 测试套件，确保 MCP 集成不破坏已有功能（333 passed，3 pre-existing failures）
