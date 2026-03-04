//
//  AuthManager.swift
//  Hemory
//
//  认证管理服务 — 持久化 token，启动时自动恢复会话
//  安全策略：token 有效 → 直接进入；token 过期/缺失 → 要求 Sign in with Apple
//  离线降级：router 不可用时通过 Face ID 进入离线模式
//

import Foundation
import AuthenticationServices
import os.log

actor AuthManager {
    static let shared = AuthManager()
    
    private let logger = Logger(subsystem: "app.hemory", category: "AuthManager")
    private let keychain = KeychainService.shared
    
    private var cachedAccessToken: String?
    private var cachedUser: User?
    private(set) var isVaultBound: Bool = false
    
    /// 外部更新绑定状态（绑定成功后调用）
    func setVaultBound(_ bound: Bool) {
        isVaultBound = bound
        try? keychain.saveVaultBound(bound)
    }
    
    private init() {}
    
    // MARK: - 401 Handling
    
    /// 收到 401 后调用：清空本地认证数据并通知 UI 强制重新登录
    /// 安全策略：token 失效 → 立即登出 → UI 回到登录页
    func handleUnauthorized() async {
        logger.warning("Received 401 Unauthorized — clearing auth and forcing re-login")
        try? keychain.clearAllAuthData()
        cachedAccessToken = nil
        cachedUser = nil
        isVaultBound = false
        
        // 通知 UI 层（AppState 监听此通知）
        await MainActor.run {
            NotificationCenter.default.post(name: .authSessionInvalidated, object: nil)
        }
    }
    
    // MARK: - Public API
    
    /// 启动时恢复会话：检查已保存的 token 是否有效
    /// token 有效 → 恢复缓存状态，直接进入主界面
    /// token 过期/缺失 → 清空 token，要求重新登录
    func restoreSessionOnLaunch() {
        if let token = try? keychain.getAccessToken(), !token.isEmpty, !isTokenExpired(token) {
            logger.info("Valid token found on launch, restoring session")
            cachedAccessToken = token
            cachedUser = try? keychain.getUserData()
            // nil = 迁移用户（从未持久化过），有有效 token 说明之前登录成功，视为已绑定
            isVaultBound = keychain.getVaultBound() ?? true
        } else if let refreshToken = try? keychain.getRefreshToken(), !refreshToken.isEmpty {
            // access token 过期但有 refresh token — 先恢复 session 状态，
            // 实际请求时 ensureValidToken() 会自动续期
            logger.info("Access token expired but refresh token available, restoring session for deferred refresh")
            cachedAccessToken = try? keychain.getAccessToken() // 过期的，但先存着
            cachedUser = try? keychain.getUserData()
            isVaultBound = keychain.getVaultBound() ?? true
        } else {
            logger.info("No valid token on launch, requiring login")
            try? keychain.clearAuthTokens()
            cachedAccessToken = nil
            cachedUser = nil
            isVaultBound = false
        }
    }
    
    func isAuthenticated() async -> Bool {
        // 有效 access token
        if let token = cachedAccessToken, !isTokenExpired(token) {
            return true
        }
        if let token = try? keychain.getAccessToken(), !token.isEmpty, !isTokenExpired(token) {
            cachedAccessToken = token
            return true
        }
        // access token 过期但有 refresh token — 视为已认证（会在请求时自动续期）
        if let refreshToken = try? keychain.getRefreshToken(), !refreshToken.isEmpty {
            return true
        }
        return false
    }
    
    func getCurrentUser() async -> User? {
        if let user = cachedUser { return user }
        if let userData = try? keychain.getUserData() {
            cachedUser = userData
            return userData
        }
        return nil
    }
    
    func ensureValidToken() async throws -> String {
        // 1. 尝试使用缓存的 access token（未过期）
        if let token = cachedAccessToken, !isTokenExpired(token) {
            return token
        }
        
        // 2. 尝试从 Keychain 读取（未过期）
        if let token = try? keychain.getAccessToken(), !isTokenExpired(token) {
            cachedAccessToken = token
            return token
        }
        
        // 3. access token 过期，尝试用 refresh token 续期
        if let refreshToken = try? keychain.getRefreshToken(), !refreshToken.isEmpty {
            logger.info("Access token expired, attempting refresh")
            do {
                let newToken = try await refreshAccessToken(refreshToken: refreshToken)
                return newToken
            } catch {
                logger.warning("Token refresh failed: \(error.localizedDescription)")
                // refresh 也失败了，走登出
            }
        }
        
        // 4. 无法续期，触发登出
        await handleUnauthorized()
        throw AuthError.notAuthenticated
    }
    
    private func refreshAccessToken(refreshToken: String) async throws -> String {
        let baseURL: String
        let refreshPath: String
        if ConnectionMode.current == .selfhost {
            baseURL = KeychainService.shared.getSelfHostVaultURL() ?? ""
            refreshPath = "/auth/refresh"
        } else {
            baseURL = EnvironmentConfig.shared.apiEndpoint
            refreshPath = "/api/v1/auth/refresh"
        }
        guard let url = URL(string: "\(baseURL)\(refreshPath)"), !baseURL.isEmpty else {
            logger.error("Token refresh failed: invalid URL (baseURL=\(baseURL))")
            throw AuthError.routerUnavailable
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 10
        
        let body: [String: Any] = ["refresh_token": refreshToken]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AuthError.routerUnavailable
        }
        
        guard (200...299).contains(httpResponse.statusCode) else {
            logger.error("Token refresh HTTP \(httpResponse.statusCode)")
            if httpResponse.statusCode == 401 {
                // refresh token 无效/已过期/被撤销
                throw AuthError.tokenExpired
            }
            throw AuthError.routerUnavailable
        }
        
        let tokenResponse = try JSONDecoder().decode(TokenResponse.self, from: data)
        
        // 保存新的 access token + refresh token（rotation）
        try keychain.saveAccessToken(tokenResponse.accessToken)
        try keychain.saveRefreshToken(tokenResponse.refreshToken)
        cachedAccessToken = tokenResponse.accessToken
        
        // 更新绑定状态和 vault endpoint
        if let bound = tokenResponse.bound {
            isVaultBound = bound
            try? keychain.saveVaultBound(bound)
        }
        if let vaultEndpoint = tokenResponse.vaultEndpoint {
            try? keychain.saveVaultEndpoint(vaultEndpoint)
        }
        
        // 同步新 token 到 Watch
        let accessToken = tokenResponse.accessToken
        let newRefreshToken = tokenResponse.refreshToken
        let userId = tokenResponse.userId
        let vaultEndpoint = tokenResponse.vaultEndpoint
        let bound = tokenResponse.bound
        await MainActor.run {
            WatchConnectivityService.shared.syncTokensToWatch(
                accessToken: accessToken,
                refreshToken: newRefreshToken,
                userId: userId,
                vaultEndpoint: vaultEndpoint,
                bound: bound
            )
        }
        
        logger.info("Token refreshed successfully")
        return tokenResponse.accessToken
    }
    
    // MARK: - Selfhost Login
    
    func signInSelfHost(vaultURL: String, password: String, lanURL: String? = nil, tunnelURL: String? = nil) async throws -> User {
        let url = URL(string: "\(vaultURL)/auth/login")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 10
        
        let body: [String: Any] = ["username": "admin", "password": password]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AuthError.routerUnavailable
        }
        
        switch httpResponse.statusCode {
        case 200...299:
            let tokenResponse = try JSONDecoder().decode(TokenResponse.self, from: data)
            
            try keychain.saveAccessToken(tokenResponse.accessToken)
            try keychain.saveRefreshToken(tokenResponse.refreshToken)
            cachedAccessToken = tokenResponse.accessToken
            
            try keychain.saveSelfHostVaultURL(vaultURL)
            
            // 保存 LAN 和 Tunnel URL（如果提供）
            if let lan = lanURL {
                try? keychain.saveSelfHostLanURL(lan)
            }
            if let tunnel = tunnelURL {
                try? keychain.saveSelfHostTunnelURL(tunnel)
            }
            
            ConnectionMode.current = .selfhost
            isVaultBound = true
            try? keychain.saveVaultBound(true)
            
            // 绑定用户目录（基于服务端返回的 userId）
            let serverUserId = tokenResponse.userId
            try? keychain.saveLastAppleUserId(serverUserId)
            let dirName = UserDirectoryBindingService.shared.autoBindUser(serverUserId)
            logger.info("Selfhost login: userId=\(serverUserId.prefix(10))..., directory=\(dirName)")
            
            let user = User(appleUserId: serverUserId)
            try keychain.saveUserData(user)
            cachedUser = user
            
            // 确保用户数据目录存在
            await FileSystemService.shared.setupBaseDirectories()
            
            let accessToken = tokenResponse.accessToken
            let refreshToken = tokenResponse.refreshToken
            let userId = tokenResponse.userId
            await MainActor.run {
                WatchConnectivityService.shared.syncTokensToWatch(
                    accessToken: accessToken,
                    refreshToken: refreshToken,
                    userId: userId,
                    vaultEndpoint: vaultURL,
                    bound: true
                )
            }
            
            return user
        case 401:
            throw AuthError.identityRejected
        case 429:
            throw AuthError.loginFailed
        case 503:
            throw AuthError.routerUnavailable
        default:
            throw AuthError.loginFailed
        }
    }
    
    func signInWithApple(credential: ASAuthorizationAppleIDCredential) async throws -> User {
        logger.info("Signing in with Apple ID")
        
        guard let identityTokenData = credential.identityToken,
              let identityToken = String(data: identityTokenData, encoding: .utf8) else {
            logger.error("Missing identity token from Apple credential")
            throw AuthError.loginFailed
        }
        
        let name = [credential.fullName?.givenName, credential.fullName?.familyName]
            .compactMap { $0 }.joined(separator: " ")
        let email = credential.email
        
        // 保存 Apple User ID 到 Keychain（用于离线模式识别，登录成功后会用服务端 userId 覆盖）
        let appleUserId = credential.user
        try? keychain.saveLastAppleUserId(appleUserId)
        
        logger.info("Apple Sign In started: appleUserId=\(appleUserId.prefix(10))...")
        
        // 调用后端 API（可能因 router 不可用而失败）
        let response: TokenResponse
        do {
            response = try await loginToBackend(
                identityToken: identityToken,
                displayName: name.isEmpty ? nil : name,
                email: email
            )
        } catch let error as AuthError where error == .identityRejected {
            // 401/403: 身份被服务端拒绝，清除预存的 Apple User ID，不提供离线模式
            try? keychain.deleteLastAppleUserId()
            throw error
        } catch let error as AuthError where error == .loginFailed {
            // 400/422/其他业务错误：清除预存的 Apple User ID，不提供离线模式
            try? keychain.deleteLastAppleUserId()
            throw error
        } catch let error as AuthError where error == .routerUnavailable {
            // 5xx: router 不可用，保留 Apple User ID 供离线模式使用
            logger.warning("Router unavailable during login (5xx)")
            throw error
        } catch {
            // 网络错误/超时: router 不可用，保留 Apple User ID 供离线模式使用
            logger.warning("Router unavailable during login: \(error.localizedDescription)")
            throw AuthError.routerUnavailable
        }
        
        // 保存 access token + refresh token 到 Keychain
        try keychain.saveAccessToken(response.accessToken)
        try keychain.saveRefreshToken(response.refreshToken)
        cachedAccessToken = response.accessToken
        
        // 使用服务端返回的 userId 绑定用户目录（确保与 Vault 一致）
        let serverUserId = response.userId
        try? keychain.saveLastAppleUserId(serverUserId)
        let dirName = UserDirectoryBindingService.shared.autoBindUser(serverUserId)
        logger.info("Cloud login: serverUserId=\(serverUserId.prefix(10))..., directory=\(dirName)")
        
        // 解析绑定状态
        isVaultBound = response.bound ?? false
        try? keychain.saveVaultBound(isVaultBound)
        
        // 缓存 vault endpoint（动态 Vault 地址发现）
        // bound=true 且 endpoint=nil 时显式删除缓存，防止误投到历史地址
        if let vaultEndpoint = response.vaultEndpoint {
            try? keychain.saveVaultEndpoint(vaultEndpoint)
        } else if isVaultBound {
            try? keychain.deleteVaultEndpoint()
        }
        
        let user = User(appleUserId: response.userId, name: name.isEmpty ? nil : name, email: email)
        try keychain.saveUserData(user)
        cachedUser = user
        
        // 确保用户数据目录存在
        await FileSystemService.shared.setupBaseDirectories()
        
        // 同步 token 到 Watch App
        await MainActor.run {
            WatchConnectivityService.shared.syncTokensToWatch(
                accessToken: response.accessToken,
                refreshToken: response.refreshToken,
                userId: response.userId,
                vaultEndpoint: response.vaultEndpoint,
                bound: response.bound
            )
        }
        
        logger.info("Sign in successful, user: \(response.userId.prefix(10))...")
        return user
    }
    
    /// 使用 Apple credential 进入离线模式（router 不可用时调用）
    func enterOfflineModeWithCredential(_ credential: ASAuthorizationAppleIDCredential) -> User {
        let appleUserId = credential.user
        let name = [credential.fullName?.givenName, credential.fullName?.familyName]
            .compactMap { $0 }.joined(separator: " ")
        let email = credential.email
        
        // Apple User ID 已在 signInWithApple 中保存，绑定目录
        let directoryName = UserDirectoryBindingService.shared.autoBindUser(appleUserId)
        
        let user = User(appleUserId: appleUserId, name: name.isEmpty ? nil : name, email: email)
        try? keychain.saveUserData(user)
        cachedUser = user
        
        logger.info("Entering offline mode with credential, user: \(appleUserId.prefix(10))..., directory: \(directoryName)")
        return user
    }
    
    /// 使用上次登录的用户进入离线模式（网络完全不可用时调用）
    func enterOfflineModeWithLastUser() -> User? {
        // 优先从 Keychain 读取完整 user_data
        if let user = try? keychain.getUserData() {
            cachedUser = user
            logger.info("Entering offline mode with last user data: \(user.appleUserId.prefix(10))...")
            return user
        }
        
        // 降级：仅有 Apple User ID
        if let appleUserId = keychain.getLastAppleUserId() {
            let user = User(appleUserId: appleUserId)
            cachedUser = user
            logger.info("Entering offline mode with Apple User ID only: \(appleUserId.prefix(10))...")
            return user
        }
        
        logger.warning("Cannot enter offline mode: no user identity found")
        return nil
    }
    
    func signOut() async {
        logger.info("Signing out")
        
        // Cloud 模式才调用后端登出 API
        if ConnectionMode.current == .cloud {
            if let token = cachedAccessToken ?? (try? keychain.getAccessToken()) {
                try? await logoutFromBackend(accessToken: token)
            }
        }
        
        try? keychain.clearAllAuthData()
        if ConnectionMode.current == .cloud {
            try? keychain.deleteVaultEndpoint()
        }
        // selfhost: 保留 selfHostVaultURL 和 ConnectionMode 便于重新登录
        
        // 删除缓存的密码（用户手动退出时必须重新输入密码）
        try? keychain.deleteSelfHostPassword()
        
        cachedAccessToken = nil
        cachedUser = nil
        isVaultBound = false
    }
    
    // MARK: - Vault Endpoint
    
    enum VaultEndpointType: String, Codable {
        case tunnel = "tunnel"
        case lan = "lan"
        case loopback = "loopback"
        var priority: Int {
            switch self {
            case .lan: return 0
            case .tunnel: return 1
            case .loopback: return 2
            }
        }
    }

    struct VaultEndpoint: Codable {
        let url: String
        let type: VaultEndpointType
        let healthy: Bool?
    }

    /// 获取 Vault API 地址（从 Keychain 缓存读取）
    /// 已绑定用户无缓存时返回 nil（防止数据误投到默认 Vault）
    /// 未绑定用户无缓存时返回默认地址
    func getVaultEndpoint() -> String? {
        if let endpoint = try? keychain.getVaultEndpoint(), !endpoint.isEmpty {
            return endpoint
        }
        if isVaultBound {
            return nil
        }
        return "https://hemory.net"
    }

    // MARK: - Vault URL Resolution (LAN 优先)

    private var resolvedVaultURL: String?
    private var resolvedURLExpiry: Date?
    private let resolvedURLTTL: TimeInterval = 120
    private let lanProbeTimeout: TimeInterval = 2.0
    private var cachedEndpoints: [VaultEndpoint] = []
    private var endpointsFetchedAt: Date?
    private let endpointsCacheTTL: TimeInterval = 300

    /// 记录当前 resolved URL 是否为 LAN 地址
    private var resolvedIsLAN: Bool = false

    /// 当前 resolved Vault URL 是否为 LAN 地址（供上传层选择 chunk 策略）
    var isResolvedLAN: Bool { resolvedIsLAN }

    /// 解析 Vault URL：每次重新连接时刷新 endpoints，LAN 优先探测
    /// 所有需要 vault URL 的消费者统一调用此方法
    func resolveVaultURL(forceRefresh: Bool = false) async -> String? {
        // Selfhost 模式直接返回保存的 vault URL
        if ConnectionMode.current == .selfhost {
            let url = KeychainService.shared.getSelfHostVaultURL()
            resolvedVaultURL = url
            resolvedIsLAN = false
            return url
        }
        
        // 1. 缓存有效且非强制刷新时：
        //    - 如果缓存的是 LAN 地址，直接返回
        //    - 如果缓存的是 tunnel，仍然尝试 LAN 探测（LAN 优先策略）
        if !forceRefresh,
           let resolved = resolvedVaultURL,
           let expiry = resolvedURLExpiry, Date() < expiry {
            if resolvedIsLAN {
                let remaining = Int(expiry.timeIntervalSinceNow)
                logger.info("VaultResolve: cache hit (LAN) → \(resolved) (expires in \(remaining)s)")
                return resolved
            }
            // 缓存的是 tunnel，尝试升级到 LAN
            logger.info("VaultResolve: cached tunnel \(resolved), probing LAN for upgrade...")
        }

        // 2. 刷新 endpoints（过期或强制刷新时）
        if forceRefresh || cachedEndpoints.isEmpty ||
           endpointsFetchedAt == nil ||
           Date().timeIntervalSince(endpointsFetchedAt!) > endpointsCacheTTL {
            do {
                cachedEndpoints = try await fetchVaultEndpoints()
                endpointsFetchedAt = Date()
                let types = cachedEndpoints.map { "\($0.type.rawValue)=\($0.url)" }.joined(separator: ", ")
                logger.info("VaultResolve: fetched endpoints [\(types)]")
            } catch {
                logger.warning("VaultResolve: fetch endpoints failed: \(error.localizedDescription)")
                if isVaultBound {
                    return nil
                }
                return getVaultEndpoint()
            }
        }

        // 3. 按优先级排序：LAN > tunnel > loopback
        let sorted = cachedEndpoints.sorted { $0.type.priority < $1.type.priority }

        // 4. 尝试 LAN 地址（快速探测）
        for ep in sorted where ep.type == .lan {
            if await probeLAN(url: ep.url) {
                resolvedVaultURL = ep.url
                resolvedURLExpiry = Date().addingTimeInterval(resolvedURLTTL)
                resolvedIsLAN = true
                logger.info("VaultResolve: using LAN \(ep.url)")
                return ep.url
            }
            logger.info("VaultResolve: LAN unreachable \(ep.url)")
        }

        // 5. Tunnel fallback
        if let tunnel = sorted.first(where: { $0.type == .tunnel }) {
            resolvedVaultURL = tunnel.url
            resolvedURLExpiry = Date().addingTimeInterval(resolvedURLTTL)
            resolvedIsLAN = false
            logger.info("VaultResolve: using tunnel \(tunnel.url)")
            return tunnel.url
        }

        // 6. 已绑定用户无可用 endpoint
        if isVaultBound {
            logger.warning("VaultResolve: bound user no available endpoint")
            return nil
        }

        // 7. 未绑定用户 fallback
        let fallback = getVaultEndpoint()
        if let fb = fallback {
            resolvedVaultURL = fb
            resolvedURLExpiry = Date().addingTimeInterval(resolvedURLTTL)
            resolvedIsLAN = false
        }
        return fallback
    }

    /// 清除 resolved URL 缓存，下次调用 resolveVaultURL 时重新探测
    func invalidateVaultURL() {
        logger.info("VaultResolve: invalidateVaultURL called (was: \(self.resolvedVaultURL ?? "nil"), isLAN: \(self.resolvedIsLAN))")
        resolvedVaultURL = nil
        resolvedURLExpiry = nil
        resolvedIsLAN = false
    }

    /// 完全重置 vault URL 解析状态（网络切换、Wi-Fi 变更时调用）
    func resetVaultResolution() {
        logger.info("VaultResolve: resetVaultResolution called (was: \(self.resolvedVaultURL ?? "nil"), isLAN: \(self.resolvedIsLAN), endpoints: \(self.cachedEndpoints.count))")
        resolvedVaultURL = nil
        resolvedURLExpiry = nil
        resolvedIsLAN = false
        cachedEndpoints = []
        endpointsFetchedAt = nil
    }

    /// LAN 探测专用 URLSession 配置：强制走 Wi-Fi 接口，禁止蜂窝
    private func makeLANProbeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = lanProbeTimeout
        config.allowsCellularAccess = false
        config.allowsExpensiveNetworkAccess = false
        config.allowsConstrainedNetworkAccess = false
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }

    private func probeLAN(url: String) async -> Bool {
        guard let healthURL = URL(string: "\(url)/health") else {
            logger.warning("VaultResolve: probeLAN invalid URL: \(url)/health")
            return false
        }
        var request = URLRequest(url: healthURL)
        request.httpMethod = "GET"
        request.timeoutInterval = lanProbeTimeout
        do {
            let (data, response) = try await makeLANProbeSession().data(for: request)
            let httpResp = response as? HTTPURLResponse
            let status = httpResp?.statusCode ?? 0
            let contentLength = data.count
            let contentType = httpResp?.value(forHTTPHeaderField: "Content-Type") ?? "unknown"
            let body = String(data: data.prefix(200), encoding: .utf8) ?? "(non-utf8, \(contentLength) bytes)"
            logger.info("VaultResolve: probe \(url)/health -> HTTP \(status), \(contentLength) bytes, type=\(contentType), body=\(body)")
            if status != 200 {
                logger.warning("VaultResolve: probe \(url)/health non-200: HTTP \(status)")
            }
            return status == 200
        } catch let error as NSError {
            logger.warning("VaultResolve: probe \(url)/health FAILED — domain=\(error.domain), code=\(error.code), desc=\(error.localizedDescription)")
            if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
                logger.warning("VaultResolve: probe underlying — domain=\(underlying.domain), code=\(underlying.code), desc=\(underlying.localizedDescription)")
            }
            if error.domain == NSURLErrorDomain {
                switch error.code {
                case NSURLErrorTimedOut:
                    logger.warning("VaultResolve: probe \(url) — 连接超时 (timeout=\(self.lanProbeTimeout)s)")
                case NSURLErrorCannotConnectToHost:
                    logger.warning("VaultResolve: probe \(url) — 无法连接到主机（端口未监听或被拒绝）")
                case NSURLErrorNetworkConnectionLost:
                    logger.warning("VaultResolve: probe \(url) — 网络连接中断")
                case NSURLErrorNotConnectedToInternet:
                    logger.warning("VaultResolve: probe \(url) — 设备无 Wi-Fi 连接（蜂窝无法访问局域网 IP）")
                case NSURLErrorCannotFindHost:
                    logger.warning("VaultResolve: probe \(url) — DNS 解析失败")
                case NSURLErrorSecureConnectionFailed:
                    logger.warning("VaultResolve: probe \(url) — TLS/SSL 连接失败（HTTP 访问 HTTPS 端口？）")
                default:
                    logger.warning("VaultResolve: probe \(url) — NSURLError code=\(error.code)")
                }
            }
            return false
        }
    }

    /// 从 Router 获取 Vault endpoints 列表（含健康状态）
    func fetchVaultEndpoints() async throws -> [VaultEndpoint] {
        let token = try await ensureValidToken()
        let urlString = "\(EnvironmentConfig.shared.apiEndpoint)/api/v1/auth/session/vault-endpoint"
        let url = URL(string: urlString)!
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10

        let (data, response) = try await URLSession.shared.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard statusCode == 200 else {
            throw NSError(domain: "AuthManager", code: statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Failed to fetch vault endpoints: HTTP \(statusCode)"
            ])
        }

        struct VaultEndpointListResponse: Codable {
            let vaultId: String?
            let endpoints: [VaultEndpoint]
            let registeredAt: String?
            let fallbackUrl: String
        }

        let resp = try JSONDecoder().decode(VaultEndpointListResponse.self, from: data)
        return resp.endpoints
    }
    
    // MARK: - Backend API Calls
    
    private func loginToBackend(identityToken: String, displayName: String?, email: String?) async throws -> TokenResponse {
        let url = URL(string: "\(EnvironmentConfig.shared.apiEndpoint)/api/v1/auth/apple-login")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 10  // 快速失败，便于提示离线模式
        
        var body: [String: Any] = ["identity_token": identityToken]
        if let name = displayName { body["display_name"] = name }
        if let email = email { body["email"] = email }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AuthError.routerUnavailable
        }
        
        // 区分身份被拒（401/403）、业务错误（400/422）和 router 不可用（5xx）
        switch httpResponse.statusCode {
        case 200...299:
            return try JSONDecoder().decode(TokenResponse.self, from: data)
        case 401, 403:
            logger.error("Login rejected by server: HTTP \(httpResponse.statusCode)")
            throw AuthError.identityRejected
        case 400, 422:
            logger.error("Login request invalid: HTTP \(httpResponse.statusCode)")
            throw AuthError.loginFailed
        case 500...599:
            logger.error("Router server error: HTTP \(httpResponse.statusCode)")
            throw AuthError.routerUnavailable
        default:
            logger.error("Unexpected HTTP status: \(httpResponse.statusCode)")
            throw AuthError.loginFailed
        }
    }
    
    private func logoutFromBackend(accessToken: String) async throws {
        let url = URL(string: "\(EnvironmentConfig.shared.apiEndpoint)/api/v1/auth/logout")!
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        
        let _ = try? await URLSession.shared.data(for: request)
    }
    
    // MARK: - JWT Helpers
    
    private func isTokenExpired(_ token: String) -> Bool {
        guard let payload = decodeJWTPayload(token),
              let exp = payload["exp"] as? TimeInterval else {
            // 无法解析 exp，视为已过期
            return true
        }
        return Date().timeIntervalSince1970 > exp
    }
    
    private func decodeJWTPayload(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        
        guard let data = Data(base64Encoded: base64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json
    }
}

// MARK: - Response Models

struct TokenResponse: Codable {
    let accessToken: String
    let refreshToken: String
    let tokenType: String
    let expiresIn: Int
    let userId: String
    let vaultEndpoint: String?
    let bound: Bool?
}

enum AuthError: Error, LocalizedError, Equatable {
    case notAuthenticated
    case loginFailed
    case tokenExpired
    case routerUnavailable    // router 不可用（网络错误/超时/5xx）
    case identityRejected     // 身份被服务端拒绝（401/403）
    
    var errorDescription: String? {
        switch self {
        case .notAuthenticated: return "Not authenticated"
        case .loginFailed: return "Login failed"
        case .tokenExpired: return "Token expired"
        case .routerUnavailable: return "Server temporarily unavailable"
        case .identityRejected: return "Identity rejected by server"
        }
    }
}

// MARK: - Notifications

extension Notification.Name {
    static let authSessionInvalidated = Notification.Name("authSessionInvalidated")
}
