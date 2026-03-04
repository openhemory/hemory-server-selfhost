//
//  WatchAuthManager.swift
//  Hemory Watch App
//
//  Watch 认证管理服务 — Apple ID 登录 + JWT token 管理 + 自动刷新
//  三层认证策略：录音无需认证 / 查看隐私数据需 Apple 登录 / 云端 API 需 token
//

import Foundation
import AuthenticationServices

actor WatchAuthManager {
    static let shared = WatchAuthManager()
    
    private let keychain = WatchKeychainService.shared
    
    private var cachedAccessToken: String?
    private var cachedUser: WatchUser?
    private var refreshTask: Task<String, Error>?
    private(set) var isBound: Bool? = nil
    
    private init() {
        // 从 Keychain 恢复绑定状态，避免重启后 isBound==nil 导致误上传
        isBound = try? keychain.getBoundState()
    }
    
    // MARK: - API Endpoint
    
    /// selfhost 模式下使用同步过来的 vaultEndpoint，否则使用默认云端地址
    private var apiEndpoint: String {
        if let endpoint = try? keychain.getVaultEndpoint(), !endpoint.isEmpty,
           !endpoint.contains("hemory.net") && !endpoint.contains("hemory.app") {
            return endpoint
        }
        #if DEBUG
        return "https://hemory.net"
        #else
        return "https://api.hemory.app"
        #endif
    }
    
    /// 是否为 selfhost 模式（vaultEndpoint 不指向 hemory 官方服务）
    private var isSelfHostMode: Bool {
        if let endpoint = try? keychain.getVaultEndpoint(), !endpoint.isEmpty,
           !endpoint.contains("hemory.net") && !endpoint.contains("hemory.app") {
            return true
        }
        return false
    }
    
    // MARK: - Auth State Queries
    
    /// Tier 2 检查：是否已建立用户身份（Keychain 中有 user_data）
    /// 身份来源可以是：Watch 本地 Apple Sign-In 或 iPhone 同步 token 时补写的 user_data
    /// 两者均视为合法——Watch 与 iPhone 物理配对，iPhone 登录即代表设备持有者已验证身份
    func isAppleLoggedIn() -> Bool {
        if cachedUser != nil { return true }
        if let user = try? keychain.getUserData() {
            cachedUser = user
            return true
        }
        return false
    }
    
    /// Tier 3 检查：是否有有效的 access token
    func hasValidToken() -> Bool {
        if let token = cachedAccessToken, !isTokenExpired(token) {
            return true
        }
        if let token = try? keychain.getAccessToken(), !isTokenExpired(token) {
            cachedAccessToken = token
            return true
        }
        return false
    }
    
    /// 综合认证状态：有 refresh token 就算已认证（可以刷新获取 access token）
    func isAuthenticated() -> Bool {
        if let _ = try? keychain.getRefreshToken() {
            return true
        }
        return false
    }
    
    func getCurrentUser() -> WatchUser? {
        if let user = cachedUser { return user }
        if let user = try? keychain.getUserData() {
            cachedUser = user
            return user
        }
        return nil
    }
    
    // MARK: - Token Management
    
    func ensureValidToken(forceRefresh: Bool = false) async throws -> String {
        // 如果强制刷新，直接跳过缓存
        if forceRefresh {
            LogManager.shared.debug(.network, "WatchAuthManager: ensureValidToken - forceRefresh=true, refreshing...")
            return try await refreshTokens()
        }
        
        // 1. 尝试使用缓存的 access token
        if let token = cachedAccessToken, !isTokenExpiringSoon(token) {
            LogManager.shared.debug(.network, "WatchAuthManager: ensureValidToken - using cached token (len=\(token.count))")
            return token
        }
        
        // 2. 尝试从 Keychain 读取
        if let token = try? keychain.getAccessToken(), !isTokenExpiringSoon(token) {
            cachedAccessToken = token
            LogManager.shared.debug(.network, "WatchAuthManager: ensureValidToken - using keychain token (len=\(token.count))")
            return token
        }
        
        // 3. 使用 refresh token 刷新
        LogManager.shared.info(.network, "WatchAuthManager: ensureValidToken - no valid token, refreshing...")
        return try await refreshTokens()
    }
    
    // MARK: - Sign In with Apple
    
    /// 本地 Apple 登录（仅保存用户信息，不调用后端）
    /// 用于 Tier 2：查看本地录音
    func saveLocalAppleLogin(credential: ASAuthorizationAppleIDCredential) async {
        let name = [credential.fullName?.givenName, credential.fullName?.familyName]
            .compactMap { $0 }.joined(separator: " ")
        let email = credential.email
        
        let user = WatchUser(
            appleUserId: credential.user,
            name: name.isEmpty ? nil : name,
            email: email
        )
        
        try? keychain.saveUserData(user)
        cachedUser = user
    }
    
    /// 完整 Apple 登录（调用后端获取 token）
    /// 用于 Tier 3：云端同步
    func signInWithApple(credential: ASAuthorizationAppleIDCredential) async throws -> WatchUser {
        guard let identityTokenData = credential.identityToken,
              let identityToken = String(data: identityTokenData, encoding: .utf8) else {
            throw WatchAuthError.loginFailed
        }
        
        let name = [credential.fullName?.givenName, credential.fullName?.familyName]
            .compactMap { $0 }.joined(separator: " ")
        let email = credential.email
        
        // 调用后端 API
        let response = try await loginToBackend(
            identityToken: identityToken,
            displayName: name.isEmpty ? nil : name,
            email: email
        )
        
        // 保存 tokens 到 Keychain
        try keychain.saveAccessToken(response.accessToken)
        try keychain.saveRefreshToken(response.refreshToken)
        cachedAccessToken = response.accessToken
        
        // 缓存 vault endpoint（动态 Vault 地址发现）
        // bound=true 且 endpoint=nil 时显式删除缓存，防止误投到历史地址
        if let vaultEndpoint = response.vaultEndpoint {
            try? keychain.saveVaultEndpoint(vaultEndpoint)
        } else if response.bound == true {
            try? keychain.deleteVaultEndpoint()
        }
        
        // 同步绑定状态（后端登录响应携带 bound 字段）
        if let bound = response.bound {
            isBound = bound
            try? keychain.saveBoundState(bound)
        }
        
        let user = WatchUser(appleUserId: response.userId, name: name.isEmpty ? nil : name, email: email)
        try keychain.saveUserData(user)
        cachedUser = user
        
        // 通知 VaultUploader 等监听者：token 已更新，可恢复上传队列
        await MainActor.run {
            NotificationCenter.default.post(
                name: .watchAuthTokensSynced,
                object: nil,
                userInfo: [
                    "accessToken": response.accessToken,
                    "refreshToken": response.refreshToken,
                    "userId": response.userId
                ]
            )
        }
        
        return user
    }
    
    // MARK: - Sign Out
    
    func signOut() async {
        LogManager.shared.info(.network, "WatchAuthManager: signOut starting...")
        
        // Cancel any in-flight refresh
        if let task = refreshTask {
            task.cancel()
            refreshTask = nil
            _ = try? await task.value
            LogManager.shared.debug(.network, "WatchAuthManager: signOut - cancelled in-flight refresh task")
        }
        
        // cloud 模式才调用后端登出 API
        if !isSelfHostMode {
            if let token = cachedAccessToken ?? (try? keychain.getAccessToken()) {
                LogManager.shared.debug(.network, "WatchAuthManager: signOut - calling backend logout")
                try? await logoutFromBackend(accessToken: token)
            }
        }
        
        try? keychain.clearAllAuthData()
        // selfhost: 保留 vaultEndpoint 便于重新登录
        if !isSelfHostMode {
            try? keychain.deleteVaultEndpoint()
        }
        cachedAccessToken = nil
        cachedUser = nil
        isBound = nil
        try? keychain.deleteBoundState()
        
        LogManager.shared.info(.network, "WatchAuthManager: signOut completed")
    }
    
    // MARK: - Vault Endpoint
    
    /// Vault endpoint 类型
    enum VaultEndpointType: String, Codable {
        case tunnel = "tunnel"
        case lan = "lan"
        case loopback = "loopback"
        
        /// 优先级（数字越小越优先）
        var priority: Int {
            switch self {
            case .lan: return 0
            case .tunnel: return 1
            case .loopback: return 2
            }
        }
    }
    
    /// Vault endpoint 条目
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
        if isBound == true {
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

    func resolveVaultURL(forceRefresh: Bool = false) async -> String? {
        // Selfhost 模式直接返回保存的 vaultEndpoint
        if isSelfHostMode {
            let url = try? keychain.getVaultEndpoint()
            resolvedVaultURL = url
            resolvedIsLAN = false
            return url
        }
        
        if !forceRefresh,
           let resolved = resolvedVaultURL,
           let expiry = resolvedURLExpiry, Date() < expiry {
            if resolvedIsLAN {
                LogManager.shared.info(.network, "WatchVaultResolve: cache hit (LAN) → \(resolved)")
                return resolved
            }
            LogManager.shared.info(.network, "WatchVaultResolve: cached tunnel \(resolved), probing LAN for upgrade...")
        }

        if forceRefresh || cachedEndpoints.isEmpty ||
           endpointsFetchedAt == nil ||
           Date().timeIntervalSince(endpointsFetchedAt!) > endpointsCacheTTL {
            do {
                cachedEndpoints = try await fetchVaultEndpoints()
                endpointsFetchedAt = Date()
                let types = cachedEndpoints.map { "\($0.type.rawValue)=\($0.url)" }.joined(separator: ", ")
                LogManager.shared.info(.network, "WatchVaultResolve: fetched endpoints [\(types)]")
            } catch {
                LogManager.shared.warning(.network, "WatchVaultResolve: fetch endpoints failed: \(error.localizedDescription)")
                if isBound == true { return nil }
                return getVaultEndpoint()
            }
        }

        let sorted = cachedEndpoints.sorted { $0.type.priority < $1.type.priority }

        for ep in sorted where ep.type == .lan {
            if await probeLAN(url: ep.url) {
                resolvedVaultURL = ep.url
                resolvedURLExpiry = Date().addingTimeInterval(resolvedURLTTL)
                resolvedIsLAN = true
                LogManager.shared.info(.network, "WatchVaultResolve: using LAN \(ep.url)")
                return ep.url
            }
            LogManager.shared.info(.network, "WatchVaultResolve: LAN unreachable \(ep.url)")
        }

        if let tunnel = sorted.first(where: { $0.type == .tunnel }) {
            resolvedVaultURL = tunnel.url
            resolvedURLExpiry = Date().addingTimeInterval(resolvedURLTTL)
            resolvedIsLAN = false
            LogManager.shared.info(.network, "WatchVaultResolve: using tunnel \(tunnel.url)")
            return tunnel.url
        }

        if isBound == true {
            LogManager.shared.warning(.network, "WatchVaultResolve: bound user no available endpoint")
            return nil
        }

        let fallback = getVaultEndpoint()
        if let fb = fallback {
            resolvedVaultURL = fb
            resolvedURLExpiry = Date().addingTimeInterval(resolvedURLTTL)
            resolvedIsLAN = false
        }
        return fallback
    }

    func invalidateVaultURL() {
        resolvedVaultURL = nil
        resolvedURLExpiry = nil
        resolvedIsLAN = false
    }

    func resetVaultResolution() {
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
            LogManager.shared.warning(.network, "WatchVaultResolve: probeLAN invalid URL: \(url)/health")
            return false
        }
        var request = URLRequest(url: healthURL)
        request.httpMethod = "GET"
        request.timeoutInterval = lanProbeTimeout
        do {
            print("🌐 [NET-REQ] [LAN-PROBE] GET \(url)/health")
            let (data, response) = try await makeLANProbeSession().data(for: request)
            let httpResp = response as? HTTPURLResponse
            let status = httpResp?.statusCode ?? 0
            let contentLength = data.count
            let body = String(data: data.prefix(200), encoding: .utf8) ?? "(non-utf8, \(contentLength) bytes)"
            LogManager.shared.info(.network, "WatchVaultResolve: probe \(url)/health -> HTTP \(status), \(contentLength) bytes, body=\(body)")
            if status != 200 {
                LogManager.shared.warning(.network, "WatchVaultResolve: probe \(url)/health non-200: HTTP \(status)")
            }
            return status == 200
        } catch let error as NSError {
            LogManager.shared.warning(.network, "WatchVaultResolve: probe \(url)/health FAILED — domain=\(error.domain), code=\(error.code), desc=\(error.localizedDescription)")
            if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
                LogManager.shared.warning(.network, "WatchVaultResolve: probe underlying — domain=\(underlying.domain), code=\(underlying.code), desc=\(underlying.localizedDescription)")
            }
            if error.domain == NSURLErrorDomain {
                switch error.code {
                case NSURLErrorTimedOut:
                    LogManager.shared.warning(.network, "WatchVaultResolve: probe \(url) — 连接超时 (timeout=\(self.lanProbeTimeout)s)")
                case NSURLErrorCannotConnectToHost:
                    LogManager.shared.warning(.network, "WatchVaultResolve: probe \(url) — 无法连接到主机")
                case NSURLErrorNetworkConnectionLost:
                    LogManager.shared.warning(.network, "WatchVaultResolve: probe \(url) — 网络连接中断")
                case NSURLErrorNotConnectedToInternet:
                    LogManager.shared.warning(.network, "WatchVaultResolve: probe \(url) — 设备无 Wi-Fi 连接（蜂窝无法访问局域网 IP）")
                case NSURLErrorCannotFindHost:
                    LogManager.shared.warning(.network, "WatchVaultResolve: probe \(url) — DNS 解析失败")
                default:
                    LogManager.shared.warning(.network, "WatchVaultResolve: probe \(url) — NSURLError code=\(error.code)")
                }
            }
            return false
        }
    }

    /// 从 Router 获取 Vault endpoints 列表（含健康状态）
    func fetchVaultEndpoints() async throws -> [VaultEndpoint] {
        let token = try await ensureValidToken()
        let urlString = "\(apiEndpoint)/api/v1/auth/session/vault-endpoint"
        let url = URL(string: urlString)!
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10
        
        print("🌐 [NET-REQ] [WAN] GET \(urlString)")
        LogManager.shared.debug(.network, "WatchAuthManager: fetchVaultEndpoints GET \(urlString)")
        
        let (data, response) = try await URLSession.shared.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        
        LogManager.shared.debug(.network, "WatchAuthManager: fetchVaultEndpoints → HTTP \(statusCode), \(data.count) bytes")
        
        guard statusCode == 200 else {
            let body = String(data: data.prefix(200), encoding: .utf8) ?? "(non-utf8)"
            LogManager.shared.error(.network, "WatchAuthManager: fetchVaultEndpoints failed HTTP \(statusCode), body: \(body)")
            throw NSError(domain: "WatchAuthManager", code: statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Failed to fetch vault endpoints: HTTP \(statusCode)"
            ])
        }
        
        struct VaultEndpointListResponse: Codable {
            let vaultId: String?
            let endpoints: [VaultEndpoint]
            let registeredAt: String?
            let fallbackUrl: String
        }
        
        let decoder = JSONDecoder()
        let resp = try decoder.decode(VaultEndpointListResponse.self, from: data)
        
        LogManager.shared.info(.network, "WatchAuthManager: fetchVaultEndpoints parsed count=\(resp.endpoints.count), fallback=\(resp.fallbackUrl)")
        
        return resp.endpoints
    }
    
    // MARK: - Token Sync (from iPhone)
    
    func handleTokenSync(
        accessToken: String,
        refreshToken: String,
        userId: String? = nil,
        vaultEndpoint: String? = nil,
        bound: Bool? = nil
    ) {
        LogManager.shared.info(.network, "WatchAuthManager: handleTokenSync - userId=\(userId?.prefix(10) ?? "nil")…, vaultEndpoint=\(vaultEndpoint ?? "nil"), accessTokenLen=\(accessToken.count), bound=\(String(describing: bound))")
        
        // 仅在 token 非空时覆写，避免绑定同步等场景用空串清掉有效 token
        if !accessToken.isEmpty {
            try? keychain.saveAccessToken(accessToken)
            cachedAccessToken = accessToken
        }
        if !refreshToken.isEmpty {
            try? keychain.saveRefreshToken(refreshToken)
        }
        
        if let vaultEndpoint, !vaultEndpoint.isEmpty {
            try? keychain.saveVaultEndpoint(vaultEndpoint)
            LogManager.shared.debug(.network, "WatchAuthManager: handleTokenSync - saved vaultEndpoint: \(vaultEndpoint)")
        } else if bound == true {
            try? keychain.deleteVaultEndpoint()
            LogManager.shared.debug(.network, "WatchAuthManager: handleTokenSync - deleted stale vaultEndpoint (bound=true, endpoint=nil)")
        }
        
        // iPhone 同步 token 时，补齐 user_data，确保上传时可获取 user_id
        // 副作用：这也会让 isAppleLoggedIn() 返回 true（Tier 2 通过）
        // 这是预期行为——iPhone 已验证身份，Watch 无需重复登录
        let resolvedUserId = userId ?? (decodeJWTPayload(accessToken)?["sub"] as? String)
        if let resolvedUserId {
            let existingUser = cachedUser ?? (try? keychain.getUserData())
            let mergedUser = WatchUser(
                appleUserId: resolvedUserId,
                name: existingUser?.name,
                email: existingUser?.email
            )
            try? keychain.saveUserData(mergedUser)
            cachedUser = mergedUser
            LogManager.shared.info(.network, "WatchAuthManager: handleTokenSync - user data saved: \(resolvedUserId.prefix(10))…")
        } else {
            LogManager.shared.warning(.network, "WatchAuthManager: handleTokenSync - could not resolve userId from token or parameter")
        }
        
        // 更新绑定状态
        if let bound {
            isBound = bound
            try? keychain.saveBoundState(bound)
            LogManager.shared.info(.network, "WatchAuthManager: handleTokenSync - bound=\(bound)")
        }
    }
    
    // MARK: - Token Refresh
    
    private func refreshTokens() async throws -> String {
        // If a refresh is already in flight, coalesce
        if let existingTask = refreshTask {
            LogManager.shared.debug(.network, "WatchAuthManager: refreshTokens - coalescing with existing refresh task")
            return try await existingTask.value
        }
        
        LogManager.shared.info(.network, "WatchAuthManager: refreshTokens - starting new refresh task")
        
        let task = Task<String, Error> {
            defer { refreshTask = nil }
            
            guard let refreshToken = try? keychain.getRefreshToken() else {
                LogManager.shared.error(.network, "WatchAuthManager: refreshTokens - no refresh token in keychain")
                throw WatchAuthError.notAuthenticated
            }
            
            let response = try await refreshFromBackend(refreshToken: refreshToken)
            
            try Task.checkCancellation()
            
            try keychain.saveAccessToken(response.accessToken)
            try keychain.saveRefreshToken(response.refreshToken)
            cachedAccessToken = response.accessToken
            
            // 更新 vault endpoint（可能已变更）
            // bound=true 且 endpoint=nil 时显式删除缓存，防止误投到历史地址
            if let vaultEndpoint = response.vaultEndpoint {
                try? keychain.saveVaultEndpoint(vaultEndpoint)
                LogManager.shared.debug(.network, "WatchAuthManager: refreshTokens - updated vaultEndpoint: \(vaultEndpoint)")
            } else if response.bound == true {
                try? keychain.deleteVaultEndpoint()
                LogManager.shared.debug(.network, "WatchAuthManager: refreshTokens - deleted stale vaultEndpoint (bound=true, endpoint=nil)")
            }
            
            // 同步绑定状态（后端刷新响应携带 bound 字段）
            if let bound = response.bound {
                self.isBound = bound
                try? self.keychain.saveBoundState(bound)
                LogManager.shared.info(.network, "WatchAuthManager: refreshTokens - bound=\(bound)")
            }
            
            LogManager.shared.info(.network, "WatchAuthManager: refreshTokens SUCCESS - userId=\(response.userId.prefix(10))…, tokenLen=\(response.accessToken.count)")
            
            // 通知 VaultUploader 等监听者：token 已刷新，可恢复上传队列
            await MainActor.run {
                NotificationCenter.default.post(
                    name: .watchAuthTokensSynced,
                    object: nil,
                    userInfo: [
                        "accessToken": response.accessToken,
                        "refreshToken": response.refreshToken,
                        "userId": response.userId
                    ]
                )
            }
            
            return response.accessToken
        }
        
        refreshTask = task
        return try await task.value
    }
    
    // MARK: - JWT Helpers
    
    private func isTokenExpiringSoon(_ token: String) -> Bool {
        guard let payload = decodeJWTPayload(token),
              let exp = payload["exp"] as? TimeInterval else {
            return true
        }
        return Date().timeIntervalSince1970 > (exp - 60)
    }
    
    private func isTokenExpired(_ token: String) -> Bool {
        guard let payload = decodeJWTPayload(token),
              let exp = payload["exp"] as? TimeInterval else {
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
    
    // MARK: - Backend API Calls
    
    private func loginToBackend(identityToken: String, displayName: String?, email: String?) async throws -> WatchTokenResponse {
        let urlString = "\(apiEndpoint)/api/v1/auth/apple-login"
        let url = URL(string: urlString)!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        var body: [String: Any] = ["identity_token": identityToken]
        if let name = displayName { body["display_name"] = name }
        if let email = email { body["email"] = email }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        let bodySize = request.httpBody?.count ?? 0
        print("🌐 [NET-REQ] [WAN] POST \(urlString) (\(bodySize) bytes)")
        LogManager.shared.info(.network, "WatchAuthManager: loginToBackend POST \(urlString), body=\(bodySize) bytes")
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            LogManager.shared.error(.network, "WatchAuthManager: loginToBackend no HTTP response")
            throw WatchAuthError.loginFailed
        }
        
        let statusCode = httpResponse.statusCode
        LogManager.shared.debug(.network, "WatchAuthManager: loginToBackend → HTTP \(statusCode), \(data.count) bytes")
        
        guard (200...299).contains(statusCode) else {
            let body = String(data: data.prefix(200), encoding: .utf8) ?? "(non-utf8)"
            LogManager.shared.error(.network, "WatchAuthManager: loginToBackend failed HTTP \(statusCode), body: \(body)")
            throw WatchAuthError.loginFailed
        }
        
        let result = try JSONDecoder().decode(WatchTokenResponse.self, from: data)
        LogManager.shared.info(.network, "WatchAuthManager: loginToBackend success, userId=\(result.userId.prefix(10))…, tokenLen=\(result.accessToken.count)")
        return result
    }
    
    private func refreshFromBackend(refreshToken: String) async throws -> WatchTokenResponse {
        let refreshPath = isSelfHostMode ? "/auth/refresh" : "/api/v1/auth/refresh"
        let urlString = "\(apiEndpoint)\(refreshPath)"
        let url = URL(string: urlString)!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        let body = ["refresh_token": refreshToken]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        print("🌐 [NET-REQ] [WAN] POST \(urlString)")
        LogManager.shared.debug(.network, "WatchAuthManager: refreshFromBackend POST \(urlString)")
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            LogManager.shared.error(.network, "WatchAuthManager: refreshFromBackend no HTTP response")
            throw WatchAuthError.tokenExpired
        }
        
        let statusCode = httpResponse.statusCode
        LogManager.shared.debug(.network, "WatchAuthManager: refreshFromBackend → HTTP \(statusCode), \(data.count) bytes")
        
        if statusCode == 401 {
            // Refresh token 已失效，清空认证数据
            LogManager.shared.warning(.network, "WatchAuthManager: refreshFromBackend 401, clearing auth data")
            try? keychain.clearAllAuthData()
            cachedAccessToken = nil
            cachedUser = nil
            isBound = nil
            try? keychain.deleteBoundState()
            throw WatchAuthError.notAuthenticated
        }
        
        guard (200...299).contains(statusCode) else {
            let body = String(data: data.prefix(200), encoding: .utf8) ?? "(non-utf8)"
            LogManager.shared.error(.network, "WatchAuthManager: refreshFromBackend failed HTTP \(statusCode), body: \(body)")
            throw WatchAuthError.tokenExpired
        }
        
        let result = try JSONDecoder().decode(WatchTokenResponse.self, from: data)
        LogManager.shared.info(.network, "WatchAuthManager: refreshFromBackend success, userId=\(result.userId.prefix(10))…, tokenLen=\(result.accessToken.count)")
        return result
    }
    
    private func logoutFromBackend(accessToken: String) async throws {
        let urlString = "\(apiEndpoint)/api/v1/auth/logout"
        let url = URL(string: urlString)!
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        
        print("🌐 [NET-REQ] [WAN] DELETE \(urlString)")
        LogManager.shared.info(.network, "WatchAuthManager: logoutFromBackend DELETE \(urlString)")
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            LogManager.shared.debug(.network, "WatchAuthManager: logoutFromBackend → HTTP \(statusCode), \(data.count) bytes")
        } catch {
            LogManager.shared.debug(.network, "WatchAuthManager: logoutFromBackend failed (best effort): \(error.localizedDescription)")
        }
    }
}

// MARK: - Response Models

struct WatchTokenResponse: Codable {
    let accessToken: String
    let refreshToken: String
    let tokenType: String
    let expiresIn: Int
    let userId: String
    let vaultEndpoint: String?
    let bound: Bool?
}

enum WatchAuthError: Error, LocalizedError {
    case notAuthenticated
    case loginFailed
    case tokenExpired
    
    var errorDescription: String? {
        switch self {
        case .notAuthenticated: return "Not authenticated"
        case .loginFailed: return "Login failed"
        case .tokenExpired: return "Token expired"
        }
    }
}
