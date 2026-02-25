## Context

**背景**：Vault 已经是用户核心数据的 Single Source of Truth，存储对话、时间线、摘要、声纹等数据，并提供 FastAPI REST API。iOS App 通过 Router 登录后获得 `vaultEndpoint` 和 JWT `accessToken`，存储在 Keychain 中。

**现状**：
- Vault 使用 FastAPI + JWT 认证（从 Router JWKS 验证）
- 已有查询能力：`/timeline/*`（时间线）、`list_conversations`、`get_conversation`、`search_utterances`（全文搜索）
- iOS App 已有 `AuthManager.getVaultEndpoint()` 和 `KeychainService` 管理 token

**约束**：
- 不能破坏现有 REST API 和认证机制
- MCP 认证需要支持设备级 API Key（长期有效、可独立撤销），同时兼容 JWT token
- iOS App 需要提供设备连接管理界面（创建/列表/撤销）
- 初期只暴露已实现的查询功能，未完成的功能（topic、per-person context）不实现

**利益相关方**：
- 用户：通过 Claude Desktop、Cursor 等 AI 工具访问自己的 Hemory 数据
- Vault 开发者：需要维护 MCP 协议层和 API Key 管理
- iOS App 开发者：需要实现设备管理 UI

## Goals / Non-Goals

**Goals:**
- Vault 提供标准 MCP 协议端点，支持 SSE 或 Streamable HTTP transport
- 复用现有 JWT 认证，MCP 请求携带 `Authorization: Bearer <token>`
- iOS App 提供「分享 MCP 服务器」功能，生成标准 MCP 客户端配置（JSON 格式）
- 初期暴露 4 个 MCP tools：
  - `list_conversations` - 列出对话（支持时间范围、分页）
  - `get_conversation` - 获取对话详情（含 SRT、speakers、summary）
  - `get_timeline` - 获取时间线（按日期）
  - `search_utterances` - 全文搜索（支持关键词、时间、说话人过滤）

**Non-Goals:**
- 不实现 stdio transport（MCP over stdio 仅适用于本地进程，不适合远程 Vault）
- 不暴露未完成的功能（topic 提取、per-person context、agent 结果查询）
- 不实现 MCP resources 或 prompts（初期仅 tools）
- 不修改现有 REST API 或认证逻辑
- 不在 iOS App 内嵌 MCP 客户端（仅分享配置，由外部工具连接）

## Decisions

### 1. MCP Transport 选择：Streamable HTTP（推荐）或 SSE

**决策**：优先使用 **Streamable HTTP**，fallback 到 SSE

**理由**：
- Streamable HTTP 是 MCP SDK 1.8.0+ 推荐的生产部署方式，支持无状态、水平扩展、负载均衡
- SSE 需要长连接，对 serverless 部署不友好，但实现更简单
- FastMCP 同时支持两种 transport，可以都暴露（`/mcp` 和 `/sse`）

**实现**：
```python
from fastapi import FastAPI
from mcp.server.fastmcp import FastMCP

app = FastAPI()
mcp = FastMCP("hemory-vault")

# 挂载 Streamable HTTP (推荐)
app.mount("/mcp", mcp.get_asgi_app())

# 可选：同时挂载 SSE (兼容旧客户端)
from mcp.server.sse import SseServerTransport
app.mount("/sse", create_sse_server(mcp))
```

**备选方案**：
- 仅 SSE：实现简单，但不支持水平扩展
- 仅 Streamable HTTP：最佳实践，但需要客户端支持（Claude Desktop 2025+ 支持）

### 2. 认证集成：设备 API Key + JWT 双重认证

**决策**：MCP 认证优先使用设备级 API Key（`hmk_` 前缀），同时兼容 JWT token 作为 fallback。参考 Notion MCP 的 Integration Token 模式，每个 MCP 客户端设备使用独立的长期有效 API Key。

**理由**：
- JWT token 会过期（默认 30 天），导致 MCP 连接频繁失效，用户体验差
- 设备 API Key 长期有效，不依赖 JWT 过期机制
- 每个设备独立 Key，可以单独撤销（如撤销 Cursor 但保留 Claude Desktop）
- 参考 Notion 的做法：自托管版使用 Integration Token，托管版使用 OAuth；Hemory 场景更适合 Integration Token 模式
- 保留 JWT 兼容，方便开发调试和过渡期使用

**存储方案**：使用 JSON 文件而非数据库，符合 Vault 现有文件系统存储模式
- `{user_id}/mcp.json` — 用户级 Key 详情（device_name、created_at、last_used_at、revoked）
- `mcp_keys_index.json` — 全局 key→user_id 反查索引（vault 根目录）

**API Key 格式**：`hmk_` + 64 字符随机 hex（256-bit）

**认证流程**：
```python
def authenticate_token(token: str, backend: StorageBackend) -> str:
    """认证 token，返回 user_id。优先 API Key，fallback JWT。"""
    if token.startswith("hmk_"):
        user_id = verify_api_key(backend, token)
        if not user_id:
            raise ValueError("Invalid or revoked API key")
        return user_id
    return extract_user_id_from_token(token)  # JWT fallback
```

**Key 管理 REST API**（需 JWT 认证，供 iOS App 调用）：
- `POST /mcp/keys` — 创建新 Key（参数：`device_name`），返回完整 Key（仅显示一次）
- `GET /mcp/keys` — 列出用户所有 Key（Key 脱敏显示）
- `DELETE /mcp/keys/{prefix}` — 撤销指定 Key

**MCP 客户端配置**：
```json
{
  "mcpServers": {
    "hemory-vault": {
      "transport": { "type": "sse", "url": "https://hemory.net/mcp/sse" },
      "headers": { "Authorization": "Bearer hmk_a1b2c3d4..." }
    }
  }
}
```

**备选方案**：
- 仅 JWT 认证：简单但 token 过期导致体验差，无法区分设备
- OAuth 2.0 + PKCE：Notion 托管版方案，过于复杂，不适合自托管场景
- 数据库存储 Key：增加依赖，不符合 Vault 文件系统优先的设计哲学

### 3. MCP Tools 设计：映射到现有查询 API

**决策**：每个 MCP tool 直接调用现有的 `core_data/queries.py` 和 `timeline/` 模块，不重复实现查询逻辑

**理由**：
- 避免代码重复，保持单一数据源
- 现有查询逻辑已经过测试和优化
- MCP tool 仅作为协议适配层

**Tool 映射**：

| MCP Tool | 现有模块 | 参数 | 返回 |
|----------|---------|------|------|
| `list_conversations` | `queries.list_conversations()` | `start_date`, `end_date`, `limit`, `offset` | 对话列表（id, title, recorded_at, duration_ms） |
| `get_conversation` | `queries.get_conversation()` | `conv_id` | 对话详情（meta, speakers, summary, srt） |
| `get_timeline` | `timeline/api.py` | `date` (YYYY-MM-DD) | 时间线 segments（base_name, duration, speakers） |
| `search_utterances` | `search.search_utterances()` | `keyword`, `start_date`, `end_date`, `speaker`, `limit` | 搜索结果（utterance + context） |

**实现示例**：
```python
@mcp.tool()
async def list_conversations(
    start_date: str | None = None,
    end_date: str | None = None,
    limit: int = 20,
    offset: int = 0,
    user_id: str = Depends(mcp_auth_middleware)
) -> dict:
    """列出用户的对话记录"""
    db_path = get_db_path(config.vault_data_path, user_id)
    conn = connect(db_path)
    try:
        return queries.list_conversations(conn, limit, offset, start_date, end_date)
    finally:
        conn.close()
```

### 4. iOS App 设备管理：创建/列表/撤销 MCP 设备连接

**决策**：在 SettingsView 的「数据」section 新增「MCP 服务器」行，点击后弹出设备连接管理 sheet，支持创建新设备、查看已连接设备、撤销单个设备

**理由**：
- 用户已经熟悉 SettingsView 的布局
- 设备级 API Key 需要管理界面（创建、查看、撤销），不能只是简单的复制配置
- 每个设备独立 Key，用户可以精确控制哪些 AI 工具有权访问数据

**UI 流程**：
1. 用户点击「MCP 服务器」→ 弹出设备管理 sheet
2. 点击右上角 + → 输入设备名称（如 "Claude Desktop"）→ 创建
3. 创建成功后显示完整 MCP 配置 JSON + 「复制配置」按钮 + 警告「API Key 仅显示一次」
4. 已连接设备列表显示：设备名、脱敏 Key、最近使用时间、撤销按钮
5. 点击「撤销」→ 该设备 Key 失效，MCP 连接断开

**网络请求**：
- `POST /mcp/keys` — 创建设备 Key（JWT 认证）
- `GET /mcp/keys` — 列出设备 Key（JWT 认证）
- `DELETE /mcp/keys/{prefix}` — 撤销设备 Key（JWT 认证）

**配置格式**（Claude Desktop / Cursor）：
```json
{
  "mcpServers": {
    "hemory-vault": {
      "transport": {
        "type": "sse",
        "url": "https://hemory.net/mcp/sse"
      },
      "headers": {
        "Authorization": "Bearer hmk_a1b2c3d4..."
      }
    }
  }
}
```

### 5. 依赖管理：新增 mcp Python SDK

**决策**：在 `vault/pyproject.toml` 中新增 `mcp` 依赖

**理由**：
- MCP Python SDK 是官方实现，提供 FastMCP、SSE transport、Streamable HTTP 支持
- 版本要求：`mcp>=1.8.0`（支持 Streamable HTTP）

**修改**：
```toml
[project]
dependencies = [
    # ... 现有依赖
    "mcp>=1.8.0",
]
```

## Risks / Trade-offs

### Risk 1: API Key 泄露风险
**影响**：设备 API Key 长期有效，泄露后攻击者可持续访问用户数据

**缓解**：
- API Key 仅在创建时显示一次，iOS App 不存储完整 Key
- 用户可随时在 iOS App 中撤销单个设备的 Key
- Key 使用 256-bit 随机生成（`secrets.token_hex(32)`），暴力破解不可行
- `last_used_at` 字段帮助用户识别异常活跃的 Key
- 未来可考虑添加 IP 白名单或使用频率告警

### Risk 2: mcp_keys_index.json 并发写入
**影响**：多个请求同时创建/撤销 Key 时可能导致索引文件损坏

**缓解**：
- 当前单用户场景下并发概率极低（Key 管理操作频率很低）
- 未来可添加文件锁（`fcntl.flock`）或迁移到 SQLite
- `verify_api_key` 的 `last_used_at` 更新是最频繁的写操作，但单用户下不会并发

### Risk 3: MCP 协议变更
**影响**：MCP 是新兴协议，可能有 breaking changes

**缓解**：
- 锁定 `mcp` SDK 版本（`mcp>=1.8.0`）
- 关注 MCP 官方 changelog，及时更新
- 初期仅暴露稳定的 tools，不使用实验性功能

### Risk 4: 性能问题（大量查询）
**影响**：MCP 客户端可能频繁调用 tools，导致 Vault 负载增加

**缓解**：
- 复用现有查询逻辑的分页和限流机制（`limit` 参数）
- `verify_api_key` 每次请求都读写文件（更新 `last_used_at`），高频场景下可考虑内存缓存
- 未来可考虑缓存热点查询结果

### Trade-off 1: JSON 文件 vs 数据库存储 Key
**决策**：使用 `{user_id}/mcp.json` + `mcp_keys_index.json` 而非 SQLite

**理由**：
- 符合 Vault 现有文件系统优先的设计哲学
- Key 数量少（每用户通常 1-5 个设备），JSON 文件足够
- 避免引入新的数据库表和迁移逻辑
- 代价：并发写入需要额外处理（当前场景下可接受）

### Trade-off 2: 保留 JWT 兼容
**决策**：同时支持 API Key 和 JWT 认证

**理由**：
- 开发调试时可直接用 JWT 测试 MCP，无需创建 Key
- 过渡期兼容，未来可考虑仅保留 API Key
- 代价：认证逻辑稍复杂（需判断 token 前缀）

### Trade-off 3: 初期功能有限
**决策**：仅暴露 4 个基础 tools，不实现 topic、per-person context 等高级功能

**理由**：
- 快速验证 MCP 集成可行性
- 避免暴露未完成的功能导致用户困惑
- 后续可逐步增加 tools

## Migration Plan

### 部署步骤

1. **Vault 侧**：
   - 安装 `mcp>=1.8.0` 依赖
   - 新增 `vault/src/hemory_vault/mcp/` 模块（auth.py、keys.py、tools.py、server.py、api.py）
   - 在 `ingest/api.py` 中注册 `/mcp/keys` router（在 `/mcp` mount 之前）并挂载 MCP SSE 端点
   - 测试 MCP tools（使用 MCP Inspector 或 Claude Desktop）

2. **iOS App 侧**：
   - 新增 `MCPServerShareView.swift`（设备连接管理视图）
   - 在 `SettingsView.swift` 的「数据」section 添加「MCP 服务器」行
   - 测试设备创建、列表、撤销功能

### Rollback 策略

- MCP 端点和 Key 管理是新增功能，不影响现有 REST API
- 如果出现问题，可以在 `ingest/api.py` 中注释掉 MCP 相关代码，重启 Vault 即可回滚
- 用户已创建的 `mcp.json` 和 `mcp_keys_index.json` 文件不影响其他功能
- iOS App 侧可以隐藏「MCP 服务器」入口

### 兼容性

- **向后兼容**：不修改现有 API，MCP 是纯新增
- **向前兼容**：MCP 协议版本锁定，避免 breaking changes
- **认证兼容**：同时支持设备 API Key 和 JWT token，平滑过渡

## Open Questions

1. **是否需要为 API Key 添加过期时间？**
   - 当前：Key 永不过期，用户手动撤销
   - 可选：支持创建时指定有效期，到期自动失效

2. **是否需要限制每用户的 Key 数量？**
   - 当前：无限制
   - 建议：后续可添加上限（如 10 个），防止滥用

3. **是否需要支持 MCP resources（如 `hemory://conversation/{id}`）？**
   - 建议：初期仅 tools，resources 可后续添加

4. **是否需要 verify_api_key 的内存缓存？**
   - 当前：每次请求读文件
   - 建议：高频场景下可添加 LRU 缓存，TTL 60s
