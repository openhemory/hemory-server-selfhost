# spec.domain.auth.auth-middleware (delta)

> 认证中间件扩展：支持 selfhost 模式下的 `hemory-vault` issuer

## MODIFIED Requirements

### Requirement: JWT Access Token 验证
认证中间件 SHALL 验证客户端提交的 JWT access token。

#### Scenario: 验证合法的 access token
- **WHEN** 请求携带有效的 access token
- **THEN** 中间件 MUST 使用 RSA 公钥验证 JWT 签名（RS256）
- **THEN** 中间件 MUST 验证 `iss` 为配置中指定的 issuer（cloud 模式为 `hemory-router`，selfhost 模式为 `hemory-vault`）
- **THEN** 中间件 MUST 验证 `aud` 为 `hemory`
- **THEN** 中间件 MUST 验证 `exp` 未过期
- **THEN** 中间件 MUST 从 `sub` 字段提取 user_id
- **THEN** 中间件 MUST 从 `sid` 字段提取 session_id（如存在）
- **THEN** 中间件 MUST 将 user_id 和 session_id 注入到请求上下文

#### Scenario: access token 无 sid claim
- **WHEN** access token 不包含 `sid` claim（selfhost 模式或旧版 Router 签发）
- **THEN** 中间件 MUST 正常通过验证
- **THEN** session_id MUST 为 None
- **THEN** 后续 session 回调验证 MUST 被跳过

## ADDED Requirements

### Requirement: JWTVerifier 双 key source 支持
JWTVerifier SHALL 支持从远程 JWKS 端点或本地 PEM 文件加载公钥。

#### Scenario: cloud 模式初始化（远程 JWKS）
- **WHEN** `auth_mode=cloud`
- **THEN** MUST 调用 `init_jwt_verifier(router_jwks_url)` 从 Router JWKS 端点获取公钥
- **THEN** `verify_token()` MUST 使用 `issuer="hemory-router"` 验证

#### Scenario: selfhost 模式初始化（本地 PEM）
- **WHEN** `auth_mode=selfhost`
- **THEN** MUST 调用 `init_jwt_verifier_local(public_key_path, kid)` 从本地 PEM 文件加载公钥
- **THEN** 加载后的公钥 MUST 缓存在内存中，无需定期刷新
- **THEN** `verify_token()` MUST 使用 `issuer="hemory-vault"` 验证

#### Scenario: issuer 参数化
- **WHEN** JWTVerifier 初始化时
- **THEN** MUST 接受 `expected_issuer` 参数
- **THEN** `verify_token()` 中的 `jwt.decode()` MUST 使用该 issuer 进行验证
- **THEN** 默认值 MUST 为 `hemory-router`（向后兼容）

#### Scenario: auth_middleware 无需改动
- **WHEN** `auth_middleware.py` 的 `verify_jwt_token()` 被调用
- **THEN** 它 MUST 继续调用 `get_jwt_verifier().verify_token(token)` 而不关心 key source
- **THEN** 返回的 `AuthInfo(user_id, session_id)` 结构 MUST 不变
