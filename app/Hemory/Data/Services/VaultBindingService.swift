//
//  VaultBindingService.swift
//  Hemory
//
//  Vault 绑定服务 — 封装绑定/查询 API
//

import Foundation
import os.log

actor VaultBindingService {
    static let shared = VaultBindingService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "VaultBinding")
    private let baseURL = EnvironmentConfig.shared.apiEndpoint
    
    private init() {}
    
    // MARK: - Bind Vault
    
    struct BindResult {
        let bound: Bool
        let vaultId: String
        let vaultName: String?
        let source: String
        let vaultEndpoint: String?
    }
    
    /// 绑定 Vault（扫码自部署 或 SaaS）
    func bindVault(
        accessToken: String,
        vaultId: String? = nil,
        claimToken: String? = nil,
        source: String
    ) async throws -> BindResult {
        let url = URL(string: "\(baseURL)/api/v1/vault/bind")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        
        var body: [String: Any] = ["source": source]
        if let vaultId { body["vaultId"] = vaultId }
        if let claimToken { body["claimToken"] = claimToken }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw BindingError.networkError
        }
        
        switch httpResponse.statusCode {
        case 200...201:
            let decoded = try JSONDecoder().decode(BindResponse.self, from: data)
            return BindResult(
                bound: decoded.bound,
                vaultId: decoded.vaultId,
                vaultName: decoded.vaultName,
                source: decoded.source,
                vaultEndpoint: decoded.vaultEndpoint
            )
        case 409:
            throw BindingError.alreadyBound
        case 403:
            throw BindingError.invalidClaimToken
        case 404:
            throw BindingError.vaultOffline
        case 502:
            throw BindingError.vaultUnreachable
        default:
            logger.error("Bind failed: HTTP \(httpResponse.statusCode)")
            throw BindingError.bindFailed
        }
    }
    
    // MARK: - Query Binding Status
    
    struct BindingStatus {
        let bound: Bool
        let vaultId: String?
        let vaultName: String?
        let source: String?
        let boundAt: String?
    }
    
    /// 查询当前用户的绑定状态
    func getBindingStatus(accessToken: String) async throws -> BindingStatus {
        let url = URL(string: "\(baseURL)/api/v1/vault/binding")!
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw BindingError.networkError
        }
        
        let decoded = try JSONDecoder().decode(BindingStatusResponse.self, from: data)
        return BindingStatus(
            bound: decoded.bound,
            vaultId: decoded.vaultId,
            vaultName: decoded.vaultName,
            source: decoded.source,
            boundAt: decoded.boundAt
        )
    }
}

// MARK: - Response Models

private struct BindResponse: Codable {
    let bound: Bool
    let vaultId: String
    let vaultName: String?
    let source: String
    let vaultEndpoint: String?
}

private struct BindingStatusResponse: Codable {
    let bound: Bool
    let vaultId: String?
    let vaultName: String?
    let source: String?
    let boundAt: String?
}

// MARK: - Errors

enum BindingError: Error, LocalizedError {
    case alreadyBound
    case invalidClaimToken
    case vaultOffline
    case vaultUnreachable
    case bindFailed
    case networkError
    
    var errorDescription: String? {
        switch self {
        case .alreadyBound: return "已绑定 Vault，无需重复绑定"
        case .invalidClaimToken: return "连接码无效或已过期"
        case .vaultOffline: return "Vault 不在线，请检查设备"
        case .vaultUnreachable: return "无法连接到 Vault"
        case .bindFailed: return "绑定失败，请重试"
        case .networkError: return "网络错误"
        }
    }
}
