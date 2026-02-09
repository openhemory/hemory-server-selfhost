//
//  AuthManager.swift
//  Hemory
//
//  认证管理服务 — 每次启动强制 Apple ID 登录，无自动刷新
//  安全策略：启动清空 token → 强制 Sign in with Apple → 401 立即登出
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
    
    private init() {}
    
    // MARK: - 401 Handling
    
    /// 收到 401 后调用：清空本地认证数据并通知 UI 强制重新登录
    /// 安全策略：token 失效 → 立即登出 → UI 回到登录页
    func handleUnauthorized() async {
        logger.warning("Received 401 Unauthorized — clearing auth and forcing re-login")
        try? keychain.clearAllAuthData()
        cachedAccessToken = nil
        cachedUser = nil
        
        // 通知 UI 层（AppState 监听此通知）
        await MainActor.run {
            NotificationCenter.default.post(name: .authSessionInvalidated, object: nil)
        }
    }
    
    // MARK: - Public API
    
    /// 启动时清空所有认证数据，强制用户重新登录
    /// 安全策略：每次 App 冷启动都要求 Apple ID 验证
    func clearTokensOnLaunch() {
        logger.info("Clearing tokens on app launch (security policy)")
        try? keychain.clearAllAuthData()
        cachedAccessToken = nil
        cachedUser = nil
    }
    
    func isAuthenticated() async -> Bool {
        // 检查是否有有效的 access token（非空且未过期）
        if let token = cachedAccessToken, !isTokenExpired(token) {
            return true
        }
        if let token = try? keychain.getAccessToken(), !token.isEmpty, !isTokenExpired(token) {
            cachedAccessToken = token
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
        
        // 3. 无有效 token（或已过期），触发登出流程
        // 本地 token 过期与 HTTP 401 效果一致：清空认证数据 + 通知 UI
        await handleUnauthorized()
        throw AuthError.notAuthenticated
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
        
        // 调用后端 API
        let response = try await loginToBackend(
            identityToken: identityToken,
            displayName: name.isEmpty ? nil : name,
            email: email
        )
        
        // 保存 access token 到 Keychain（不再存储 refresh token）
        try keychain.saveAccessToken(response.accessToken)
        cachedAccessToken = response.accessToken
        
        let user = User(appleUserId: response.userId, name: name.isEmpty ? nil : name, email: email)
        try keychain.saveUserData(user)
        cachedUser = user
        
        // 同步 token 到 Watch App
        await MainActor.run {
            WatchConnectivityService.shared.syncTokensToWatch(
                accessToken: response.accessToken,
                refreshToken: response.refreshToken
            )
        }
        
        logger.info("Sign in successful, user: \(response.userId.prefix(10))...")
        return user
    }
    
    func signOut() async {
        logger.info("Signing out")
        
        // 调用后端登出 API（best effort）
        if let token = cachedAccessToken ?? (try? keychain.getAccessToken()) {
            try? await logoutFromBackend(accessToken: token)
        }
        
        try? keychain.clearAllAuthData()
        cachedAccessToken = nil
        cachedUser = nil
    }
    
    // MARK: - Backend API Calls
    
    private func loginToBackend(identityToken: String, displayName: String?, email: String?) async throws -> TokenResponse {
        let url = URL(string: "\(EnvironmentConfig.shared.apiEndpoint)/api/v1/auth/apple-login")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        var body: [String: Any] = ["identity_token": identityToken]
        if let name = displayName { body["display_name"] = name }
        if let email = email { body["email"] = email }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            logger.error("Login failed with HTTP error")
            throw AuthError.loginFailed
        }
        
        return try JSONDecoder().decode(TokenResponse.self, from: data)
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
    
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case tokenType = "token_type"
        case expiresIn = "expires_in"
        case userId = "user_id"
    }
}

enum AuthError: Error, LocalizedError {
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

// MARK: - Notifications

extension Notification.Name {
    static let authSessionInvalidated = Notification.Name("authSessionInvalidated")
}
