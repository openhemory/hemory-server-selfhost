//
//  SummaryService.swift
//  Hemory
//
//  摘要生成服务
//

import Foundation
import os.log

actor SummaryService {
    static let shared = SummaryService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "SummaryService")
    private var baseURL: String { EnvironmentConfig.shared.apiEndpoint }
    
    private init() {}
    
    // MARK: - Summary Generation
    
    func generateSummary(text: String, segmentDuration: Int = 180) async throws -> SummaryResponse {
        logger.info("Generating summary for text of length: \(text.count)")
        
        let url = URL(string: "\(baseURL)/api/v1/summary")!
        let token = try await AuthManager.shared.ensureValidToken()
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        
        let body = SummaryRequest(text: text, segmentDurationSeconds: segmentDuration)
        request.httpBody = try JSONEncoder().encode(body)
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw SummaryError.requestFailed
        }
        
        if httpResponse.statusCode == 401 {
            await AuthManager.shared.handleUnauthorized()
            throw SummaryError.authenticationFailed
        }
        
        guard (200...299).contains(httpResponse.statusCode) else {
            throw SummaryError.requestFailed
        }
        
        let result = try JSONDecoder().decode(SummaryResponse.self, from: data)
        logger.info("Summary generated: \(result.summary.prefix(50))...")
        return result
    }
    
    func generateSummaryFromTranscript(at url: URL) async throws -> SummaryResponse {
        let data = try Data(contentsOf: url)
        
        // 尝试解析为 JSON 格式
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let text = json["text"] as? String {
            return try await generateSummary(text: text)
        }
        
        // 尝试解析为 SRT 格式
        if let srtText = String(data: data, encoding: .utf8) {
            let parsed = SRTParser.shared.parse(srtText)
            let fullText = parsed.map { $0.text }.joined(separator: " ")
            return try await generateSummary(text: fullText)
        }
        
        throw SummaryError.invalidFormat
    }
}

// MARK: - Models

struct SummaryRequest: Encodable {
    let text: String
    let segmentDurationSeconds: Int
    
    enum CodingKeys: String, CodingKey {
        case text
        case segmentDurationSeconds = "segment_duration_seconds"
    }
}

struct SummaryResponse: Decodable {
    let summary: String
    let model: String
    let category: String?
}

enum SummaryError: Error {
    case requestFailed
    case invalidFormat
    case authenticationFailed
}
