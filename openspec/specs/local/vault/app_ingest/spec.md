# spec.local.vault.app_ingest

> 数据摄入编排，接收 Worker 的原始转写结果，触发 vault 内部后处理链（声纹→摘要→上下文）

## Purpose

提供 vault 的 HTTP 数据摄入接口，接收 Worker 转写结果，编排异步后处理链（声纹匹配→摘要生成→上下文生成），管理 Agent 结果写入和健康检查。

## Requirements

### Requirement: 转写数据摄入
vault SHALL 提供 HTTP 接口接收 Worker 完成的原始转写数据，写入文件系统并触发后处理链。

#### Scenario: 接收原始转写结果
- **WHEN** Worker POST `/ingest/transcription`，payload 包含 conv_id（`conv_YYYYMMDD_HHmmss` 格式）、recorded_at、source、duration_ms、srt_content、language、audio_path（原始音频引用路径）
- **THEN** vault MUST：
  1. 创建会话目录 `conversations/YYYYMM/conv_xxx/`
  2. 写入 `conv.srt`（SRT 原文，保持 `[spk_NN]` 标签）
  3. 从 SRT 解析生成初始 `speakers.json`（name/voiceprint_id 为 null）
  4. 写入 `meta.json`
  5. 更新 index.db（conversations + utterances + FTS5）
  6. 返回 201
  7. 异步触发后处理链

#### Scenario: 幂等写入
- **WHEN** Worker 因重试对同一 conv_id 重复提交
- **THEN** vault MUST 幂等处理：若会话目录已存在且 conv.srt 内容一致则返回 200

#### Scenario: 参数校验失败
- **WHEN** 请求缺少必要字段或 conv_id 格式不合法
- **THEN** vault MUST 返回 422

#### Scenario: 写入原子性
- **WHEN** 文件写入或索引更新过程中发生错误
- **THEN** vault MUST 清理已写入的部分文件，回滚 index.db 事务，返回 500

### Requirement: 后处理链编排
vault SHALL 在转写数据摄入完成后，自动编排异步后处理链：声纹匹配 → 摘要生成 → 上下文生成。

#### Scenario: 后处理链触发
- **WHEN** 转写数据成功写入文件系统和索引
- **THEN** MUST 异步触发后处理链，摄入接口立即返回（不等待后处理完成）

#### Scenario: 后处理链顺序
- **WHEN** 后处理链执行
- **THEN** MUST 按顺序执行：声纹匹配 → 摘要生成 → 上下文生成（后续步骤依赖前序结果）

#### Scenario: 后处理步骤独立
- **WHEN** 后处理链中某一步骤失败
- **THEN** MUST 记录错误并跳过该步骤，继续执行后续步骤（如声纹失败仍可生成摘要，只是使用 spk_NN 而非姓名）

#### Scenario: 后处理链状态查询
- **WHEN** 请求 GET `/ingest/status/{conv_id}`
- **THEN** MUST 返回该会话的后处理链状态：各步骤（voiceprint/summary/context）的状态（pending/processing/completed/failed/skipped）

#### Scenario: 后处理步骤重试
- **WHEN** 请求 POST `/ingest/retry/{conv_id}/{step}`（step = voiceprint/summary/context）
- **THEN** MUST 重新执行指定步骤

### Requirement: 声纹匹配步骤
vault 后处理链 SHALL 包含声纹匹配步骤，调用 dom_voiceprint 能力。

#### Scenario: 声纹匹配执行
- **WHEN** 后处理链执行到声纹匹配步骤
- **THEN** MUST 调用 dom_voiceprint 对该会话执行声纹匹配，更新 speakers.json 和 index.db

#### Scenario: 声纹匹配被禁用
- **WHEN** 配置 `voiceprint_enabled: false`
- **THEN** MUST 跳过声纹匹配步骤，状态标记为 skipped

### Requirement: 摘要生成步骤
vault 后处理链 SHALL 包含摘要生成步骤，调用 dom_summarize 能力。

#### Scenario: 摘要生成执行
- **WHEN** 后处理链执行到摘要生成步骤（声纹匹配完成后）
- **THEN** MUST 调用 dom_summarize 生成摘要，写入 summary.md

#### Scenario: 摘要生成被禁用
- **WHEN** 配置 `summarize_enabled: false`
- **THEN** MUST 跳过摘要生成步骤，状态标记为 skipped

### Requirement: 上下文生成步骤
vault 后处理链 SHALL 包含上下文生成步骤，调用 dom_summarize 能力。

#### Scenario: 上下文生成执行
- **WHEN** 后处理链执行到上下文生成步骤（摘要生成完成后）
- **THEN** MUST 调用 dom_summarize 生成会话级 hemory.md

#### Scenario: 上下文生成被禁用
- **WHEN** 配置 `summarize_enabled: false`
- **THEN** MUST 跳过上下文生成步骤，状态标记为 skipped

### Requirement: Agent 结果摄入
vault SHALL 提供 HTTP 接口接收 Agent 生成的结果文件。

#### Scenario: 接收 Agent 结果
- **WHEN** POST `/ingest/agent-result`，payload 包含 conv_id、agent_name、content、file_ext
- **THEN** vault MUST 写入 `conv_xxx/agents/{agent_name}_{sequence}.{ext}`，sequence 自动递增

#### Scenario: 会话不存在
- **WHEN** conv_id 在 vault 中不存在
- **THEN** vault MUST 返回 404

### Requirement: 摄入接口认证
vault 的摄入接口 SHALL 使用 JWT access token 进行用户级认证。

#### Scenario: JWT 认证
- **WHEN** 请求 vault 的 POST /ingest/* 接口
- **THEN** MUST 在 Authorization header 中携带 `Bearer <access_token>`
- **THEN** vault MUST 验证 JWT 签名（使用 router 的 RSA 公钥）
- **THEN** vault MUST 验证 iss、aud、exp
- **THEN** vault MUST 从 sub 字段提取 user_id

#### Scenario: 未认证请求
- **WHEN** 请求未携带 Authorization header 或 token 无效
- **THEN** vault MUST 返回 401，错误码 `MISSING_TOKEN` 或 `INVALID_TOKEN`

#### Scenario: Token 过期
- **WHEN** access token 已过期
- **THEN** vault MUST 返回 401，错误码 `TOKEN_EXPIRED`
- **THEN** 客户端 MUST 刷新 token 后重试

### Requirement: RSA 公钥获取
Vault SHALL 从 router 获取 RSA 公钥用于 JWT 验证。

#### Scenario: 启动时获取公钥
- **WHEN** vault 启动
- **THEN** MUST 从 router 的 `/api/v1/auth/.well-known/jwks.json` 获取 JWKS
- **THEN** MUST 将公钥缓存在内存中
- **THEN** 获取失败时 MUST 阻止启动并记录错误日志

#### Scenario: 公钥定期刷新
- **WHEN** vault 运行中
- **THEN** MUST 每小时刷新一次公钥缓存
- **THEN** 刷新失败时 MUST 继续使用旧缓存，记录 WARN 日志

#### Scenario: 验证失败时刷新公钥
- **WHEN** JWT 验证失败且公钥缓存未过期
- **THEN** MUST 尝试从 router 重新获取公钥
- **THEN** 使用新公钥重试验证一次
- **THEN** 仍然失败则返回 401

### Requirement: 用户数据隔离
Vault SHALL 使用 JWT 中的 user_id 隔离用户数据。

#### Scenario: 数据写入隔离
- **WHEN** 接收转写数据摄入请求
- **THEN** MUST 从 JWT 提取 user_id
- **THEN** MUST 将数据写入 `{vault_data_path}/{user_id}/conversations/...`
- **THEN** MUST 在 index.db 中记录 user_id

#### Scenario: 跨用户访问防护
- **WHEN** 验证 JWT 后提取的 user_id 与请求路径中的 user_id 不匹配
- **THEN** MUST 返回 403，错误码 `FORBIDDEN`

### Requirement: 本地 JWT 验证
Vault SHALL 完全本地化验证 JWT，不依赖 Redis 或 router API。

#### Scenario: 无网络依赖验证
- **WHEN** 验证 access token
- **THEN** MUST 仅使用内存中的 RSA 公钥
- **THEN** MUST NOT 调用 router API 或 Redis
- **THEN** 验证延迟 MUST 小于 1ms

#### Scenario: Redis 不可用时仍可验证
- **WHEN** Redis 不可用
- **THEN** vault MUST 仍能验证 access token 并接收摄入请求

### Requirement: 认证中间件集成
Vault SHALL 使用 FastAPI 依赖注入实现认证中间件。

#### Scenario: 中间件注入
- **WHEN** 定义摄入接口
- **THEN** MUST 使用 `Depends(verify_jwt_token)` 注入认证依赖
- **THEN** 验证通过后 MUST 将 user_id 注入到端点函数参数

#### Scenario: 中间件复用
- **WHEN** 多个端点需要认证
- **THEN** MUST 复用同一个 `verify_jwt_token` 依赖函数
- **THEN** MUST NOT 在每个端点重复实现验证逻辑

### Requirement: 健康检查
vault SHALL 提供健康检查端点。

#### Scenario: 健康检查
- **WHEN** GET `/health`
- **THEN** vault MUST 返回 200，包含 index.db 状态、文件系统可写状态、声纹模型加载状态、会话总数

#### Scenario: 存储不可用
- **WHEN** 文件系统不可写或 index.db 无法访问
- **THEN** 健康检查 MUST 返回 503
