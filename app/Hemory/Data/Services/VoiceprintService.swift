//
//  VoiceprintService.swift
//  Hemory
//
//  声纹管理服务
//

import Foundation
import os.log

actor VoiceprintService {
    static let shared = VoiceprintService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "VoiceprintService")
    
    private var baseURL: String { EnvironmentConfig.shared.apiEndpoint }
    
    private init() {}
    
    // MARK: - Profile API
    
    func createProfile(tenantId: String, gender: String? = nil, label: String? = nil) async throws -> VoiceprintProfileResponse {
        logger.info("Creating voiceprint profile")
        
        let url = URL(string: "\(baseURL)/api/v1/voiceprint/voiceprints")!
        let body = CreateProfileRequest(tenantId: tenantId, gender: gender, label: label)
        
        return try await performRequest(url: url, method: "POST", body: body)
    }
    
    func listProfiles(tenantId: String) async throws -> [VoiceprintProfileResponse] {
        let url = URL(string: "\(baseURL)/api/v1/voiceprint/voiceprints?tenant_id=\(tenantId)")!
        return try await performRequest(url: url, method: "GET", body: nil as String?)
    }
    
    func updateProfile(tenantId: String, profileId: String, label: String) async throws -> VoiceprintProfileResponse {
        let url = URL(string: "\(baseURL)/api/v1/voiceprint/voiceprints/\(profileId)")!
        let body = UpdateProfileRequest(tenantId: tenantId, label: label)
        return try await performRequest(url: url, method: "PUT", body: body)
    }
    
    func deleteProfile(tenantId: String, profileId: String) async throws {
        let url = URL(string: "\(baseURL)/api/v1/voiceprint/voiceprints/\(profileId)?tenant_id=\(tenantId)")!
        let _: EmptyResponse = try await performRequest(url: url, method: "DELETE", body: nil as String?)
    }
    
    // MARK: - Enroll API
    
    func enrollEmbedding(tenantId: String, profileId: String, embedding: [Float], updateMode: String = "append") async throws -> EnrollResponse {
        let url = URL(string: "\(baseURL)/api/v1/voiceprint/voiceprints/\(profileId)/enroll_embedding")!
        let body = EnrollRequest(tenantId: tenantId, embedding: embedding, updateMode: updateMode)
        return try await performRequest(url: url, method: "POST", body: body)
    }
    
    func enrollEmbeddings(tenantId: String, profileId: String, embeddings: [[Float]], updateMode: String = "append") async throws -> EnrollResponse {
        let url = URL(string: "\(baseURL)/api/v1/voiceprint/voiceprints/\(profileId)/enroll_embedding")!
        let body = EnrollBatchRequest(tenantId: tenantId, embeddings: embeddings, updateMode: updateMode)
        return try await performRequest(url: url, method: "POST", body: body)
    }
    
    // MARK: - Search API
    
    func searchEmbedding(tenantId: String, embedding: [Float], topK: Int = 5, threshold: Float = 0.78) async throws -> SearchResponse {
        let url = URL(string: "\(baseURL)/api/v1/voiceprint/search_embedding")!
        let body = SearchRequest(tenantId: tenantId, embedding: embedding, topK: topK, threshold: threshold)
        return try await performRequest(url: url, method: "POST", body: body)
    }
    
    // MARK: - Private
    
    private func performRequest<T: Decodable, B: Encodable>(url: URL, method: String, body: B?) async throws -> T {
        let token = try await AuthManager.shared.ensureValidToken()
        
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        
        if let body = body {
            request.httpBody = try JSONEncoder().encode(body)
        }
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw VoiceprintError.networkError
        }
        
        if httpResponse.statusCode == 401 {
            // Token expired, retry with fresh token
            let newToken = try await AuthManager.shared.ensureValidToken()
            request.setValue("Bearer \(newToken)", forHTTPHeaderField: "Authorization")
            let (retryData, retryResponse) = try await URLSession.shared.data(for: request)
            guard let retryHttpResponse = retryResponse as? HTTPURLResponse,
                  (200...299).contains(retryHttpResponse.statusCode) else {
                throw VoiceprintError.authenticationFailed
            }
            if T.self == EmptyResponse.self {
                return EmptyResponse() as! T
            }
            return try JSONDecoder().decode(T.self, from: retryData)
        }
        
        guard (200...299).contains(httpResponse.statusCode) else {
            throw VoiceprintError.serverError(statusCode: httpResponse.statusCode)
        }
        
        if T.self == EmptyResponse.self {
            return EmptyResponse() as! T
        }
        
        return try JSONDecoder().decode(T.self, from: data)
    }
}

// MARK: - Request/Response Models

struct CreateProfileRequest: Encodable {
    let tenantId: String
    let gender: String?
    let label: String?
    
    enum CodingKeys: String, CodingKey {
        case tenantId = "tenant_id"
        case gender, label
    }
}

struct UpdateProfileRequest: Encodable {
    let tenantId: String
    let label: String
    
    enum CodingKeys: String, CodingKey {
        case tenantId = "tenant_id"
        case label
    }
}

struct EnrollRequest: Encodable {
    let tenantId: String
    let embedding: [Float]
    let updateMode: String
    
    enum CodingKeys: String, CodingKey {
        case tenantId = "tenant_id"
        case embedding
        case updateMode = "update_mode"
    }
}

struct EnrollBatchRequest: Encodable {
    let tenantId: String
    let embeddings: [[Float]]
    let updateMode: String
    
    enum CodingKeys: String, CodingKey {
        case tenantId = "tenant_id"
        case embeddings
        case updateMode = "update_mode"
    }
}

struct SearchRequest: Encodable {
    let tenantId: String
    let embedding: [Float]
    let topK: Int
    let threshold: Float
    
    enum CodingKeys: String, CodingKey {
        case tenantId = "tenant_id"
        case embedding
        case topK = "top_k"
        case threshold
    }
}

struct VoiceprintProfileResponse: Decodable {
    let voiceprintId: String
    let label: String?
    let samplesCount: Int
    let status: String
    
    enum CodingKeys: String, CodingKey {
        case voiceprintId = "voiceprint_id"
        case label
        case samplesCount = "samples_count"
        case status
    }
}

struct EnrollResponse: Decodable {
    let samplesCount: Int
    let centroidDim: Int
    
    enum CodingKeys: String, CodingKey {
        case samplesCount = "samples_count"
        case centroidDim = "centroid_dim"
    }
}

struct SearchResponse: Decodable {
    let tenantId: String
    let result: SearchResult
    
    enum CodingKeys: String, CodingKey {
        case tenantId = "tenant_id"
        case result
    }
}

struct SearchResult: Decodable {
    let decision: String
    let voiceprintId: String?
    let label: String?
    let score: Float?
    
    enum CodingKeys: String, CodingKey {
        case decision
        case voiceprintId = "voiceprint_id"
        case label, score
    }
}

struct EmptyResponse: Decodable {}

enum VoiceprintError: Error {
    case networkError
    case authenticationFailed
    case serverError(statusCode: Int)
    case invalidEmbedding
}
