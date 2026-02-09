//
//  TranscriptionService.swift
//  Hemory
//
//  转录服务
//

import Foundation
import os.log

actor TranscriptionService {
    static let shared = TranscriptionService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "TranscriptionService")
    private var baseURL: String { EnvironmentConfig.shared.apiEndpoint }
    
    private init() {}
    
    // MARK: - Session Management
    
    func createSession(duration: Int, startTime: Int, language: String = "zh-CN") async throws -> SessionResponse {
        logger.info("Creating transcription session, duration: \(duration)s")
        
        let url = URL(string: "\(baseURL)/api/v1/sessions")!
        let body = CreateSessionRequest(duration: duration, startTime: startTime, language: language)
        
        return try await performRequest(url: url, method: "POST", body: body)
    }
    
    func getSession(sessionId: String) async throws -> SessionData {
        let url = URL(string: "\(baseURL)/api/v1/sessions/\(sessionId)")!
        return try await performRequest(url: url, method: "GET", body: nil as String?)
    }
    
    // MARK: - Upload
    
    func getUploadToken(sessionId: String, segmentType: String, filename: String, size: Int, conversationHash: String) async throws -> UploadTokenResponse {
        logger.info("Getting upload token for \(segmentType)")
        
        let url = URL(string: "\(baseURL)/api/v1/sessions/\(sessionId)/upload-token")!
        let body = UploadTokenRequest(segmentType: segmentType, filename: filename, size: size, conversationHash: conversationHash)
        
        return try await performRequest(url: url, method: "POST", body: body)
    }
    
    func uploadComplete(sessionId: String, segmentType: String, conversationHash: String, blobPath: String) async throws {
        let url = URL(string: "\(baseURL)/api/v1/sessions/\(sessionId)/upload-complete")!
        let body = UploadCompleteRequest(segmentType: segmentType, conversationHash: conversationHash, blobPath: blobPath)
        let _: UploadCompleteResponse = try await performRequest(url: url, method: "POST", body: body)
    }
    
    // MARK: - Status
    
    func getTranscribeStatus(sessionId: String, segmentType: String, conversationHash: String) async throws -> TranscribeStatusResponse {
        let url = URL(string: "\(baseURL)/api/v1/sessions/\(sessionId)/transcribe-status/\(segmentType)?conversation_hash=\(conversationHash)")!
        return try await performRequest(url: url, method: "GET", body: nil as String?)
    }
    
    // MARK: - Download
    
    func getDownloadToken(sessionId: String, segmentType: String, conversationHash: String) async throws -> DownloadTokenResponse {
        let url = URL(string: "\(baseURL)/api/v1/sessions/\(sessionId)/download-token")!
        let body = DownloadTokenRequest(segmentType: segmentType, conversationHash: conversationHash)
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
            throw TranscriptionError.requestFailed
        }
        
        if httpResponse.statusCode == 401 {
            await AuthManager.shared.handleUnauthorized()
            throw TranscriptionError.authenticationFailed
        }
        
        guard (200...299).contains(httpResponse.statusCode) else {
            throw TranscriptionError.requestFailed
        }
        
        return try JSONDecoder().decode(T.self, from: data)
    }
}

// MARK: - Models

struct CreateSessionRequest: Encodable {
    let duration: Int
    let startTime: Int
    let language: String
}

struct SessionResponse: Decodable {
    let sessionId: String
    let status: String
    let requiresPreview: Bool
    let expiresAt: String
}

struct SessionData: Decodable {
    let sessionId: String
    let userId: String
    let duration: Int
    let status: String
}

struct UploadTokenRequest: Encodable {
    let segmentType: String
    let filename: String
    let size: Int
    let conversationHash: String
}

struct UploadTokenResponse: Decodable {
    let sessionId: String
    let provider: String
    let uploadUrl: String
    let blobPath: String
    let expiresAt: String
}

struct UploadCompleteRequest: Encodable {
    let segmentType: String
    let conversationHash: String
    let blobPath: String
}

struct UploadCompleteResponse: Decodable {
    let sessionId: String
    let status: String
}

struct TranscribeStatusResponse: Decodable {
    let sessionId: String
    let segmentType: String
    let status: String
    let progress: Int
}

struct DownloadTokenRequest: Encodable {
    let segmentType: String
    let conversationHash: String
}

struct DownloadTokenResponse: Decodable {
    let sessionId: String
    let downloadUrl: String
    let blobPath: String
}

enum TranscriptionError: Error {
    case requestFailed
    case uploadFailed
    case transcriptionFailed
    case authenticationFailed
}
