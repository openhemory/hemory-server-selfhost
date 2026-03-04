//
//  TimelineService.swift
//  Hemory
//
//  时间线服务 - API 调用 + 本地缓存管理
//

import Foundation
import os.log

actor TimelineService: TimelineRepository {
    static let shared = TimelineService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "TimelineService")
    private let fileManager = FileManager.default
    
    /// 缓存过期天数
    private let cacheExpirationDays = 30
    
    private init() {}
    
    // MARK: - Vault URL
    
    private func vaultBaseURL() async -> String? {
        await AuthManager.shared.resolveVaultURL()
    }
    
    // MARK: - TimelineRepository
    
    func getTimeline(for date: String) async throws -> DailyTimeline? {
        logger.info("📅 [getTimeline] date=\(date)")
        
        // 尝试从服务端刷新（refreshTimeline 内部会处理 304 和缓存）
        do {
            if let refreshed = try await refreshTimeline(for: date) {
                logger.info("📅 [getTimeline] ✅ from server: version=\(refreshed.version), segments=\(refreshed.segments.count)")
                return refreshed
            }
        } catch {
            logger.warning("📅 [getTimeline] ⚠️ refresh failed: \(error.localizedDescription)")
        }
        
        // 服务端不可用时回退到缓存
        let cached = getCachedTimeline(for: date)
        if let cached {
            logger.info("📅 [getTimeline] 📦 fallback to cache: version=\(cached.version), segments=\(cached.segments.count)")
        } else {
            logger.info("📅 [getTimeline] ❌ no data available")
        }
        return cached
    }
    
    func refreshTimeline(for date: String) async throws -> DailyTimeline? {
        guard let baseURL = await vaultBaseURL() else {
            logger.warning("🌐 [refreshTimeline] ❌ vault endpoint unavailable (bound but offline)")
            throw TimelineError.invalidURL
        }
        logger.info("🌐 [refreshTimeline] vaultBaseURL=\(baseURL)")
        
        let token = try await AuthManager.shared.ensureValidToken()
        logger.info("🌐 [refreshTimeline] token acquired (length=\(token.count))")
        
        guard let url = URL(string: "\(baseURL)/timeline/\(date)") else {
            logger.error("🌐 [refreshTimeline] ❌ invalid URL: \(baseURL)/timeline/\(date)")
            throw TimelineError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        
        // 条件请求：携带本地缓存的 version
        if let cached = getCachedTimeline(for: date) {
            request.setValue("\(cached.version)", forHTTPHeaderField: "If-None-Match")
            logger.info("🌐 [refreshTimeline] If-None-Match=\(cached.version)")
        }
        
        logger.info("🌐 [refreshTimeline] >>> GET \(url.absoluteString)")
        logger.info("🌐 [refreshTimeline] >>> Headers: Authorization=Bearer \(String(token.prefix(8)))..., If-None-Match=\(request.value(forHTTPHeaderField: "If-None-Match") ?? "none")")
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            logger.error("🌐 [refreshTimeline] ❌ non-HTTP response")
            throw TimelineError.requestFailed
        }
        
        let responseBody = String(data: data, encoding: .utf8) ?? "(binary \(data.count) bytes)"
        logger.info("🌐 [refreshTimeline] <<< HTTP \(httpResponse.statusCode)")
        logger.info("🌐 [refreshTimeline] <<< Response headers: \(httpResponse.allHeaderFields.map { "\($0.key): \($0.value)" }.joined(separator: ", "))")
        logger.info("🌐 [refreshTimeline] <<< Body (\(data.count) bytes): \(responseBody.prefix(500))")
        
        if httpResponse.statusCode == 401 {
            logger.error("🌐 [refreshTimeline] ❌ 401 Unauthorized")
            await AuthManager.shared.handleUnauthorized()
            throw TimelineError.authenticationFailed
        }
        
        // 304 Not Modified - 缓存仍然有效
        if httpResponse.statusCode == 304 {
            logger.info("🌐 [refreshTimeline] ✅ 304 Not Modified, using cache")
            return getCachedTimeline(for: date)
        }
        
        guard (200...299).contains(httpResponse.statusCode) else {
            logger.error("🌐 [refreshTimeline] ❌ HTTP \(httpResponse.statusCode): \(responseBody.prefix(200))")
            throw TimelineError.requestFailed
        }
        
        do {
            let timeline = try DailyTimeline.jsonDecoder.decode(DailyTimeline.self, from: data)
            logger.info("🌐 [refreshTimeline] ✅ decoded: date=\(timeline.date), version=\(timeline.version), segments=\(timeline.segments.count)")
            
            // 写入本地缓存
            saveToCache(data: data, for: date)
            logger.info("🌐 [refreshTimeline] cached to disk")
            
            return timeline
        } catch {
            logger.error("🌐 [refreshTimeline] ❌ decode failed: \(error.localizedDescription)")
            logger.error("🌐 [refreshTimeline] ❌ raw JSON: \(responseBody.prefix(500))")
            throw error
        }
    }
    
    func getTimelineRange(from startDate: String, to endDate: String) async throws -> [TimelineRangeSummary] {
        guard let baseURL = await vaultBaseURL() else {
            logger.warning("🌐 [getTimelineRange] ❌ vault endpoint unavailable")
            throw TimelineError.invalidURL
        }
        let token = try await AuthManager.shared.ensureValidToken()
        
        guard let url = URL(string: "\(baseURL)/timeline/range?start=\(startDate)&end=\(endDate)") else {
            logger.error("🌐 [getTimelineRange] ❌ invalid URL")
            throw TimelineError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        
        logger.info("🌐 [getTimelineRange] >>> GET \(url.absoluteString)")
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw TimelineError.requestFailed
        }
        
        let responseBody = String(data: data, encoding: .utf8) ?? "(binary \(data.count) bytes)"
        logger.info("🌐 [getTimelineRange] <<< HTTP \(httpResponse.statusCode), body (\(data.count) bytes): \(responseBody.prefix(500))")
        
        if httpResponse.statusCode == 401 {
            await AuthManager.shared.handleUnauthorized()
            throw TimelineError.authenticationFailed
        }
        
        guard (200...299).contains(httpResponse.statusCode) else {
            logger.error("🌐 [getTimelineRange] ❌ HTTP \(httpResponse.statusCode)")
            throw TimelineError.requestFailed
        }
        
        let rangeResponse = try JSONDecoder().decode(TimelineRangeAPIResponse.self, from: data)
        logger.info("🌐 [getTimelineRange] ✅ days=\(rangeResponse.days.count)")
        return rangeResponse.days.map { day in
            TimelineRangeSummary(
                date: day.date,
                segmentCount: day.segmentCount,
                totalDurationMs: day.totalDurationMs
            )
        }
    }
    
    func rebuildTimeline(for date: String) async throws {
        guard let baseURL = await vaultBaseURL() else {
            logger.warning("🔨 [rebuildTimeline] ❌ vault endpoint unavailable")
            throw TimelineError.invalidURL
        }
        let token = try await AuthManager.shared.ensureValidToken()
        
        // Get user ID from keychain
        guard let userData = try? KeychainService.shared.getUserData() else {
            logger.error("🔨 [rebuildTimeline] ❌ no user data in keychain")
            throw TimelineError.authenticationFailed
        }
        
        let userId = userData.appleUserId
        
        guard let url = URL(string: "\(baseURL)/timeline/rebuild") else {
            logger.error("🔨 [rebuildTimeline] ❌ invalid URL")
            throw TimelineError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        let body: [String: String] = [
            "user_id": userId,
            "date": date
        ]
        request.httpBody = try JSONEncoder().encode(body)
        
        logger.info("🔨 [rebuildTimeline] >>> POST \(url.absoluteString)")
        logger.info("🔨 [rebuildTimeline] >>> Body: \(body)")
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw TimelineError.requestFailed
        }
        
        let responseBody = String(data: data, encoding: .utf8) ?? "(binary \(data.count) bytes)"
        logger.info("🔨 [rebuildTimeline] <<< HTTP \(httpResponse.statusCode), body: \(responseBody)")
        
        if httpResponse.statusCode == 401 {
            await AuthManager.shared.handleUnauthorized()
            throw TimelineError.authenticationFailed
        }
        
        guard httpResponse.statusCode == 202 else {
            logger.error("🔨 [rebuildTimeline] ❌ HTTP \(httpResponse.statusCode)")
            throw TimelineError.requestFailed
        }
        
        logger.info("🔨 [rebuildTimeline] ✅ rebuild started")
    }
    
    // MARK: - Speech Density
    
    func fetchSpeechDensity(for date: String) async -> SpeechDensityResponse? {
        guard let baseURL = await vaultBaseURL() else { return nil }
        
        let token: String
        do {
            token = try await AuthManager.shared.ensureValidToken()
        } catch {
            return nil
        }
        
        let userTZ = TimeZone.current.identifier
        guard var components = URLComponents(string: "\(baseURL)/timeline/\(date)/speech-density") else { return nil }
        components.queryItems = [URLQueryItem(name: "tz", value: userTZ)]
        guard let url = components.url else { return nil }
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                return nil
            }
            return try JSONDecoder().decode(SpeechDensityResponse.self, from: data)
        } catch {
            logger.debug("Speech density fetch failed for \(date): \(error.localizedDescription)")
            return nil
        }
    }
    
    // MARK: - AI Split
    
    func fetchAISplit(for date: String, force: Bool = false) async -> AISplitResponse? {
        // 非强制时先读缓存
        if !force, let cached = getCachedAISplit(for: date) {
            logger.info("🤖 [fetchAISplit] cache hit for \(date), segments=\(cached.segments.count)")
            return cached
        }
        
        guard let baseURL = await vaultBaseURL() else { return nil }
        
        let token: String
        do {
            token = try await AuthManager.shared.ensureValidToken()
        } catch {
            return nil
        }
        
        let userTZ = TimeZone.current.identifier
        guard let url = URL(string: "\(baseURL)/timeline/\(date)/ai-split") else { return nil }
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120
        
        let body: [String: Any] = ["force": force, "tz": userTZ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else { return nil }
            
            if httpResponse.statusCode == 401 {
                await AuthManager.shared.handleUnauthorized()
                return nil
            }
            
            guard (200...299).contains(httpResponse.statusCode) else {
                let body = String(data: data, encoding: .utf8) ?? ""
                logger.error("AI split failed for \(date): HTTP \(httpResponse.statusCode) \(body.prefix(200))")
                return nil
            }
            
            let result = try JSONDecoder().decode(AISplitResponse.self, from: data)
            if !result.segments.isEmpty {
                saveAISplitToCache(data: data, for: date)
            }
            return result
        } catch {
            logger.error("AI split request failed for \(date): \(error.localizedDescription)")
            return nil
        }
    }
    
    private nonisolated func aiSplitCacheURL(for date: String) -> URL {
        let parts = date.split(separator: "-")
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory/users/\(dirName)/ai_split")
        guard parts.count == 3 else {
            return base.appendingPathComponent("\(date).json")
        }
        let year = String(parts[0])
        let mmdd = String(parts[1]) + String(parts[2])
        return base.appendingPathComponent("\(year)/\(mmdd).json")
    }
    
    nonisolated func getCachedAISplit(for date: String) -> AISplitResponse? {
        let url = aiSplitCacheURL(for: date)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(AISplitResponse.self, from: data)
        } catch {
            return nil
        }
    }
    
    private func saveAISplitToCache(data: Data, for date: String) {
        let url = aiSplitCacheURL(for: date)
        let dir = url.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            logger.info("🤖 [fetchAISplit] cached to \(url.lastPathComponent)")
        } catch {
            logger.warning("Failed to cache AI split for \(date): \(error.localizedDescription)")
        }
    }
    
    // MARK: - Local Cache
    
    nonisolated func getCachedTimeline(for date: String) -> DailyTimeline? {
        let cacheURL = cacheFileURL(for: date)
        guard FileManager.default.fileExists(atPath: cacheURL.path) else { return nil }
        
        do {
            let data = try Data(contentsOf: cacheURL)
            return try DailyTimeline.jsonDecoder.decode(DailyTimeline.self, from: data)
        } catch {
            let raw = try? String(contentsOf: cacheURL, encoding: .utf8)
            Logger(subsystem: "app.hemory", category: "TimelineService")
                .error("📦 [getCachedTimeline] decode failed for \(date): \(error.localizedDescription), raw: \(raw?.prefix(300) ?? "nil")")
            return nil
        }
    }
    
    func cleanExpiredCache() async {
        let cacheDir = timelineCacheDirectory()
        guard fileManager.fileExists(atPath: cacheDir.path) else { return }
        
        let cutoff = Calendar.current.date(byAdding: .day, value: -cacheExpirationDays, to: Date()) ?? Date()
        
        guard let yearDirs = try? fileManager.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) else { return }
        
        for yearDir in yearDirs {
            guard let files = try? fileManager.contentsOfDirectory(at: yearDir, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            
            for file in files where file.pathExtension == "json" {
                guard let attrs = try? file.resourceValues(forKeys: [.contentModificationDateKey]),
                      let modDate = attrs.contentModificationDate,
                      modDate < cutoff else { continue }
                
                try? fileManager.removeItem(at: file)
                logger.debug("Cleaned expired cache: \(file.lastPathComponent)")
            }
            
            // 清理空的年份目录
            if let remaining = try? fileManager.contentsOfDirectory(at: yearDir, includingPropertiesForKeys: nil), remaining.isEmpty {
                try? fileManager.removeItem(at: yearDir)
            }
        }
    }
    
    // MARK: - Private Helpers
    
    private func timelineCacheDirectory() -> URL {
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory/users/\(dirName)/timeline")
    }
    
    private nonisolated func cacheFileURL(for date: String) -> URL {
        // date format: YYYY-MM-DD → cache path: timeline/{YYYY}/{MMDD}.json
        let parts = date.split(separator: "-")
        guard parts.count == 3 else {
            // Fallback
            let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
            return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Hemory/users/\(dirName)/timeline/\(date).json")
        }
        let year = String(parts[0])
        let mmdd = String(parts[1]) + String(parts[2])
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory/users/\(dirName)/timeline/\(year)/\(mmdd).json")
    }
    
    private func saveToCache(data: Data, for date: String) {
        let cacheURL = cacheFileURL(for: date)
        let dir = cacheURL.deletingLastPathComponent()
        
        do {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: cacheURL, options: .atomic)
        } catch {
            logger.warning("Failed to cache timeline for \(date): \(error.localizedDescription)")
        }
    }
}

// MARK: - API Response Models

private struct TimelineRangeAPIResponse: Decodable {
    let start: String
    let end: String
    let days: [TimelineRangeDaySummary]
}

private struct TimelineRangeDaySummary: Decodable {
    let date: String
    let version: Int
    let segmentCount: Int
    let totalDurationMs: Int
    
    enum CodingKeys: String, CodingKey {
        case date
        case version
        case segmentCount = "segment_count"
        case totalDurationMs = "total_duration_ms"
    }
}

// MARK: - Errors

enum TimelineError: Error, LocalizedError {
    case invalidURL
    case requestFailed
    case authenticationFailed
    
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid timeline URL"
        case .requestFailed: return "Timeline request failed"
        case .authenticationFailed: return "Authentication failed"
        }
    }
}
