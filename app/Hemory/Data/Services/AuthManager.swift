//
//  AuthManager.swift
//  Hemory
//
//  认证管理服务 — JWT access_token + refresh_token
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
    private var refreshTask: Task<String, Error>?
    
    private init() {}
    
    // MARK: - Public API
    
    func isAuthenticated() async -> Bool {
        // 有 refresh token 就算已登录（access token 可以刷新）
        if let _ = try? keychain.getRefreshToken() {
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
        
        // 保存 tokens 到 Keychain
        try keychain.saveAccessToken(response.accessToken)
        try keychain.saveRefreshToken(response.refreshToken)
        cachedAccessToken = response.accessToken
        
        let user = User(appleUserId: response.userId, name: name.isEmpty ? nil : name, email: email)
        try keychain.saveUserData(user)
        cachedUser = user
        
        logger.info("Sign in successful, user: \(response.userId.prefix(10))...")
        return user
    }
    
    func signOut() async {
        logger.info("Signing out")
        
        // Cancel any in-flight refresh to prevent it from writing back tokens
        if let task = refreshTask {
            task.cancel()
            refreshTask = nil
            // Wait for the task to actually finish (it will throw CancellationError)
            _ = try? await task.value
        }
        
        // 调用后端登出 API（best effort）
        if let token = cachedAccessToken ?? (try? keychain.getAccessToken()) {
            try? await logoutFromBackend(accessToken: token)
        }
        
        try? keychain.clearAllAuthData()
        cachedAccessToken = nil
        cachedUser = nil
    }
    
    // MARK: - Token Refresh
    
    private func refreshTokens() async throws -> String {
        // If a refresh is already in flight, coalesce — wait for it
        if let existingTask = refreshTask {
            return try await existingTask.value
        }
        
        let task = Task<String, Error> {
            defer { refreshTask = nil }
            
            guard let refreshToken = try? keychain.getRefreshToken() else {
                throw AuthError.notAuthenticated
            }
            
            logger.info("Refreshing access token")
            
            let response = try await refreshFromBackend(refreshToken: refreshToken)
            
            // Check cancellation before writing back tokens (signOut race guard)
            try Task.checkCancellation()
            
            try keychain.saveAccessToken(response.accessToken)
            try keychain.saveRefreshToken(response.refreshToken)
            cachedAccessToken = response.accessToken
            
            logger.info("Token refreshed successfully")
            return response.accessToken
        }
        
        refreshTask = task
        return try await task.value
    }
    
    /// 检查 JWT 是否即将过期（1 分钟内）
    private func isTokenExpiringSoon(_ token: String) -> Bool {
        guard let payload = decodeJWTPayload(token),
              let exp = payload["exp"] as? TimeInterval else {
            return true
        }
        return Date().timeIntervalSince1970 > (exp - 60)
    }
    
    /// 解码 JWT payload（不验证签名，仅读取过期时间）
    private func decodeJWTPayload(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        
        // Convert base64url to standard base64
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        // 补齐 base64 padding
        while base64.count % 4 != 0 { base64 += "=" }
        
        guard let data = Data(base64Encoded: base64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json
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
    
    private func refreshFromBackend(refreshToken: String) async throws -> TokenResponse {
        let url = URL(string: "\(EnvironmentConfig.shared.apiEndpoint)/api/v1/auth/refresh")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        let body = ["refresh_token": refreshToken]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AuthError.tokenExpired
        }
        
        if httpResponse.statusCode == 401 {
            // Refresh token 已失效，需要重新登录
            try? keychain.clearAllAuthData()
            cachedAccessToken = nil
            throw AuthError.notAuthenticated
        }
        
        guard (200...299).contains(httpResponse.statusCode) else {
            throw AuthError.tokenExpired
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
