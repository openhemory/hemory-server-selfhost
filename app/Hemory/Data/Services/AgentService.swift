//
//  AgentService.swift
//  Hemory
//
//  AI Agent 服务 - 支持 SSE 流式响应
//

import Foundation
import os.log

actor AgentService {
    static let shared = AgentService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "AgentService")
    private var baseURL: String { EnvironmentConfig.shared.apiEndpoint }
    
    private init() {}
    
    // MARK: - Agent Configuration
    
    func getAgentConfig(agentId: String) async throws -> AgentConfig {
        let url = URL(string: "\(baseURL)/api/v1/agents/\(agentId)/config")!
        return try await performRequest(url: url, method: "GET", body: nil as String?)
    }
    
    func listAgents() async throws -> [AgentInfo] {
        let url = URL(string: "\(baseURL)/api/v1/agents")!
        return try await performRequest(url: url, method: "GET", body: nil as String?)
    }
    
    // MARK: - Chat (Streaming)
    
    func chat(agentId: String, conversationId: String, messages: [ChatMessageRequest], 
              stream: Bool = true) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let url = URL(string: "\(baseURL)/api/v1/agents/\(agentId)/chat")!
                    let token = try await AuthManager.shared.ensureValidToken()
                    
                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    
                    let body = ChatRequest(conversationId: conversationId, messages: messages, stream: stream)
                    request.httpBody = try JSONEncoder().encode(body)
                    
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    
                    guard let httpResponse = response as? HTTPURLResponse else {
                        continuation.finish(throwing: AgentError.requestFailed)
                        return
                    }
                    
                    if httpResponse.statusCode == 401 {
                        await AuthManager.shared.handleUnauthorized()
                        continuation.finish(throwing: AgentError.authenticationFailed)
                        return
                    }
                    
                    guard (200...299).contains(httpResponse.statusCode) else {
                        continuation.finish(throwing: AgentError.requestFailed)
                        return
                    }
                    
                    // Parse SSE stream
                    var buffer = ""
                    for try await byte in bytes {
                        buffer.append(Character(UnicodeScalar(byte)))
                        
                        while let newlineIndex = buffer.firstIndex(of: "\n") {
                            let line = String(buffer[..<newlineIndex])
                            buffer = String(buffer[buffer.index(after: newlineIndex)...])
                            
                            if line.hasPrefix("data: ") {
                                let jsonStr = String(line.dropFirst(6))
                                if jsonStr == "[DONE]" {
                                    continuation.finish()
                                    return
                                }
                                
                                if let data = jsonStr.data(using: .utf8),
                                   let event = try? JSONDecoder().decode(ChatStreamEvent.self, from: data) {
                                    continuation.yield(event)
                                }
                            }
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
    
    // MARK: - Non-streaming Chat
    
    func chatSync(agentId: String, conversationId: String, messages: [ChatMessageRequest]) async throws -> ChatResponse {
        let url = URL(string: "\(baseURL)/api/v1/agents/\(agentId)/chat")!
        let body = ChatRequest(conversationId: conversationId, messages: messages, stream: false)
        return try await performRequest(url: url, method: "POST", body: body)
    }
    
    // MARK: - Image Generation
    
    func generateImage(agentId: String, prompt: String, conversationId: String) async throws -> ImageGenerationTask {
        let url = URL(string: "\(baseURL)/api/v1/agents/\(agentId)/generate_image")!
        let body = ImageGenerationRequest(prompt: prompt, conversationId: conversationId)
        return try await performRequest(url: url, method: "POST", body: body)
    }
    
    func getImageTaskStatus(taskId: String) async throws -> ImageGenerationTask {
        let url = URL(string: "\(baseURL)/api/v1/agents/tasks/\(taskId)")!
        return try await performRequest(url: url, method: "GET", body: nil as String?)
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
            throw AgentError.requestFailed
        }
        
        if httpResponse.statusCode == 401 {
            await AuthManager.shared.handleUnauthorized()
            throw AgentError.authenticationFailed
        }
        
        guard (200...299).contains(httpResponse.statusCode) else {
            throw AgentError.requestFailed
        }
        
        return try JSONDecoder().decode(T.self, from: data)
    }
}

// MARK: - Models

struct AgentConfig: Decodable {
    let agentId: String
    let name: String
    let description: String
    let systemPrompt: String?
    let suggestedPrompts: [String]?
    let maxTokens: Int?
    let temperature: Double?
}

struct AgentInfo: Decodable, Identifiable {
    let id: String
    let name: String
    let description: String
    let icon: String?
}

struct ChatRequest: Encodable {
    let conversationId: String
    let messages: [ChatMessageRequest]
    let stream: Bool
}

struct ChatMessageRequest: Encodable {
    let role: String
    let content: String
}

struct ChatResponse: Decodable {
    let conversationId: String
    let message: ChatMessageResponse
}

struct ChatMessageResponse: Decodable {
    let role: String
    let content: String
}

struct ChatStreamEvent: Decodable {
    let type: String
    let content: String?
    let executionId: String?
    let resultUrl: String?
}

struct ImageGenerationRequest: Encodable {
    let prompt: String
    let conversationId: String
}

struct ImageGenerationTask: Decodable {
    let taskId: String
    let status: String
    let imageUrl: String?
    let error: String?
}

enum AgentError: Error {
    case requestFailed
    case streamingFailed
    case imageGenerationFailed
    case authenticationFailed
}
