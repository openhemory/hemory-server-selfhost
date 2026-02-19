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
    
    private init() {}
    
    // MARK: - API Endpoint
    
    private var apiEndpoint: String {
        #if DEBUG
        return "https://hemory.net"
        #else
        return "https://api.hemory.app"
        #endif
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
            return try await refreshTokens()
        }
        
        // 1. 尝试使用缓存的 access token
        if let token = cachedAccessToken, !isTokenExpiringSoon(token) {
            return token
        }
        
        // 2. 尝试从 Keychain 读取
        if let token = try? keychain.getAccessToken(), !isTokenExpiringSoon(token) {
            cachedAccessToken = token
            return token
        }
        
        // 3. 使用 refresh token 刷新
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
        if let vaultEndpoint = response.vaultEndpoint {
            try? keychain.saveVaultEndpoint(vaultEndpoint)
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
        // Cancel any in-flight refresh
        if let task = refreshTask {
            task.cancel()
            refreshTask = nil
            _ = try? await task.value
        }
        
        // 调用后端登出 API（best effort）
        if let token = cachedAccessToken ?? (try? keychain.getAccessToken()) {
            try? await logoutFromBackend(accessToken: token)
        }
        
        try? keychain.clearAllAuthData()
        try? keychain.deleteVaultEndpoint()
        cachedAccessToken = nil
        cachedUser = nil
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
    
    /// 获取 Vault API 地址（从 Keychain 缓存读取，为空时返回默认值）
    func getVaultEndpoint() -> String {
        if let endpoint = try? keychain.getVaultEndpoint(), !endpoint.isEmpty {
            return endpoint
        }
        return "https://hemory.net"
    }
    
    /// 从 Router 获取 Vault endpoints 列表（含健康状态）
    func fetchVaultEndpoints() async throws -> [VaultEndpoint] {
        let token = try await ensureValidToken()
        let url = URL(string: "\(apiEndpoint)/api/v1/auth/session/vault-endpoint")!
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10
        
        #if DEBUG
        print("🌐 [Network] GET \(url.absoluteString) (host: \(url.host ?? "unknown"), port: \(url.port ?? 443))")
        #endif
        
        let (data, response) = try await URLSession.shared.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        
        guard statusCode == 200 else {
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
        
        LogManager.shared.info(.network, "Fetched vault endpoints: count=\(resp.endpoints.count), fallback=\(resp.fallbackUrl)")
        
        return resp.endpoints
    }
    
    // MARK: - Token Sync (from iPhone)
    
    func handleTokenSync(
        accessToken: String,
        refreshToken: String,
        userId: String? = nil,
        vaultEndpoint: String? = nil
    ) {
        try? keychain.saveAccessToken(accessToken)
        try? keychain.saveRefreshToken(refreshToken)
        cachedAccessToken = accessToken
        
        if let vaultEndpoint, !vaultEndpoint.isEmpty {
            try? keychain.saveVaultEndpoint(vaultEndpoint)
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
        }
    }
    
    // MARK: - Token Refresh
    
    private func refreshTokens() async throws -> String {
        // If a refresh is already in flight, coalesce
        if let existingTask = refreshTask {
            return try await existingTask.value
        }
        
        let task = Task<String, Error> {
            defer { refreshTask = nil }
            
            guard let refreshToken = try? keychain.getRefreshToken() else {
                throw WatchAuthError.notAuthenticated
            }
            
            let response = try await refreshFromBackend(refreshToken: refreshToken)
            
            try Task.checkCancellation()
            
            try keychain.saveAccessToken(response.accessToken)
            try keychain.saveRefreshToken(response.refreshToken)
            cachedAccessToken = response.accessToken
            
            // 更新 vault endpoint（可能已变更）
            if let vaultEndpoint = response.vaultEndpoint {
                try? keychain.saveVaultEndpoint(vaultEndpoint)
            }
            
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
        let url = URL(string: "\(apiEndpoint)/api/v1/auth/apple-login")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        var body: [String: Any] = ["identity_token": identityToken]
        if let name = displayName { body["display_name"] = name }
        if let email = email { body["email"] = email }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        #if DEBUG
        print("🌐 [Network] POST \(url.absoluteString) (host: \(url.host ?? "unknown"), port: \(url.port ?? 443))")
        #endif
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw WatchAuthError.loginFailed
        }
        
        return try JSONDecoder().decode(WatchTokenResponse.self, from: data)
    }
    
    private func refreshFromBackend(refreshToken: String) async throws -> WatchTokenResponse {
        let url = URL(string: "\(apiEndpoint)/api/v1/auth/refresh")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        let body = ["refresh_token": refreshToken]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        #if DEBUG
        print("🌐 [Network] POST \(url.absoluteString) (host: \(url.host ?? "unknown"), port: \(url.port ?? 443))")
        #endif
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw WatchAuthError.tokenExpired
        }
        
        if httpResponse.statusCode == 401 {
            // Refresh token 已失效，清空认证数据
            try? keychain.clearAllAuthData()
            cachedAccessToken = nil
            cachedUser = nil
            throw WatchAuthError.notAuthenticated
        }
        
        guard (200...299).contains(httpResponse.statusCode) else {
            throw WatchAuthError.tokenExpired
        }
        
        return try JSONDecoder().decode(WatchTokenResponse.self, from: data)
    }
    
    private func logoutFromBackend(accessToken: String) async throws {
        let url = URL(string: "\(apiEndpoint)/api/v1/auth/logout")!
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        
        #if DEBUG
        print("🌐 [Network] DELETE \(url.absoluteString) (host: \(url.host ?? "unknown"), port: \(url.port ?? 443))")
        #endif
        
        let _ = try? await URLSession.shared.data(for: request)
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
