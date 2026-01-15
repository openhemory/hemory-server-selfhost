//
//  AuthManager.swift
//  Hemory
//
//  认证管理服务
//

import Foundation
import AuthenticationServices
import os.log

actor AuthManager {
    static let shared = AuthManager()
    
    private let logger = Logger(subsystem: "app.hemory", category: "AuthManager")
    private let keychain = KeychainService.shared
    
    private var cachedToken: String?
    private var cachedUser: User?
    
    private init() {}
    
    // MARK: - Public API
    
    func isAuthenticated() async -> Bool {
        if let token = try? keychain.getToken() {
            cachedToken = token
            return true
        }
        return false
    }
    
    func getCurrentUser() async -> User? {
        if let user = cachedUser {
            return user
        }
        if let userData = try? keychain.getUserData() {
            cachedUser = userData
            return userData
        }
        return nil
    }
    
    func ensureValidToken() async throws -> String {
        if let token = cachedToken {
            return token
        }
        if let token = try? keychain.getToken() {
            cachedToken = token
            return token
        }
        throw AuthError.notAuthenticated
    }
    
    func signInWithApple(credential: ASAuthorizationAppleIDCredential) async throws -> User {
        logger.info("Signing in with Apple ID")
        
        let appleUserId = credential.user
        let name = [credential.fullName?.givenName, credential.fullName?.familyName]
            .compactMap { $0 }.joined(separator: " ")
        let email = credential.email
        
        // 调用后端 API 获取 token
        let token = try await loginToBackend(appleUserId: appleUserId)
        
        // 保存到 Keychain
        try keychain.saveToken(token)
        cachedToken = token
        
        let user = User(appleUserId: appleUserId, name: name.isEmpty ? nil : name, email: email)
        try keychain.saveUserData(user)
        cachedUser = user
        
        logger.info("Sign in successful")
        return user
    }
    
    func signOut() async {
        logger.info("Signing out")
        try? keychain.deleteToken()
        try? keychain.deleteUserData()
        cachedToken = nil
        cachedUser = nil
    }
    
    func handleTokenExpired() async throws -> String {
        logger.warning("Token expired, re-authenticating")
        guard let user = cachedUser else {
            throw AuthError.notAuthenticated
        }
        let token = try await loginToBackend(appleUserId: user.appleUserId)
        try keychain.saveToken(token)
        cachedToken = token
        return token
    }
    
    // MARK: - Private
    
    private func loginToBackend(appleUserId: String) async throws -> String {
        let urlString = "\(EnvironmentConfig.shared.apiEndpoint)/api/v1/auth/apple-login"
        print("[AuthManager] 🔐 Login URL: \(urlString)")
        
        let url = URL(string: urlString)!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        let systemVersion = await UIDevice.current.systemVersion
        let body: [String: Any] = [
            "appleUserId": appleUserId,
            "deviceInfo": ["platform": "iOS", "version": systemVersion],
            "language": Locale.current.identifier,
            "apiVersion": "2.0"
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        print("[AuthManager] 📤 Request body: \(body)")
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            
            guard let httpResponse = response as? HTTPURLResponse else {
                print("[AuthManager] ❌ Invalid response type")
                throw AuthError.loginFailed
            }
            
            print("[AuthManager] 📥 Response status: \(httpResponse.statusCode)")
            
            if let responseString = String(data: data, encoding: .utf8) {
                print("[AuthManager] 📥 Response body: \(responseString)")
            }
            
            guard (200...299).contains(httpResponse.statusCode) else {
                print("[AuthManager] ❌ HTTP error: \(httpResponse.statusCode)")
                throw AuthError.loginFailed
            }
            
            let result = try JSONDecoder().decode(LoginResponse.self, from: data)
            print("[AuthManager] ✅ Login successful, token received")
            return result.token
        } catch let error as AuthError {
            throw error
        } catch {
            print("[AuthManager] ❌ Network error: \(error)")
            throw AuthError.loginFailed
        }
    }
}

// MARK: - Models

struct LoginResponse: Codable {
    let token: String
    let userId: String
    let expiresAt: String
}

enum AuthError: Error {
    case notAuthenticated
    case loginFailed
    case tokenExpired
}
