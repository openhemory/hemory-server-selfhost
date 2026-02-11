//
//  VaultUploader.swift
//  Hemory Watch App
//
//  Vault 音频上传服务
//  - 上传录音文件到 Vault /ingest/audio
//  - JWT 认证（从 WatchAuthManager 获取 token）
//  - 离线队列持久化 + 失败重试（指数退避）
//  - 幂等去重（conv_id + segment_index）
//  - 网络状态监控（NWPathMonitor）
//

import Foundation
import Network

class VaultUploader: ObservableObject {
    static let shared = VaultUploader()
    
    // MARK: - Vault 配置
    
    /// 动态获取 Vault 地址（从 WatchAuthManager 缓存读取，fallback 到默认值）
    private var vaultBaseURL: String {
        get async {
            await WatchAuthManager.shared.getVaultEndpoint()
        }
    }
    
    // MARK: - 上传状态
    
    enum UploadStatus {
        case idle
        case uploading(progress: Double)
        case success
        case failed(error: String)
        case offline
    }
    
    @Published private(set) var status: UploadStatus = .idle
    @Published private(set) var uploadedSegments: Int = 0
    @Published private(set) var pendingSegments: Int = 0
    
    // MARK: - 离线队列
    
    struct PendingUpload: Codable, Equatable {
        let id: UUID
        let convId: String
        let segmentIndex: Int
        let fileName: String
        let recordedAt: String
        let durationMs: Int
        let source: String
        let createdAt: Date
        var retryCount: Int
        var lastAttemptAt: Date?
        
        static let maxRetries = 10
        
        /// 去重 key
        var deduplicationKey: String { "\(convId)_\(segmentIndex)" }
    }
    
    private var pendingUploads: [PendingUpload] = []
    private let pendingUploadsURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("pending_uploads.json")
    }()
    private var isProcessingQueue = false
    
    // MARK: - 网络监控（按需启停，无待上传时不运行）
    
    private var networkMonitor: NWPathMonitor?
    private let networkQueue = DispatchQueue(label: "app.hemory.vault.network")
    @Published private(set) var isNetworkAvailable: Bool = false
    private var isMonitoringNetwork = false
    
    // MARK: - Init
    
    private init() {
        loadPendingUploads()
        // 仅在有待上传时启动网络监控
        if !pendingUploads.isEmpty {
            startNetworkMonitoring()
        }
        observeAuthTokenRefresh()
    }
    
    deinit {
        stopNetworkMonitoring()
    }
    
    // MARK: - Auth Token 刷新监听
    
    /// 监听 iPhone 推送的新 token，auth 失败后队列恢复上传
    private func observeAuthTokenRefresh() {
        NotificationCenter.default.addObserver(
            forName: .watchAuthTokensSynced,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            if !self.isProcessingQueue && !self.pendingUploads.isEmpty {
                LogManager.shared.info(.network, "VaultUploader: auth tokens refreshed, resuming queue...")
                self.processQueue()
            }
        }
    }
    
    // MARK: - Public API
    
    /// 将录音文件加入上传队列
    func enqueueUpload(
        convId: String,
        segmentIndex: Int,
        fileName: String,
        recordedAt: Date,
        durationMs: Int,
        source: String = "watch"
    ) {
        let formatter = ISO8601DateFormatter()
        let upload = PendingUpload(
            id: UUID(),
            convId: convId,
            segmentIndex: segmentIndex,
            fileName: fileName,
            recordedAt: formatter.string(from: recordedAt),
            durationMs: durationMs,
            source: source,
            createdAt: Date(),
            retryCount: 0,
            lastAttemptAt: nil
        )
        
        // 幂等去重
        let key = upload.deduplicationKey
        if let existingIndex = pendingUploads.firstIndex(where: { $0.deduplicationKey == key }) {
            pendingUploads[existingIndex] = upload
            LogManager.shared.info(.network, "VaultUploader: replaced existing upload for \(key)")
        } else {
            pendingUploads.append(upload)
            LogManager.shared.info(.network, "VaultUploader: enqueued upload for \(key)")
        }
        
        pendingSegments = pendingUploads.count
        savePendingUploads()
        
        // 确保网络监控已启动
        startNetworkMonitoring()
        
        // 立即尝试处理
        processQueue()
    }
    
    // MARK: - 网络监控
    
    private func startNetworkMonitoring() {
        guard !isMonitoringNetwork else { return }
        isMonitoringNetwork = true
        
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                let wasAvailable = self?.isNetworkAvailable ?? false
                let nowAvailable = path.status == .satisfied
                self?.isNetworkAvailable = nowAvailable
                
                if !wasAvailable && nowAvailable {
                    LogManager.shared.info(.network, "VaultUploader: network restored, processing queue...")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        self?.processQueue()
                    }
                }
            }
        }
        monitor.start(queue: networkQueue)
        networkMonitor = monitor
        LogManager.shared.info(.network, "VaultUploader: network monitoring started")
    }
    
    private func stopNetworkMonitoring() {
        guard isMonitoringNetwork else { return }
        networkMonitor?.cancel()
        networkMonitor = nil
        isMonitoringNetwork = false
        isNetworkAvailable = false
        LogManager.shared.info(.network, "VaultUploader: network monitoring stopped (queue empty)")
    }
    
    // MARK: - 队列处理
    
    private func processQueue() {
        guard !isProcessingQueue else { return }
        guard isNetworkAvailable else {
            DispatchQueue.main.async { self.status = .offline }
            return
        }
        guard !pendingUploads.isEmpty else { return }
        
        isProcessingQueue = true
        processNextItem()
    }
    
    private func processNextItem() {
        guard let upload = pendingUploads.first else {
            isProcessingQueue = false
            DispatchQueue.main.async {
                self.status = .idle
                // 队列清空，停止网络监控以省电
                self.stopNetworkMonitoring()
            }
            return
        }
        
        // 文件校验
        let storage = StorageManager.shared
        let fileURL = storage.recordingURL(for: upload.fileName)
        let fm = FileManager.default
        
        guard fm.fileExists(atPath: fileURL.path) else {
            LogManager.shared.warning(.network, "VaultUploader: file not found, removing from queue: \(upload.fileName)")
            pendingUploads.removeFirst()
            pendingSegments = pendingUploads.count
            savePendingUploads()
            processNextItem()
            return
        }
        
        guard let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
              let size = attrs[.size] as? Int64, size > 0 else {
            LogManager.shared.error(.network, "VaultUploader: file empty or unreadable: \(upload.fileName)")
            pendingUploads.removeFirst()
            pendingSegments = pendingUploads.count
            savePendingUploads()
            processNextItem()
            return
        }
        
        DispatchQueue.main.async { self.status = .uploading(progress: 0) }
        
        Task {
            do {
                try await uploadToVault(upload: upload, fileURL: fileURL)
                
                await MainActor.run {
                    self.pendingUploads.removeFirst()
                    self.uploadedSegments += 1
                    self.pendingSegments = self.pendingUploads.count
                    self.savePendingUploads()
                    self.status = .success
                    LogManager.shared.info(.network, "VaultUploader: uploaded \(upload.deduplicationKey)")
                    
                    // 继续处理下一个
                    self.processNextItem()
                }
                
            } catch let error as UploadError {
                await MainActor.run {
                    self.handleUploadError(error, for: upload)
                }
            } catch {
                await MainActor.run {
                    self.handleUploadError(.networkError(error.localizedDescription), for: upload)
                }
            }
        }
    }
    
    // MARK: - HTTP 上传
    
    private enum UploadError: Error {
        case networkError(String)
        case authError
        case clientError(Int, String)  // 400, 403, 404, 422
        case serverError(Int)          // 5xx
    }
    
    private func uploadToVault(upload: PendingUpload, fileURL: URL) async throws {
        // 获取 JWT token
        let token: String
        do {
            token = try await WatchAuthManager.shared.ensureValidToken()
        } catch {
            throw UploadError.authError
        }
        
        // 获取 user_id
        guard let user = await WatchAuthManager.shared.getCurrentUser() else {
            throw UploadError.authError
        }
        
        let url = URL(string: "\(await vaultBaseURL)/ingest/audio")!
        let boundary = UUID().uuidString
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120
        
        // Build multipart body
        let fileData = try Data(contentsOf: fileURL)
        var body = Data()
        
        let fields: [(String, String)] = [
            ("user_id", user.appleUserId),
            ("conv_id", upload.convId),
            ("segment_index", String(upload.segmentIndex)),
            ("recorded_at", upload.recordedAt),
            ("duration_ms", String(upload.durationMs)),
            ("source", upload.source),
        ]
        
        for (key, value) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        
        // File field
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(upload.fileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/mp4\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n".data(using: .utf8)!)
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        
        request.httpBody = body
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw UploadError.networkError("Invalid response")
        }
        
        switch httpResponse.statusCode {
        case 200...299:
            return // Success
        case 401:
            // Try token refresh and retry once
            let newToken = try await refreshAndRetry(upload: upload, fileURL: fileURL)
            _ = newToken // retry succeeded
        case 400, 403, 404, 422:
            let detail = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw UploadError.clientError(httpResponse.statusCode, detail)
        default:
            throw UploadError.serverError(httpResponse.statusCode)
        }
    }
    
    private func refreshAndRetry(upload: PendingUpload, fileURL: URL) async throws -> String {
        // 强制刷新 token，不使用缓存（服务端已返回 401）
        let token: String
        do {
            token = try await WatchAuthManager.shared.ensureValidToken(forceRefresh: true)
        } catch {
            throw UploadError.authError
        }
        
        guard let user = await WatchAuthManager.shared.getCurrentUser() else {
            throw UploadError.authError
        }
        
        let url = URL(string: "\(await vaultBaseURL)/ingest/audio")!
        let boundary = UUID().uuidString
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120
        
        let fileData = try Data(contentsOf: fileURL)
        var body = Data()
        
        let fields: [(String, String)] = [
            ("user_id", user.appleUserId),
            ("conv_id", upload.convId),
            ("segment_index", String(upload.segmentIndex)),
            ("recorded_at", upload.recordedAt),
            ("duration_ms", String(upload.durationMs)),
            ("source", upload.source),
        ]
        
        for (key, value) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(upload.fileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/mp4\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n".data(using: .utf8)!)
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        
        request.httpBody = body
        
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw UploadError.networkError("Invalid response")
        }
        
        switch httpResponse.statusCode {
        case 200...299:
            return token
        case 401:
            // Still 401 after refresh, auth truly failed
            throw UploadError.authError
        case 400, 403, 404, 422:
            let detail = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw UploadError.clientError(httpResponse.statusCode, detail)
        default:
            throw UploadError.serverError(httpResponse.statusCode)
        }
    }
    
    // MARK: - 错误处理
    
    private func handleUploadError(_ error: UploadError, for upload: PendingUpload) {
        switch error {
        case .clientError(let code, let detail):
            // 不可恢复错误，移除
            LogManager.shared.error(.network, "VaultUploader: client error \(code) for \(upload.deduplicationKey): \(detail)")
            pendingUploads.removeFirst()
            pendingSegments = pendingUploads.count
            savePendingUploads()
            status = .failed(error: "Error \(code)")
            processNextItem()
            
        case .authError:
            // 认证失败，暂停队列
            LogManager.shared.error(.network, "VaultUploader: auth error, pausing queue")
            isProcessingQueue = false
            status = .failed(error: "Authentication failed")
            
        case .networkError, .serverError:
            // 可恢复错误，重试
            var updated = upload
            updated.retryCount += 1
            updated.lastAttemptAt = Date()
            
            if updated.retryCount >= PendingUpload.maxRetries {
                LogManager.shared.error(.network, "VaultUploader: max retries reached for \(upload.deduplicationKey)")
                pendingUploads.removeFirst()
                pendingSegments = pendingUploads.count
                savePendingUploads()
                status = .failed(error: "Max retries exceeded")
                processNextItem()
            } else {
                pendingUploads[0] = updated
                savePendingUploads()
                
                // 指数退避: 1, 2, 4, 8, 16, 32, 64, 128, 256, 512
                let delay = pow(2.0, Double(updated.retryCount - 1))
                LogManager.shared.info(.network, "VaultUploader: retry \(updated.retryCount)/\(PendingUpload.maxRetries) in \(Int(delay))s")
                
                isProcessingQueue = false
                status = .failed(error: "Retrying in \(Int(delay))s")
                
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.processQueue()
                }
            }
        }
    }
    
    // MARK: - 持久化
    
    private func loadPendingUploads() {
        guard FileManager.default.fileExists(atPath: pendingUploadsURL.path) else { return }
        
        do {
            let data = try Data(contentsOf: pendingUploadsURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            pendingUploads = try decoder.decode([PendingUpload].self, from: data)
            pendingSegments = pendingUploads.count
            LogManager.shared.info(.network, "VaultUploader: loaded \(pendingUploads.count) pending uploads")
            
            if !pendingUploads.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                    self?.processQueue()
                }
            }
        } catch {
            LogManager.shared.error(.network, "VaultUploader: failed to load pending uploads: \(error)")
            pendingUploads = []
        }
    }
    
    private func savePendingUploads() {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(pendingUploads)
            try data.write(to: pendingUploadsURL, options: .atomic)
        } catch {
            LogManager.shared.error(.network, "VaultUploader: failed to save pending uploads: \(error)")
        }
    }
}
