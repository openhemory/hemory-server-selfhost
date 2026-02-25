## Why

用户需要通过 MCP (Model Context Protocol) 让 AI 助手（如 Claude Desktop、Cursor 等）访问自己的 Hemory Vault 数据（对话记录、时间线、摘要等）。Vault 已经具备完整的数据存储和查询能力，但缺少 MCP 协议层暴露给外部 AI 工具。iOS App 登录后已持有 vault endpoint 地址和 access token，是管理 MCP 设备连接的天然入口。

## What Changes

- Vault 新增 MCP 协议端点（SSE transport），支持 JWT 和设备 API Key 双重认证
- Vault 新增设备 API Key 管理系统，每个 MCP 客户端使用独立的 `hmk_` 前缀 API Key，存储在用户目录 `mcp.json` + 全局 `mcp_keys_index.json`
- Vault 新增 REST API（`/mcp/keys`）供 iOS App 创建、列表、撤销设备 Key
- MCP 初期仅暴露已实现的查询能力：时间线查询、对话列表、对话详情、全文搜索
- iOS App 新增「MCP 服务器」管理界面，支持创建设备连接、查看已连接设备、撤销单个设备、复制 MCP 配置 JSON
- 未完成的功能（topic 提取、per-person 上下文、agent 结果查询等）暂不实现，留给后续 change

## Capabilities

### New Capabilities
- `inf_mcp-server`: Vault 侧 MCP 协议服务端实现，包括 SSE transport、tool 注册、设备 API Key 认证、Key 管理 REST API
- `ui_mcp-share`: iOS App 侧 MCP 设备连接管理功能，创建/列表/撤销设备 Key，生成标准 MCP 客户端配置

### Modified Capabilities
（无需修改现有 spec，MCP 层是纯新增，底层数据查询复用现有实现）

## Impact

- **Vault**: 新增 `mcp/` 模块（auth.py、tools.py、server.py、keys.py、api.py），依赖 `mcp` Python SDK，挂载到现有 FastAPI app
- **iOS App**: 新增设备管理 UI 视图 + API Key 创建/撤销网络请求，依赖现有 `AuthManager` 和 `KeychainService`
- **依赖**: Vault 新增 `mcp>=1.8.0` Python 包依赖
- **API**: 新增 `/mcp/sse` 端点（SSE transport）+ `/mcp/keys` 端点（Key 管理），不影响现有 API
- **存储**: 用户目录新增 `mcp.json`，vault 根目录新增 `mcp_keys_index.json`
- **安全**: 设备 API Key 长期有效、不过期，可随时撤销单个设备；同时保留 JWT 认证兼容
