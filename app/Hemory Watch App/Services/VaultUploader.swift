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
import WatchKit

class VaultUploader: ObservableObject {
    static let shared = VaultUploader()
    
    // MARK: - Vault 配置（委托给 WatchAuthManager）
    
    private func getVaultURL() async -> String? {
        await WatchAuthManager.shared.resolveVaultURL()
    }

    private func invalidateResolvedURL() {
        Task { await WatchAuthManager.shared.invalidateVaultURL() }
    }
    
    // MARK: - 上传状态
    
    enum UploaderStatus {
        case idle
        case uploading(progress: Double)
        case success
        case failed(error: String)
        case offline
    }
    
    @Published private(set) var status: UploaderStatus = .idle
    @Published private(set) var uploadedSegments: Int = 0
    @Published private(set) var pendingSegments: Int = 0
    
    // MARK: - 上传进度跟踪
    
    @Published private(set) var currentUploadFileName: String? = nil
    @Published private(set) var uploadProgress: Double = 0.0  // 0.0 ~ 1.0
    @Published private(set) var uploadSpeed: Double = 0.0     // bytes/sec
    
    private var uploadStartTime: Date?
    private var uploadedBytes: Int64 = 0
    
    // MARK: - 离线队列
    
    struct PendingUpload: Codable, Equatable {
        let id: UUID
        var userId: String          // 绑定的用户 ID（Apple User ID）
        let convId: String
        let segmentIndex: Int
        let fileName: String
        let recordedAt: String
        let durationMs: Int
        let source: String
        let createdAt: Date
        var retryCount: Int
        var lastAttemptAt: Date?
        
        // Chunked upload state
        var uploadId: String?       // Server-side upload session ID
        var uploadedChunks: Set<Int> = []  // Successfully uploaded chunk indices
        
        // Finalize control: only the last segment of a session triggers /finalize
        var isLastSegment: Bool = true
        
        static let maxRetries = 10
        
        /// 去重 key
        var deduplicationKey: String { "\(convId)_\(segmentIndex)" }
        
        /// Vault base_name: strip "conv_" prefix from convId → YYYYMMDD_HHmmss
        var baseName: String {
            convId.hasPrefix("conv_") ? String(convId.dropFirst(5)) : convId
        }
        
        // 向后兼容：旧版 pending_uploads.json 没有 userId 字段
        enum CodingKeys: String, CodingKey {
            case id, userId, convId, segmentIndex, fileName, recordedAt
            case durationMs, source, createdAt, retryCount, lastAttemptAt
            case uploadId, uploadedChunks, isLastSegment
        }
        
        init(id: UUID, userId: String, convId: String, segmentIndex: Int, fileName: String,
             recordedAt: String, durationMs: Int, source: String, createdAt: Date,
             retryCount: Int, lastAttemptAt: Date?, uploadId: String? = nil, uploadedChunks: Set<Int> = [],
             isLastSegment: Bool = true) {
            self.id = id; self.userId = userId; self.convId = convId
            self.segmentIndex = segmentIndex; self.fileName = fileName
            self.recordedAt = recordedAt; self.durationMs = durationMs
            self.source = source; self.createdAt = createdAt
            self.retryCount = retryCount; self.lastAttemptAt = lastAttemptAt
            self.uploadId = uploadId; self.uploadedChunks = uploadedChunks
            self.isLastSegment = isLastSegment
        }
        
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            convId = try c.decode(String.self, forKey: .convId)
            segmentIndex = try c.decode(Int.self, forKey: .segmentIndex)
            fileName = try c.decode(String.self, forKey: .fileName)
            recordedAt = try c.decode(String.self, forKey: .recordedAt)
            durationMs = try c.decode(Int.self, forKey: .durationMs)
            source = try c.decode(String.self, forKey: .source)
            createdAt = try c.decode(Date.self, forKey: .createdAt)
            retryCount = try c.decode(Int.self, forKey: .retryCount)
            lastAttemptAt = try c.decodeIfPresent(Date.self, forKey: .lastAttemptAt)
            // 旧版缺少 userId，缺省为空字符串，loadPendingUploads 中用当前用户补齐
            userId = try c.decodeIfPresent(String.self, forKey: .userId) ?? ""
            // 新增字段，向后兼容
            uploadId = try c.decodeIfPresent(String.self, forKey: .uploadId)
            uploadedChunks = try c.decodeIfPresent(Set<Int>.self, forKey: .uploadedChunks) ?? []
            isLastSegment = try c.decodeIfPresent(Bool.self, forKey: .isLastSegment) ?? true
        }
    }
    
    @Published private(set) var pendingUploads: [PendingUpload] = []
    private let pendingUploadsURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("pending_uploads.json")
    }()
    private var isProcessingQueue = false
    /// syncUploadStatus 互斥标志，防止并发执行
    private var isSyncing = false
    /// syncUploadStatus 节流：上次成功执行的时间
    private var lastSyncTime: Date?
    /// syncUploadStatus 最小调用间隔（秒）
    private let syncThrottleInterval: TimeInterval = 5.0
    /// 正在上传的 item 去重 key，防止同一文件被并发上传
    private var processingKeys: Set<String> = []
    
    // MARK: - 网络监控（按需启停，无待上传时不运行）
    
    private var networkMonitor: NWPathMonitor?
    private let networkQueue = DispatchQueue(label: "app.hemory.vault.network")
    @Published private(set) var isNetworkAvailable: Bool = false
    @Published private(set) var isWiFi: Bool = false
    /// 一次性蜂窝放行标志（手动上传确认后设为 true，队列清空或切回 Wi-Fi 后重置）
    var allowCellularOnce: Bool = false
    private var isMonitoringNetwork = false
    
    // MARK: - Upload Progress Delegate
    
    private lazy var uploadDelegate = UploadProgressDelegate { [weak self] bytesSent, totalBytes in
        guard let self = self, totalBytes > 0 else { return }
        let progress = Double(bytesSent) / Double(totalBytes)
        let now = Date()
        let speed: Double
        if let start = self.uploadStartTime {
            let elapsed = now.timeIntervalSince(start)
            speed = elapsed > 0 ? Double(bytesSent) / elapsed : 0
        } else {
            speed = 0
        }
        DispatchQueue.main.async {
            self.uploadProgress = progress
            self.uploadSpeed = speed
            self.status = .uploading(progress: progress)
        }
    }
    
    private lazy var uploadSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120
        return URLSession(configuration: config, delegate: uploadDelegate, delegateQueue: nil)
    }()
    
    // MARK: - Init
    
    private init() {
        loadPendingUploads()
        observeAuthTokenRefresh()
    }
    
    deinit {
        stopNetworkMonitoring()
    }
    
    // MARK: - Auth Token 刷新监听
    
    /// 监听 iPhone 推送的新 token，auth 失败后队列恢复上传
    /// 同时检测账号切换，清除不属于当前用户的上传项
    private func observeAuthTokenRefresh() {
        NotificationCenter.default.addObserver(
            forName: .watchAuthTokensSynced,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self = self else { return }
            
            // 检测账号切换：如果新 userId 与队列中的不一致，清除旧用户的上传项
            if let userInfo = notification.userInfo,
               let newUserId = userInfo["userId"] as? String {
                let beforeCount = self.pendingUploads.count
                self.pendingUploads.removeAll { $0.userId != newUserId }
                let removedCount = beforeCount - self.pendingUploads.count
                if removedCount > 0 {
                    LogManager.shared.warning(.network, "VaultUploader: Account changed to \(newUserId.prefix(10))…, cleared \(removedCount) uploads from previous user")
                    self.pendingSegments = self.pendingUploads.count
                    self.savePendingUploads()
                }
            }
            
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
        source: String = "watch",
        isLastSegment: Bool = true
    ) async {
        // 获取当前登录用户 ID
        guard let user = await WatchAuthManager.shared.getCurrentUser() else {
            LogManager.shared.warning(.network, "VaultUploader: Cannot enqueue upload - no logged in user")
            return
        }
        
        let formatter = ISO8601DateFormatter()
        let upload = PendingUpload(
            id: UUID(),
            userId: user.appleUserId,
            convId: convId,
            segmentIndex: segmentIndex,
            fileName: fileName,
            recordedAt: formatter.string(from: recordedAt),
            durationMs: durationMs,
            source: source,
            createdAt: Date(),
            retryCount: 0,
            lastAttemptAt: nil,
            isLastSegment: isLastSegment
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
        
        // 确保后台上传 session 运行（录音中由录音 session 保活，此处兜底）
        startUploadRuntimeSession()
        
        // 立即尝试处理
        processQueue()
    }
    
    /// 查询指定文件是否在待上传队列中
    func isUploadPending(fileName: String) -> Bool {
        pendingUploads.contains { $0.fileName == fileName }
    }
    
    /// 显式 finalize 一个录音会话（中断后用户放弃恢复时调用）
    /// 返回 true 表示服务端确认 finalize 成功（2xx 或 409 已 finalized）
    @discardableResult
    func finalizeSession(baseName: String) async -> Bool {
        guard let token = try? await WatchAuthManager.shared.ensureValidToken(),
              let user = await WatchAuthManager.shared.getCurrentUser(),
              let vaultURL = await getVaultURL() else {
            LogManager.shared.warning(.network, "VaultUploader: finalizeSession skipped — no token/user/vault")
            return false
        }
        
        LogManager.shared.info(.network, "VaultUploader: finalizeSession for \(baseName)...")
        
        do {
            let (data, response) = try await jsonRequest(
                url: "\(vaultURL)/ingest/audio/\(user.appleUserId)/\(baseName)/finalize",
                method: "POST",
                body: [:],
                token: token
            )
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status >= 200 && status < 300 || status == 409 {
                // 409 = already finalized, idempotent
                LogManager.shared.info(.network, "VaultUploader: finalizeSession OK for \(baseName) (HTTP \(status))")
                return true
            } else {
                let body = String(data: data.prefix(200), encoding: .utf8) ?? ""
                LogManager.shared.warning(.network, "VaultUploader: finalizeSession failed for \(baseName): HTTP \(status), \(body)")
                return false
            }
        } catch {
            LogManager.shared.warning(.network, "VaultUploader: finalizeSession error for \(baseName): \(error.localizedDescription)")
            return false
        }
    }
    
    /// 手动重新触发指定文件的上传
    /// 如果文件仍在队列中，重置重试计数；如果已被移出队列（失败），从 Recording 元数据重新入队
    func retryUpload(fileName: String) {
        if let index = pendingUploads.firstIndex(where: { $0.fileName == fileName }) {
            // 仍在队列中，重置重试计数
            pendingUploads[index].retryCount = 0
            pendingUploads[index].lastAttemptAt = nil
            savePendingUploads()
            LogManager.shared.info(.network, "VaultUploader: manual retry (reset) for \(pendingUploads[index].deduplicationKey)")
            
            // 启动网络监控并立即处理队列
            startNetworkMonitoring()
            processQueue()
        } else {
            // 已被移出队列（失败后），从 Recording 元数据重新入队
            guard let recording = RecordingManager.shared.recordings.first(where: { $0.fileName == fileName }) else {
                LogManager.shared.warning(.network, "VaultUploader: retryUpload called but \(fileName) not found in recordings")
                return
            }
            let baseName = recording.baseName
            let convId = "conv_\(baseName)"
            LogManager.shared.info(.network, "VaultUploader: re-enqueuing failed upload for \(fileName)")
            Task {
                await self.enqueueUpload(
                    convId: convId,
                    segmentIndex: recording.segmentIndex,
                    fileName: fileName,
                    recordedAt: recording.createdAt,
                    durationMs: Int(recording.duration) * 1000,
                    isLastSegment: true
                )
            }
        }
    }
    
    // MARK: - Sync Upload Status with Server
    
    /// 与服务端对比上传状态，更新本地录音的 uploadStatus
    /// - 服务端已有的文件标记为 .uploaded
    /// - 服务端没有且本地标记为 .uploaded 的重置为 .pending 并重新入队
    /// - Returns: (synced: 状态变更数, requeued: 重新入队数)
    @discardableResult
    func syncUploadStatus() async -> (synced: Int, requeued: Int) {
        // 互斥：防止并发执行（在 MainActor 上检查和设置，避免竞态）
        let shouldProceed = await MainActor.run { () -> Bool in
            guard !self.isSyncing else {
                LogManager.shared.debug(.network, "VaultUploader: syncUploadStatus skipped — already syncing")
                return false
            }
            
            // 节流：距上次执行不足 5 秒则跳过
            if let lastSync = self.lastSyncTime, Date().timeIntervalSince(lastSync) < self.syncThrottleInterval {
                LogManager.shared.debug(.network, "VaultUploader: syncUploadStatus throttled — last sync \(String(format: "%.1f", Date().timeIntervalSince(lastSync)))s ago")
                return false
            }
            
            self.isSyncing = true
            return true
        }
        
        guard shouldProceed else {
            return (0, 0)
        }
        
        defer {
            Task { @MainActor in
                self.isSyncing = false
            }
        }
        
        LogManager.shared.info(.network, "VaultUploader: syncUploadStatus starting...")
        
        // 获取 JWT token
        guard let _ = try? await WatchAuthManager.shared.ensureValidToken() else {
            LogManager.shared.warning(.network, "VaultUploader: syncUploadStatus skipped — no valid token")
            return (0, 0)
        }
        
        // 获取服务端已上传的 segments 列表
        let serverFileNames: Set<String>
        do {
            serverFileNames = try await fetchServerSegments()
        } catch {
            LogManager.shared.error(.network, "VaultUploader: syncUploadStatus failed to fetch server segments: \(error)")
            return (0, 0)
        }
        
        LogManager.shared.info(.network, "VaultUploader: server has \(serverFileNames.count) segments")
        
        var synced = 0
        var requeued = 0
        var statusUpdates: [(fileName: String, status: UploadStatus)] = []
        var fileNamesToRemoveFromQueue: Set<String> = []
        
        // 获取当前 pending 队列快照（一次性读取）
        let currentPendingFileNames: Set<String> = await MainActor.run {
            Set(self.pendingUploads.map { $0.fileName })
        }
        
        let allLocalRecordings = RecordingManager.shared.recordings
        
        // 只处理当前用户的录音
        let currentUserId = await WatchAuthManager.shared.getCurrentUser()?.appleUserId
        let localRecordings = allLocalRecordings.filter { $0.userId == currentUserId }
        
        // 收集需要重新入队的录音
        struct RequeueItem {
            let convId: String
            let segmentIndex: Int
            let fileName: String
            let recordedAt: Date
            let durationMs: Int
        }
        var requeueItems: [RequeueItem] = []
        
        // 需要补调 finalize 的 baseName 集合（确保服务端 JSON 也更新）
        var baseNamesToFinalize: Set<String> = []
        // 文件在服务端但本地未标记 uploaded 的录音（等 finalize 确认后再标记）
        struct PendingConfirmItem {
            let fileName: String
            let baseName: String
        }
        var pendingConfirmItems: [PendingConfirmItem] = []
        
        for recording in localRecordings {
            let onServer = serverFileNames.contains(recording.fileName)
            
            if onServer && recording.uploadStatus != .uploaded {
                // 先收集，等 finalize 确认后再标记 uploaded
                pendingConfirmItems.append(PendingConfirmItem(fileName: recording.fileName, baseName: recording.baseName))
                baseNamesToFinalize.insert(recording.baseName)
                LogManager.shared.info(.network, "VaultUploader: sync → \(recording.fileName) on server, pending finalize confirmation")
                
            } else if !onServer && recording.uploadStatus == .uploaded {
                // re-enqueue 前检查文件是否存在且非空
                let fileURL = StorageManager.shared.recordingURL(for: recording.fileName)
                let fileAttrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
                let fileSize = fileAttrs?[.size] as? Int64 ?? 0
                guard FileManager.default.fileExists(atPath: fileURL.path), fileSize > 0 else {
                    LogManager.shared.info(.network, "VaultUploader: skipping re-enqueue for missing/empty file: \(recording.fileName)")
                    continue
                }
                statusUpdates.append((fileName: recording.fileName, status: .pending))
                requeueItems.append(RequeueItem(
                    convId: "conv_\(recording.baseName)",
                    segmentIndex: recording.segmentIndex,
                    fileName: recording.fileName,
                    recordedAt: recording.createdAt,
                    durationMs: Int(recording.duration) * 1000
                ))
                requeued += 1
                LogManager.shared.info(.network, "VaultUploader: sync → \(recording.fileName) re-enqueued (missing on server)")
                
            } else if !onServer && (recording.uploadStatus == .failed || recording.uploadStatus == .pending) {
                if !currentPendingFileNames.contains(recording.fileName) {
                    // re-enqueue 前检查文件是否存在且非空
                    let fileURL = StorageManager.shared.recordingURL(for: recording.fileName)
                    let fileAttrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
                    let fileSize = fileAttrs?[.size] as? Int64 ?? 0
                    guard FileManager.default.fileExists(atPath: fileURL.path), fileSize > 0 else {
                        LogManager.shared.info(.network, "VaultUploader: skipping re-enqueue for missing/empty file: \(recording.fileName)")
                        continue
                    }
                    statusUpdates.append((fileName: recording.fileName, status: .pending))
                    requeueItems.append(RequeueItem(
                        convId: "conv_\(recording.baseName)",
                        segmentIndex: recording.segmentIndex,
                        fileName: recording.fileName,
                        recordedAt: recording.createdAt,
                        durationMs: Int(recording.duration) * 1000
                    ))
                    requeued += 1
                    LogManager.shared.info(.network, "VaultUploader: sync → \(recording.fileName) re-enqueued (not in queue)")
                }
            }
        }
        
        // 先补调 finalize：确保服务端 JSON 从 uploading → pending
        // 只有 finalize 成功的 baseName 才标记对应录音为 uploaded
        var finalizedBaseNames: Set<String> = []
        for baseName in baseNamesToFinalize {
            let success = await finalizeSession(baseName: baseName)
            if success {
                finalizedBaseNames.insert(baseName)
            }
        }
        
        // 根据 finalize 结果，标记录音状态
        for item in pendingConfirmItems {
            if finalizedBaseNames.contains(item.baseName) {
                statusUpdates.append((fileName: item.fileName, status: .uploaded))
                fileNamesToRemoveFromQueue.insert(item.fileName)
                synced += 1
                LogManager.shared.info(.network, "VaultUploader: sync → \(item.fileName) finalize confirmed, marked uploaded")
            } else {
                LogManager.shared.warning(.network, "VaultUploader: sync → \(item.fileName) finalize failed, NOT marking uploaded")
            }
        }
        
        // 批量更新录音状态（一次保存）
        if !statusUpdates.isEmpty {
            RecordingManager.shared.batchUpdateUploadStatus(statusUpdates)
        }
        
        // 批量清理 pending 队列
        if !fileNamesToRemoveFromQueue.isEmpty {
            await MainActor.run {
                self.pendingUploads.removeAll { fileNamesToRemoveFromQueue.contains($0.fileName) }
                self.pendingSegments = self.pendingUploads.count
                self.savePendingUploads()
            }
        }
        
        // 批量入队（re-enqueue 时 isLastSegment=true，会话已结束需要 finalize）
        for item in requeueItems {
            await self.enqueueUpload(
                convId: item.convId,
                segmentIndex: item.segmentIndex,
                fileName: item.fileName,
                recordedAt: item.recordedAt,
                durationMs: item.durationMs,
                isLastSegment: true
            )
        }
        
        LogManager.shared.info(.network, "VaultUploader: syncUploadStatus done — synced=\(synced), requeued=\(requeued), finalized=\(finalizedBaseNames.count)/\(baseNamesToFinalize.count)")
        await MainActor.run {
            self.lastSyncTime = Date()
        }
        return (synced, requeued)
    }
    
    /// 从服务端获取已上传的 audio segment 文件名列表
    private func fetchServerSegments() async throws -> Set<String> {
        let token = try await WatchAuthManager.shared.ensureValidToken()
        guard let vaultURL = await getVaultURL() else {
            LogManager.shared.warning(.network, "VaultUploader: fetchServerSegments skipped — vault offline (bound user)")
            throw UploadError.networkError("Vault offline")
        }
        
        let urlString = "\(vaultURL)/ingest/audio/segments"
        var request = URLRequest(url: URL(string: urlString)!)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 30
        
        print("🌐 [NET-REQ] [\(urlRouteTag(urlString))] GET \(urlString)")
        LogManager.shared.debug(.network, "VaultUploader: fetchServerSegments GET \(urlString)")
        
        let (data, response) = try await URLSession.shared.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        
        LogManager.shared.debug(.network, "VaultUploader: fetchServerSegments → HTTP \(statusCode), \(data.count) bytes")
        
        if statusCode == 401 {
            LogManager.shared.warning(.network, "VaultUploader: fetchServerSegments 401, refreshing token and retrying...")
            // Retry with refreshed token
            let newToken = try await WatchAuthManager.shared.ensureValidToken(forceRefresh: true)
            var retryRequest = request
            retryRequest.setValue("Bearer \(newToken)", forHTTPHeaderField: "Authorization")
            let (retryData, retryResponse) = try await URLSession.shared.data(for: retryRequest)
            let retryStatus = (retryResponse as? HTTPURLResponse)?.statusCode ?? 0
            LogManager.shared.debug(.network, "VaultUploader: fetchServerSegments retry → HTTP \(retryStatus), \(retryData.count) bytes")
            guard retryStatus >= 200 && retryStatus < 300 else {
                LogManager.shared.error(.network, "VaultUploader: fetchServerSegments retry failed HTTP \(retryStatus)")
                throw UploadError.authError
            }
            let result = parseSegmentsResponse(retryData)
            LogManager.shared.info(.network, "VaultUploader: fetchServerSegments parsed \(result.count) segments (after retry)")
            return result
        }
        
        guard statusCode >= 200 && statusCode < 300 else {
            let body = String(data: data.prefix(500), encoding: .utf8) ?? "(non-utf8)"
            LogManager.shared.error(.network, "VaultUploader: fetchServerSegments failed HTTP \(statusCode), body: \(body)")
            throw UploadError.networkError("Server returned \(statusCode)")
        }
        
        let result = parseSegmentsResponse(data)
        LogManager.shared.info(.network, "VaultUploader: fetchServerSegments parsed \(result.count) segments")
        return result
    }
    
    /// 解析服务端返回的 segments JSON
    private func parseSegmentsResponse(_ data: Data) -> Set<String> {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let segments = json["segments"] as? [[String: Any]] else {
            let preview = String(data: data.prefix(200), encoding: .utf8) ?? "(non-utf8, \(data.count) bytes)"
            LogManager.shared.warning(.network, "VaultUploader: parseSegmentsResponse failed to parse JSON, preview: \(preview)")
            return []
        }
        var fileNames = Set<String>()
        for segment in segments {
            if let fileName = segment["file_name"] as? String {
                fileNames.insert(fileName)
            }
        }
        return fileNames
    }
    
    // MARK: - 网络监控
    
    private func startNetworkMonitoring() {
        guard !isMonitoringNetwork else { return }
        isMonitoringNetwork = true
        
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            // 诊断日志：记录原始网络路径属性
            let interfaces = path.availableInterfaces.map { "\($0.type)" }.joined(separator: ", ")
            let usesWifi = path.usesInterfaceType(.wifi)
            let usesCellular = path.usesInterfaceType(.cellular)
            let usesOther = path.usesInterfaceType(.other)
            LogManager.shared.info(.network, "VaultUploader: [NET-DIAG] status=\(path.status), isExpensive=\(path.isExpensive), isConstrained=\(path.isConstrained), usesWifi=\(usesWifi), usesCellular=\(usesCellular), usesOther=\(usesOther), interfaces=[\(interfaces)]")
            
            DispatchQueue.main.async {
                guard let self = self else { return }
                let wasAvailable = self.isNetworkAvailable
                let wasWiFi = self.isWiFi
                let nowAvailable = path.status == .satisfied
                let nowWiFi = !path.isExpensive
                
                self.isNetworkAvailable = nowAvailable
                self.isWiFi = nowWiFi
                
                // 切回非计费网络时重置一次性蜂窝放行标志 + 重置 vault URL 缓存
                if !wasWiFi && nowWiFi {
                    self.allowCellularOnce = false
                    Task { await WatchAuthManager.shared.resetVaultResolution() }
                }
                
                if !wasAvailable && nowAvailable {
                    LogManager.shared.info(.network, "VaultUploader: network restored (wifi=\(nowWiFi)), resetting suspended uploads...")
                    Task { await WatchAuthManager.shared.resetVaultResolution() }
                    
                    // 网络恢复时重置已暂停项的重试计数
                    var resetCount = 0
                    for i in 0..<self.pendingUploads.count {
                        if self.pendingUploads[i].retryCount >= PendingUpload.maxRetries {
                            self.pendingUploads[i].retryCount = 0
                            self.pendingUploads[i].lastAttemptAt = nil
                            resetCount += 1
                        }
                    }
                    if resetCount > 0 {
                        self.savePendingUploads()
                        LogManager.shared.info(.network, "VaultUploader: Network restored, reset retry count for \(resetCount) suspended uploads")
                    }
                    
                    // Wi-Fi Only 模式下，蜂窝网络不自动触发队列
                    let wifiOnly = UserDefaults.standard.bool(forKey: "wifiOnlyUpload")
                    if wifiOnly && !nowWiFi && !self.allowCellularOnce {
                        LogManager.shared.info(.network, "VaultUploader: network restored but cellular only — Wi-Fi Only mode, skipping auto-upload")
                    } else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                            self.processQueue()
                        }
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
    
    /// 强制重试整个队列（清理无效项、去重、重置重试计数）
    func forceRetryAll() {
        // 如果正在处理队列，不强制中断，避免破坏正在上传的任务
        guard !isProcessingQueue else {
            LogManager.shared.info(.network, "VaultUploader: forceRetryAll skipped — queue already processing")
            return
        }
        
        let beforeCount = pendingUploads.count
        
        // 1. 清理：移除文件已不存在的上传项
        let storage = StorageManager.shared
        pendingUploads.removeAll { upload in
            let exists = FileManager.default.fileExists(atPath: storage.recordingURL(for: upload.fileName).path)
            if !exists {
                LogManager.shared.info(.network, "VaultUploader: purged missing file: \(upload.fileName)")
            }
            return !exists
        }
        
        // 2. 去重：按 deduplicationKey 只保留最新的一条
        var seen = [String: Int]()  // key -> index in result
        var deduped = [PendingUpload]()
        for upload in pendingUploads {
            let key = upload.deduplicationKey
            if let existingIdx = seen[key] {
                // 保留较新的（createdAt 更大的）
                if upload.createdAt > deduped[existingIdx].createdAt {
                    deduped[existingIdx] = upload
                }
                LogManager.shared.info(.network, "VaultUploader: deduped \(key)")
            } else {
                seen[key] = deduped.count
                deduped.append(upload)
            }
        }
        pendingUploads = deduped
        
        // 3. 重置所有重试计数和分块上传状态
        for i in 0..<pendingUploads.count {
            pendingUploads[i].retryCount = 0
            pendingUploads[i].lastAttemptAt = nil
            pendingUploads[i].uploadId = nil
            pendingUploads[i].uploadedChunks = []
        }
        
        pendingSegments = pendingUploads.count
        savePendingUploads()
        
        let removedCount = beforeCount - pendingUploads.count
        LogManager.shared.info(.network, "VaultUploader: force retry all — \(pendingUploads.count) items (purged \(removedCount) invalid/duplicate)")
        
        // 确保网络监控运行
        if !isMonitoringNetwork {
            startNetworkMonitoring()
        }
        
        // 强制设为网络可用，绕过 NWPathMonitor 的异步延迟
        isNetworkAvailable = true
        
        // 立即处理队列
        processQueue()
    }
    
    private func processQueue() {
        guard !isProcessingQueue else {
            LogManager.shared.info(.network, "VaultUploader: processQueue skipped — already processing")
            return
        }
        guard isNetworkAvailable else {
            LogManager.shared.info(.network, "VaultUploader: processQueue skipped — network unavailable")
            DispatchQueue.main.async { self.status = .offline }
            return
        }
        // Wi-Fi Only 模式：蜂窝网络下跳过自动上传（除非一次性放行）
        let wifiOnly = UserDefaults.standard.bool(forKey: "wifiOnlyUpload")
        if wifiOnly && !isWiFi && !allowCellularOnce {
            LogManager.shared.info(.network, "VaultUploader: processQueue skipped — cellular network (Wi-Fi only mode)")
            return
        }
        // 立即加锁，防止异步间隙内被并发重入
        isProcessingQueue = true
        // 绑定状态未确认时暂停上传，防止数据误发到默认 Vault
        // isBound == true → 允许上传（到绑定的 Vault）
        // isBound == false → 暂停（未绑定，无目标 Vault）
        // isBound == nil → 暂停（状态未知，等待同步确认）
        let bound = Task { await WatchAuthManager.shared.isBound }
        Task {
            let isBound = await bound.value
            guard isBound == true else {
                LogManager.shared.info(.network, "VaultUploader: processQueue skipped — vault bound=\(String(describing: isBound))")
                await MainActor.run { self.isProcessingQueue = false }
                return
            }
            await MainActor.run { self.continueProcessQueue() }
        }
    }
    
    private func continueProcessQueue() {
        guard !pendingUploads.isEmpty else {
            LogManager.shared.info(.network, "VaultUploader: processQueue skipped — queue empty")
            isProcessingQueue = false
            return
        }
        
        LogManager.shared.info(.network, "VaultUploader: processQueue starting (\(pendingUploads.count) items)")
        processNextItem()
    }
    
    private func processNextItem() {
        // 批量清理无效项（文件不存在、为空），跳过正在上传的项（不移除），避免逐个触发 UI 刷新
        var indicesToRemove: [Int] = []
        var failedFileNames: [String] = []
        let storage = StorageManager.shared
        let fm = FileManager.default
        var candidate: PendingUpload? = nil
        
        for (index, upload) in pendingUploads.enumerated() {
            let fileURL = storage.recordingURL(for: upload.fileName)
            let key = upload.deduplicationKey
            
            // 正在被其他流程上传 — 跳过但保留在队列中，失败后仍可重试
            if processingKeys.contains(key) {
                LogManager.shared.warning(.network, "VaultUploader: item already processing: \(key), skipping to next")
                continue
            }
            
            // 文件不存在
            guard fm.fileExists(atPath: fileURL.path) else {
                LogManager.shared.warning(.network, "VaultUploader: file not found, removing from queue: \(upload.fileName)")
                indicesToRemove.append(index)
                continue
            }
            
            // 文件为空
            let attrs = try? fm.attributesOfItem(atPath: fileURL.path)
            let size = attrs?[.size] as? Int64 ?? 0
            guard size > 0 else {
                LogManager.shared.error(.network, "VaultUploader: file empty or unreadable: \(upload.fileName), path=\(fileURL.path)")
                failedFileNames.append(upload.fileName)
                indicesToRemove.append(index)
                continue
            }
            
            // 找到有效项
            candidate = upload
            break
        }
        
        // 逆序移除无效项，保持索引稳定
        for index in indicesToRemove.reversed() {
            pendingUploads.remove(at: index)
        }
        
        // 批量保存 + 批量更新状态（一次性触发 UI 刷新）
        if !indicesToRemove.isEmpty {
            pendingSegments = pendingUploads.count
            savePendingUploads()
            if !failedFileNames.isEmpty {
                RecordingManager.shared.batchUpdateUploadStatus(failedFileNames.map { ($0, UploadStatus.failed) })
            }
            LogManager.shared.info(.network, "VaultUploader: batch purged \(indicesToRemove.count) invalid items (\(failedFileNames.count) marked failed)")
        }
        
        guard let upload = candidate else {
            // 队列已空，确保在主线程更新 @Published 属性，避免后台线程触发 UI 刷新崩溃
            let finish = {
                self.isProcessingQueue = false
                self.currentUploadFileName = nil
                self.uploadProgress = 0
                self.uploadSpeed = 0
                self.uploadedSegments = 0
                self.allowCellularOnce = false
                self.status = .idle
                self.stopNetworkMonitoring()
                self.stopUploadRuntimeSession()
            }
            if Thread.isMainThread {
                finish()
            } else {
                DispatchQueue.main.async(execute: finish)
            }
            return
        }
        
        LogManager.shared.info(.network, "VaultUploader: processNextItem — \(upload.fileName) (key=\(upload.deduplicationKey))")
        
        // 验证上传项的用户与当前登录用户一致
        Task {
            guard let currentUser = await WatchAuthManager.shared.getCurrentUser() else {
                await MainActor.run {
                    LogManager.shared.warning(.network, "VaultUploader: No logged in user, pausing queue")
                    self.isProcessingQueue = false
                    self.status = .failed(error: "Not logged in")
                }
                return
            }
            
            LogManager.shared.info(.network, "VaultUploader: current user=\(currentUser.appleUserId.prefix(10))…, upload user=\(upload.userId.prefix(10))…")
            
            if currentUser.appleUserId != upload.userId {
                await MainActor.run {
                    LogManager.shared.warning(.network, "VaultUploader: User mismatch, removing: \(upload.fileName)")
                    if let index = self.pendingUploads.firstIndex(where: { $0.deduplicationKey == upload.deduplicationKey }) {
                        self.pendingUploads.remove(at: index)
                    }
                    self.pendingSegments = self.pendingUploads.count
                    self.savePendingUploads()
                    self.processNextItem()
                }
                return
            }
            
            await MainActor.run {
                self.doProcessItem(upload)
            }
        }
    }
    
    private func doProcessItem(_ upload: PendingUpload) {
        let key = upload.deduplicationKey
        let storage = StorageManager.shared
        let fileURL = storage.recordingURL(for: upload.fileName)
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.size] as? Int64 ?? 0
        
        // 注册 processingKey
        processingKeys.insert(key)
        
        LogManager.shared.info(.network, "VaultUploader: doProcessItem \(upload.fileName), fileSize=\(fileSize) bytes (\(String(format: "%.2f", Double(fileSize) / 1024.0)) KB)")
        
        DispatchQueue.main.async {
            self.currentUploadFileName = upload.fileName
            self.uploadProgress = 0
            self.uploadSpeed = 0
            self.uploadStartTime = Date()
            self.uploadedBytes = 0
            self.status = .uploading(progress: 0)
        }
        
        Task {
            do {
                let result = try await uploadToVault(upload: upload, fileURL: fileURL)
                
                await MainActor.run {
                    self.processingKeys.remove(key)
                    // 按 key 移除，而非 removeFirst()，避免并发下移除错误项
                    if let index = self.pendingUploads.firstIndex(where: { $0.deduplicationKey == key }) {
                        self.pendingUploads.remove(at: index)
                    }
                    self.uploadedSegments += 1
                    self.pendingSegments = self.pendingUploads.count
                    self.savePendingUploads()
                    self.currentUploadFileName = nil
                    self.uploadProgress = 0
                    self.uploadSpeed = 0
                    self.status = .success
                    LogManager.shared.info(.network, "VaultUploader: uploaded \(upload.deduplicationKey)")
                    
                    // 只有服务端确认后才标记为已上传
                    switch result {
                    case .confirmed:
                        RecordingManager.shared.updateUploadStatus(fileName: upload.fileName, status: .uploaded)
                        LogManager.shared.info(.network, "VaultUploader: ✅ server confirmed complete+finalize, marked \(upload.fileName) as uploaded")
                    case .chunkOnly:
                        // 中间 segment：complete 成功但未 finalize，文件已在服务端，标记为 uploaded
                        RecordingManager.shared.updateUploadStatus(fileName: upload.fileName, status: .uploaded)
                        LogManager.shared.info(.network, "VaultUploader: ✅ chunk complete (intermediate segment), marked \(upload.fileName) as uploaded")
                    }
                    
                    // 继续处理下一个
                    self.processNextItem()
                }
                
            } catch let error as UploadError {
                await MainActor.run {
                    self.processingKeys.remove(key)
                    self.handleUploadError(error, for: upload)
                }
            } catch {
                await MainActor.run {
                    self.processingKeys.remove(key)
                    self.handleUploadError(.networkError(error.localizedDescription), for: upload)
                }
            }
        }
    }
    
    // MARK: - HTTP 上传
    
    private enum UploadError: Error {
        case networkError(String)
        case authError
        case sessionValidationUnavailable  // 503 - validation service down, retry
        case clientError(Int, String)      // 400, 403, 404, 422
        case serverError(Int)              // 5xx (except 503 session validation)
    }
    
    /// 上传结果：服务端确认的状态
    enum UploadResult {
        case confirmed   // 服务端确认 complete + finalize 均成功
        case chunkOnly   // 仅 complete 成功（中间 segment，未 finalize）
    }
    
    @discardableResult
    private func uploadToVault(upload: PendingUpload, fileURL: URL) async throws -> UploadResult {
        // 获取 JWT token
        LogManager.shared.info(.network, "VaultUploader: [1/5] Getting JWT token for \(upload.fileName)...")
        var token: String
        do {
            token = try await WatchAuthManager.shared.ensureValidToken()
            LogManager.shared.info(.network, "VaultUploader: [1/5] JWT token OK (len=\(token.count))")
        } catch {
            LogManager.shared.error(.network, "VaultUploader: [1/5] JWT token FAILED: \(error.localizedDescription)")
            throw UploadError.authError
        }
        
        // 验证当前登录用户与上传项绑定的用户一致
        LogManager.shared.info(.network, "VaultUploader: [2/5] Verifying user for \(upload.fileName)...")
        guard let currentUser = await WatchAuthManager.shared.getCurrentUser() else {
            LogManager.shared.error(.network, "VaultUploader: [2/5] No current user")
            throw UploadError.authError
        }
        
        if currentUser.appleUserId != upload.userId {
            LogManager.shared.error(.network, "VaultUploader: [2/5] User mismatch: current=\(currentUser.appleUserId.prefix(10))…, upload=\(upload.userId.prefix(10))…")
            throw UploadError.authError
        }
        LogManager.shared.info(.network, "VaultUploader: [2/5] User verified: \(currentUser.appleUserId.prefix(10))…")
        
        let user = currentUser
        
        // 获取 vault URL（nil = 已绑定但 Vault 离线，暂停上传）
        guard let vaultURL = await getVaultURL() else {
            LogManager.shared.warning(.network, "VaultUploader: upload skipped — vault offline (bound user)")
            throw UploadError.networkError("Vault offline for bound user")
        }
        
        // Get file size and compute CRC32 without loading entire file into memory
        LogManager.shared.debug(.network, "VaultUploader: [3/5] Reading file \(upload.fileName) from \(fileURL.path)")
        
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        guard let fileSize = fileAttrs[.size] as? Int64 else {
            throw UploadError.networkError("Cannot get file size")
        }
        
        // Compute CRC32 using file handle (streaming, no full load) - 读取失败会抛出错误
        let fileCRC32 = try CRC32.calculate(at: fileURL)
        let fileCRC32Hex = String(format: "%08x", fileCRC32)
        
        // watchOS 内存有限（~30MB），统一 512KB 分片（multipart 组装会额外复制一份）
        let isLAN = await WatchAuthManager.shared.isResolvedLAN
        let chunkSize = 512 * 1024
        let totalChunks = (Int(fileSize) + chunkSize - 1) / chunkSize
        
        LogManager.shared.info(.network, "VaultUploader: [3/5] Chunked upload: \(upload.fileName), \(fileSize) bytes (\(String(format: "%.2f", Double(fileSize) / 1024.0)) KB), \(totalChunks) chunks (chunkSize=\(chunkSize / 1024)KB, \(isLAN ? "LAN" : "WAN")), crc32=\(fileCRC32Hex)")
        
        // Step 1: Init chunked upload (or resume existing session)
        var uploadId = upload.uploadId
        var uploadedChunks = upload.uploadedChunks
        
        if uploadId == nil {
            LogManager.shared.info(.network, "VaultUploader: [3/5] Initializing new upload session for \(upload.fileName)...")
            // New upload session
            let initBody: [String: Any] = [
                "user_id": user.appleUserId,
                "base_name": upload.baseName,
                "segment_index": upload.segmentIndex,
                "recorded_at": upload.recordedAt,
                "duration_ms": upload.durationMs,
                "source": upload.source,
                "total_size": Int(fileSize),
                "file_crc32": fileCRC32Hex,
            ]
            
            let (initData, initResponse) = try await jsonRequest(
                url: "\(vaultURL)/ingest/audio/init",
                method: "POST",
                body: initBody,
                token: token
            )
            
            let initStatus = (initResponse as? HTTPURLResponse)?.statusCode ?? 0
            LogManager.shared.debug(.network, "VaultUploader: [3/5] Init response: HTTP \(initStatus), \(initData.count) bytes")
            
            if initStatus == 401 {
                LogManager.shared.warning(.network, "VaultUploader: [3/5] Init 401, refreshing token and retrying...")
                // Try token refresh
                token = try await WatchAuthManager.shared.ensureValidToken(forceRefresh: true)
                let (retryData, retryResponse) = try await jsonRequest(
                    url: "\(vaultURL)/ingest/audio/init",
                    method: "POST",
                    body: initBody,
                    token: token
                )
                let retryStatus = (retryResponse as? HTTPURLResponse)?.statusCode ?? 0
                LogManager.shared.debug(.network, "VaultUploader: [3/5] Init retry response: HTTP \(retryStatus), \(retryData.count) bytes")
                guard retryStatus >= 200 && retryStatus < 300 else {
                    LogManager.shared.error(.network, "VaultUploader: [3/5] Init retry failed HTTP \(retryStatus)")
                    throw UploadError.authError
                }
                guard let parsed = try? JSONSerialization.jsonObject(with: retryData) as? [String: Any],
                      let uid = parsed["upload_id"] as? String else {
                    LogManager.shared.error(.network, "VaultUploader: [3/5] Init retry response missing upload_id")
                    throw UploadError.networkError("Invalid init response")
                }
                uploadId = uid
            } else {
                try handleHTTPStatus(initStatus, data: initData)
                guard let parsed = try? JSONSerialization.jsonObject(with: initData) as? [String: Any],
                      let uid = parsed["upload_id"] as? String else {
                    LogManager.shared.error(.network, "VaultUploader: [3/5] Init response missing upload_id")
                    throw UploadError.networkError("Invalid init response")
                }
                uploadId = uid
            }
            
            uploadedChunks = []
            
            // Persist upload_id immediately
            await MainActor.run {
                if let index = self.pendingUploads.firstIndex(where: { $0.deduplicationKey == upload.deduplicationKey }) {
                    self.pendingUploads[index].uploadId = uploadId
                    self.pendingUploads[index].uploadedChunks = []
                    self.savePendingUploads()
                }
            }
            
            LogManager.shared.info(.network, "VaultUploader: [3/5] Upload session created: \(uploadId!)")
        } else {
            LogManager.shared.info(.network, "VaultUploader: [3/5] Resuming upload session: \(uploadId!), \(uploadedChunks.count)/\(totalChunks) chunks done")
        }
        
        guard let activeUploadId = uploadId else {
            LogManager.shared.error(.network, "VaultUploader: [3/5] Failed to get upload_id")
            throw UploadError.networkError("Failed to get upload_id")
        }
        
        // Step 2: Upload chunks (skip already uploaded ones)
        LogManager.shared.info(.network, "VaultUploader: [4/5] Uploading chunks for \(upload.fileName)...")
        
        // Open file handle for streaming read
        guard let fileHandle = try? FileHandle(forReadingFrom: fileURL) else {
            throw UploadError.networkError("Cannot open file for reading")
        }
        defer { try? fileHandle.close() }
        
        var uploadedChunkCount = 0
        for chunkIndex in 0..<totalChunks {
            if uploadedChunks.contains(chunkIndex) {
                continue
            }
            
            // Build multipart body synchronously inside autoreleasepool to cap peak memory
            let (body, boundary): (Data, String) = try autoreleasepool {
                let start = Int64(chunkIndex * chunkSize)
                let end = min(start + Int64(chunkSize), fileSize)
                let chunkLength = Int(end - start)
                
                try fileHandle.seek(toOffset: UInt64(start))
                guard let chunkData = try fileHandle.read(upToCount: chunkLength) else {
                    throw UploadError.networkError("Failed to read chunk \(chunkIndex)")
                }
                
                let chunkCRC32 = CRC32.calculate(data: chunkData)
                let chunkCRC32Hex = String(format: "%08x", chunkCRC32)
                
                LogManager.shared.debug(.network, "VaultUploader: [4/5] Uploading chunk \(chunkIndex + 1)/\(totalChunks), size=\(chunkData.count) bytes, crc32=\(chunkCRC32Hex)")
                
                let bnd = UUID().uuidString
                var buf = Data()
                
                let fields: [(String, String)] = [
                    ("upload_id", activeUploadId),
                    ("chunk_index", String(chunkIndex)),
                    ("chunk_crc32", chunkCRC32Hex),
                ]
                
                for (key, value) in fields {
                    buf.append("--\(bnd)\r\n".data(using: .utf8)!)
                    buf.append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".data(using: .utf8)!)
                    buf.append("\(value)\r\n".data(using: .utf8)!)
                }
                
                buf.append("--\(bnd)\r\n".data(using: .utf8)!)
                buf.append("Content-Disposition: form-data; name=\"chunk\"; filename=\"chunk_\(chunkIndex)\"\r\n".data(using: .utf8)!)
                buf.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
                buf.append(chunkData)
                buf.append("\r\n".data(using: .utf8)!)
                buf.append("--\(bnd)--\r\n".data(using: .utf8)!)
                
                return (buf, bnd)
            }
            
            // Async upload outside autoreleasepool
            let urlString = "\(vaultURL)/ingest/audio/chunk"
            var request = URLRequest(url: URL(string: urlString)!)
            request.httpMethod = "PUT"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            request.timeoutInterval = 60
            
            print("🌐 [NET-REQ] [\(self.urlRouteTag(urlString))] PUT \(urlString) chunk \(chunkIndex + 1)/\(totalChunks) (\(body.count) bytes)")
            LogManager.shared.debug(.network, "VaultUploader: [4/5] PUT \(urlString), chunk \(chunkIndex + 1)/\(totalChunks), body=\(body.count) bytes")
            
            let (respData, response) = try await uploadSession.upload(for: request, from: body)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            
            LogManager.shared.debug(.network, "VaultUploader: [4/5] Chunk \(chunkIndex + 1)/\(totalChunks) response: HTTP \(status), \(respData.count) bytes")
            
            if status == 401 {
                LogManager.shared.warning(.network, "VaultUploader: [4/5] Chunk upload 401, refreshing token and retrying...")
                token = try await WatchAuthManager.shared.ensureValidToken(forceRefresh: true)
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                let (retryData, retryResp) = try await uploadSession.upload(for: request, from: body)
                let retryStatus = (retryResp as? HTTPURLResponse)?.statusCode ?? 0
                LogManager.shared.debug(.network, "VaultUploader: [4/5] Chunk retry response: HTTP \(retryStatus), \(retryData.count) bytes")
                if retryStatus == 401 {
                    LogManager.shared.error(.network, "VaultUploader: [4/5] Chunk retry still 401")
                    throw UploadError.authError
                }
                try handleHTTPStatus(retryStatus, data: retryData)
            } else {
                try handleHTTPStatus(status, data: respData)
            }
            
            uploadedChunks.insert(chunkIndex)
            uploadedChunkCount += 1
            
            // 减少 MainActor 切换频率：每 5 个 chunk 或最后一个 chunk 才更新 UI
            let isLastChunk = uploadedChunks.count == totalChunks
            if uploadedChunkCount % 5 == 0 || isLastChunk {
                await MainActor.run {
                    if let index = self.pendingUploads.firstIndex(where: { $0.deduplicationKey == upload.deduplicationKey }) {
                        self.pendingUploads[index].uploadedChunks = uploadedChunks
                        if uploadedChunkCount % 5 == 0 || isLastChunk {
                            self.savePendingUploads()
                        }
                    }
                    let progress = Double(uploadedChunks.count) / Double(totalChunks)
                    self.uploadProgress = progress
                    self.status = .uploading(progress: progress)
                    if let start = self.uploadStartTime {
                        let elapsed = Date().timeIntervalSince(start)
                        let bytesUploaded = uploadedChunks.count * chunkSize
                        self.uploadSpeed = elapsed > 0 ? Double(bytesUploaded) / elapsed : 0
                    }
                }
            }
            
            LogManager.shared.debug(.network, "VaultUploader: [4/5] Chunk \(chunkIndex + 1)/\(totalChunks) uploaded successfully")
        }
        
        // fileHandle closed by defer
        
        LogManager.shared.info(.network, "VaultUploader: [4/5] All chunks uploaded: \(uploadedChunkCount) new, \(uploadedChunks.count) total")
        
        // Step 3: Complete upload
        LogManager.shared.info(.network, "VaultUploader: [5/5] Completing chunked upload for \(upload.fileName)...")
        
        let completeBody: [String: Any] = [
            "upload_id": activeUploadId,
            "file_crc32": fileCRC32Hex,
        ]
        
        let (completeData, completeResponse) = try await jsonRequest(
            url: "\(vaultURL)/ingest/audio/complete",
            method: "POST",
            body: completeBody,
            token: token
        )
        
        let completeStatus = (completeResponse as? HTTPURLResponse)?.statusCode ?? 0
        LogManager.shared.debug(.network, "VaultUploader: [5/5] Complete response: HTTP \(completeStatus), \(completeData.count) bytes")
        
        var completeResponseData = completeData
        if completeStatus == 401 {
            LogManager.shared.warning(.network, "VaultUploader: [5/5] Complete 401, refreshing token and retrying...")
            token = try await WatchAuthManager.shared.ensureValidToken(forceRefresh: true)
            let (retryData, retryResp) = try await jsonRequest(
                url: "\(vaultURL)/ingest/audio/complete",
                method: "POST",
                body: completeBody,
                token: token
            )
            let retryStatus = (retryResp as? HTTPURLResponse)?.statusCode ?? 0
            LogManager.shared.debug(.network, "VaultUploader: [5/5] Complete retry response: HTTP \(retryStatus), \(retryData.count) bytes")
            if retryStatus == 401 {
                LogManager.shared.error(.network, "VaultUploader: [5/5] Complete retry still 401")
                throw UploadError.authError
            }
            try handleHTTPStatus(retryStatus, data: retryData)
            completeResponseData = retryData
        } else {
            try handleHTTPStatus(completeStatus, data: completeData)
        }
        
        // 解析 /complete 响应，验证服务端确认状态
        if let completeJSON = try? JSONSerialization.jsonObject(with: completeResponseData) as? [String: Any],
           let serverStatus = completeJSON["status"] as? String {
            guard serverStatus == "completed" else {
                LogManager.shared.error(.network, "VaultUploader: [5/5] Server returned unexpected status: \(serverStatus)")
                throw UploadError.networkError("Server complete status: \(serverStatus), expected 'completed'")
            }
            LogManager.shared.info(.network, "VaultUploader: [5/5] Server confirmed status=completed ✅")
        } else {
            LogManager.shared.warning(.network, "VaultUploader: [5/5] Could not parse complete response, treating as success")
        }
        
        LogManager.shared.info(.network, "VaultUploader: [5/5] Chunked upload SUCCESS ✅ (\(totalChunks) chunks, \(fileSize) bytes, crc32=\(fileCRC32Hex))")
        
        // Step 4: Finalize — only for the last segment of a session
        // 中间 segment 上传完成只更新自己的 status，不触发 finalize
        guard upload.isLastSegment else {
            LogManager.shared.info(.network, "VaultUploader: [6/6] Skipping finalize (intermediate segment, isLastSegment=false)")
            return .chunkOnly
        }
        
        LogManager.shared.info(.network, "VaultUploader: [6/6] Finalizing upload for \(upload.fileName) (last segment)...")
        
        let (finalizeData, finalizeResponse) = try await jsonRequest(
            url: "\(vaultURL)/ingest/audio/\(user.appleUserId)/\(upload.baseName)/finalize",
            method: "POST",
            body: [:],
            token: token
        )
        
        let finalizeStatus = (finalizeResponse as? HTTPURLResponse)?.statusCode ?? 0
        LogManager.shared.debug(.network, "VaultUploader: [6/6] Finalize response: HTTP \(finalizeStatus), \(finalizeData.count) bytes")
        
        var finalizeResponseData = finalizeData
        if finalizeStatus == 401 {
            LogManager.shared.warning(.network, "VaultUploader: [6/6] Finalize 401, refreshing token and retrying...")
            token = try await WatchAuthManager.shared.ensureValidToken(forceRefresh: true)
            let (retryData, retryResp) = try await jsonRequest(
                url: "\(vaultURL)/ingest/audio/\(user.appleUserId)/\(upload.baseName)/finalize",
                method: "POST",
                body: [:],
                token: token
            )
            let retryStatus = (retryResp as? HTTPURLResponse)?.statusCode ?? 0
            LogManager.shared.debug(.network, "VaultUploader: [6/6] Finalize retry response: HTTP \(retryStatus), \(retryData.count) bytes")
            if retryStatus == 401 {
                LogManager.shared.error(.network, "VaultUploader: [6/6] Finalize retry still 401")
                throw UploadError.authError
            }
            try handleHTTPStatus(retryStatus, data: retryData)
            finalizeResponseData = retryData
        } else {
            try handleHTTPStatus(finalizeStatus, data: finalizeData)
        }
        
        // 解析 /finalize 响应，验证服务端确认
        if let finalizeJSON = try? JSONSerialization.jsonObject(with: finalizeResponseData) as? [String: Any],
           let message = finalizeJSON["message"] as? String {
            LogManager.shared.info(.network, "VaultUploader: [6/6] Server finalize confirmed: \(message) ✅")
        } else {
            LogManager.shared.warning(.network, "VaultUploader: [6/6] Could not parse finalize response")
        }
        
        LogManager.shared.info(.network, "VaultUploader: [6/6] Upload finalized, task ready for Worker ✅")
        return .confirmed
    }
    
    // MARK: - HTTP Helpers
    
    /// 判断 URL 是否为 LAN 地址
    private func urlRouteTag(_ urlString: String) -> String {
        let lower = urlString.lowercased()
        if lower.contains("://10.") || lower.contains("://192.168.") || lower.contains("://172.") || lower.contains("://localhost") || lower.contains("://127.0.0.1") {
            return "LAN"
        }
        return "WAN"
    }

    /// Send a JSON request and return raw response
    private func jsonRequest(url: String, method: String, body: [String: Any], token: String) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 30
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        let bodySize = request.httpBody?.count ?? 0
        let tag = urlRouteTag(url)
        print("🌐 [NET-REQ] [\(tag)] \(method) \(url) (\(bodySize) bytes)")
        LogManager.shared.debug(.network, "VaultUploader: jsonRequest \(method) \(url), body=\(bodySize) bytes")
        
        let result = try await URLSession.shared.data(for: request)
        let statusCode = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        LogManager.shared.debug(.network, "VaultUploader: jsonRequest \(method) \(url) → HTTP \(statusCode), \(result.0.count) bytes")
        
        return result
    }
    
    /// Handle HTTP status codes, throw appropriate UploadError for non-success
    private func handleHTTPStatus(_ statusCode: Int, data: Data) throws {
        let responseBody = String(data: data, encoding: .utf8) ?? "(empty)"
        switch statusCode {
        case 200...299:
            return // Success
        case 401:
            if responseBody.contains("SESSION_REVOKED") {
                LogManager.shared.error(.network, "VaultUploader: HTTP 401 SESSION_REVOKED")
                throw UploadError.authError
            }
            LogManager.shared.error(.network, "VaultUploader: HTTP 401 Unauthorized")
            throw UploadError.authError
        case 502, 504:
            // Bad Gateway / Gateway Timeout - 网络不可达或服务器暂时不可用
            LogManager.shared.error(.network, "VaultUploader: HTTP \(statusCode) Gateway Error, body: \(responseBody.prefix(200))")
            throw UploadError.networkError("Gateway error \(statusCode)")
        case 503:
            if responseBody.contains("SESSION_VALIDATION_UNAVAILABLE") {
                LogManager.shared.warning(.network, "VaultUploader: HTTP 503 SESSION_VALIDATION_UNAVAILABLE")
                throw UploadError.sessionValidationUnavailable
            }
            LogManager.shared.error(.network, "VaultUploader: HTTP 503 Service Unavailable, body: \(responseBody.prefix(200))")
            throw UploadError.serverError(statusCode)
        case 400, 403, 404, 422:
            LogManager.shared.error(.network, "VaultUploader: HTTP \(statusCode) Client Error, body: \(responseBody.prefix(500))")
            throw UploadError.clientError(statusCode, responseBody)
        default:
            LogManager.shared.error(.network, "VaultUploader: HTTP \(statusCode) Server Error, body: \(responseBody.prefix(200))")
            throw UploadError.serverError(statusCode)
        }
    }
    
    // MARK: - 错误处理
    
    @MainActor
    private func handleUploadError(_ error: UploadError, for upload: PendingUpload) {
        // 重置进度跟踪
        currentUploadFileName = nil
        uploadProgress = 0
        uploadSpeed = 0
        // 清除 resolved URL 缓存，下次重新探测最优 endpoint
        invalidateResolvedURL()
        
        // 检查网络状态，如果网络不可用则暂停队列
        if !isNetworkAvailable {
            LogManager.shared.warning(.network, "VaultUploader: Network unavailable, pausing queue")
            isProcessingQueue = false
            status = .offline
            return
        }
        
        let key = upload.deduplicationKey
        
        switch error {
        case .clientError(let code, let detail):
            // 404 特殊处理：分块上传 session 丢失（服务重启）→ 清空 uploadId 重试，而非丢弃
            if code == 404 && upload.uploadId != nil {
                LogManager.shared.warning(.network, "VaultUploader: 404 for chunked upload \(key), clearing session and retrying (server may have restarted)")
                
                // 按 key 查找并更新
                guard let index = pendingUploads.firstIndex(where: { $0.deduplicationKey == key }) else {
                    LogManager.shared.warning(.network, "VaultUploader: upload item not found in queue: \(key)")
                    isProcessingQueue = false
                    processNextItem()
                    return
                }
                
                var updated = pendingUploads[index]
                updated.uploadId = nil
                updated.uploadedChunks = []
                updated.retryCount += 1
                updated.lastAttemptAt = Date()
                
                if updated.retryCount >= PendingUpload.maxRetries {
                    LogManager.shared.error(.network, "VaultUploader: max retries reached for \(key)")
                    pendingUploads.remove(at: index)
                    pendingSegments = pendingUploads.count
                    savePendingUploads()
                    status = .failed(error: "Max retries exceeded")
                    RecordingManager.shared.updateUploadStatus(fileName: upload.fileName, status: .failed)
                    processNextItem()
                } else {
                    pendingUploads[index] = updated
                    savePendingUploads()
                    
                    let delay = 2.0
                    LogManager.shared.info(.network, "VaultUploader: retry \(updated.retryCount)/\(PendingUpload.maxRetries) in \(Int(delay))s")
                    
                    isProcessingQueue = false
                    status = .failed(error: "Retrying in \(Int(delay))s")
                    
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        self?.processQueue()
                    }
                }
                return
            }
            
            // 其他 4xx 错误：不可恢复，移除
            LogManager.shared.error(.network, "VaultUploader: client error \(code) for \(key): \(detail)")
            if let index = pendingUploads.firstIndex(where: { $0.deduplicationKey == key }) {
                pendingUploads.remove(at: index)
                pendingSegments = pendingUploads.count
                savePendingUploads()
            }
            status = .failed(error: "Error \(code)")
            RecordingManager.shared.updateUploadStatus(fileName: upload.fileName, status: .failed)
            processNextItem()
            
        case .authError:
            LogManager.shared.error(.network, "VaultUploader: auth error after refresh attempt, pausing queue")
            isProcessingQueue = false
            status = .failed(error: "Authentication failed")
            
        case .sessionValidationUnavailable:
            guard let index = pendingUploads.firstIndex(where: { $0.deduplicationKey == key }) else {
                LogManager.shared.warning(.network, "VaultUploader: upload item not found in queue: \(key)")
                isProcessingQueue = false
                processNextItem()
                return
            }
            
            var updated = pendingUploads[index]
            updated.retryCount += 1
            updated.lastAttemptAt = Date()
            pendingUploads[index] = updated
            savePendingUploads()
            
            let delay = min(5.0 * pow(2.0, Double(updated.retryCount - 1)), 300.0)
            LogManager.shared.warning(.network, "VaultUploader: session validation unavailable for \(key), retry #\(updated.retryCount) in \(Int(delay))s (never discard)")
            
            isProcessingQueue = false
            status = .failed(error: "Validation service unavailable, retrying in \(Int(delay))s...")
            
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.processQueue()
            }
            
        case .networkError, .serverError:
            guard let index = pendingUploads.firstIndex(where: { $0.deduplicationKey == key }) else {
                LogManager.shared.warning(.network, "VaultUploader: upload item not found in queue: \(key)")
                isProcessingQueue = false
                processNextItem()
                return
            }
            
            var updated = pendingUploads[index]
            updated.retryCount += 1
            updated.lastAttemptAt = Date()
            
            if updated.retryCount >= PendingUpload.maxRetries {
                LogManager.shared.warning(.network, "VaultUploader: max retries reached for \(key), suspending (will auto-retry on app restart or network change)")
                pendingUploads[index] = updated
                savePendingUploads()
                status = .failed(error: "Max retries, suspended")
                RecordingManager.shared.updateUploadStatus(fileName: upload.fileName, status: .pending)
                isProcessingQueue = false
            } else {
                pendingUploads[index] = updated
                savePendingUploads()
                
                let delay = min(pow(2.0, Double(updated.retryCount - 1)), 300.0)
                LogManager.shared.info(.network, "VaultUploader: retry \(updated.retryCount)/\(PendingUpload.maxRetries) in \(Int(delay))s")
                
                isProcessingQueue = false
                status = .failed(error: "Retrying in \(Int(delay))s")
                
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.processQueue()
                }
            }
        }
    }
    
    // MARK: - 后台上传支持
    
    /// 上传专用 ExtendedRuntimeSession — 录音结束后保持后台运行继续上传
    private var uploadRuntimeSession: WKExtendedRuntimeSession?
    
    /// 启动上传 ExtendedRuntimeSession（最长 1 小时后台执行）
    /// 仅在有待上传项且录音 ExtendedRuntimeSession 未运行时启动
    func startUploadRuntimeSession() {
        // 录音 session 运行时不启动上传 session（watchOS 同时只允许一个）
        if ExtendedRuntimeManager.shared.isRunning {
            LogManager.shared.debug(.network, "VaultUploader: skip upload runtime session — recording session active")
            return
        }
        guard uploadRuntimeSession == nil || uploadRuntimeSession?.state != .running else {
            LogManager.shared.debug(.network, "VaultUploader: upload runtime session already running")
            return
        }
        guard !pendingUploads.isEmpty else {
            LogManager.shared.debug(.network, "VaultUploader: no pending uploads, skip upload runtime session")
            return
        }
        
        uploadRuntimeSession?.invalidate()
        uploadRuntimeSession = WKExtendedRuntimeSession()
        uploadRuntimeSession?.delegate = UploadRuntimeDelegate.shared
        uploadRuntimeSession?.start()
        LogManager.shared.info(.network, "VaultUploader: starting upload ExtendedRuntimeSession")
    }
    
    /// 停止上传 ExtendedRuntimeSession（队列清空时调用）
    func stopUploadRuntimeSession() {
        guard let session = uploadRuntimeSession, session.state == .running else { return }
        session.invalidate()
        uploadRuntimeSession = nil
        LogManager.shared.info(.network, "VaultUploader: stopped upload ExtendedRuntimeSession")
    }
    
    /// 注册后台刷新任务 — 系统会在合适时机唤醒 App 继续上传
    func scheduleBackgroundUploadRefresh() {
        let refreshDate = Date().addingTimeInterval(15 * 60) // 15 分钟后
        WKApplication.shared().scheduleBackgroundRefresh(
            withPreferredDate: refreshDate,
            userInfo: ["type": "uploadQueue"] as NSDictionary
        ) { error in
            if let error = error {
                LogManager.shared.error(.network, "VaultUploader: background upload refresh schedule failed: \(error.localizedDescription)")
            } else {
                LogManager.shared.info(.network, "VaultUploader: background upload refresh scheduled for \(refreshDate)")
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
            var loaded = try decoder.decode([PendingUpload].self, from: data)
            
            // 账号切换检测 + 旧版迁移
            Task {
                var needsSave = false
                
                if let currentUser = await WatchAuthManager.shared.getCurrentUser() {
                    let currentUserId = currentUser.appleUserId
                    let beforeCount = loaded.count
                    
                    // 旧版迁移：userId 为空的项补齐为当前用户
                    for i in 0..<loaded.count {
                        if loaded[i].userId.isEmpty {
                            loaded[i].userId = currentUserId
                            needsSave = true
                            LogManager.shared.info(.network, "VaultUploader: Migrated legacy upload \(loaded[i].fileName) to user \(currentUserId.prefix(10))…")
                        }
                    }
                    
                    // 账号切换：过滤掉不属于当前用户的上传项
                    loaded = loaded.filter { $0.userId == currentUserId }
                    let afterCount = loaded.count
                    
                    if beforeCount != afterCount {
                        needsSave = true
                        LogManager.shared.warning(.network, "VaultUploader: Account switched, cleared \(beforeCount - afterCount) uploads from previous user")
                    }
                    
                    // App 启动时重置已暂停项的重试计数，给它们新的机会
                    var resetCount = 0
                    for i in 0..<loaded.count {
                        if loaded[i].retryCount >= PendingUpload.maxRetries {
                            loaded[i].retryCount = 0
                            loaded[i].lastAttemptAt = nil
                            resetCount += 1
                            needsSave = true
                        }
                    }
                    if resetCount > 0 {
                        LogManager.shared.info(.network, "VaultUploader: App restart, reset retry count for \(resetCount) suspended uploads")
                    }
                }
                
                await MainActor.run {
                    self.pendingUploads = loaded
                    self.pendingSegments = loaded.count
                    if needsSave {
                        self.savePendingUploads()
                    }
                    LogManager.shared.info(.network, "VaultUploader: loaded \(loaded.count) pending uploads")
                    
                    if !loaded.isEmpty {
                        // 启动网络监听，延迟处理队列避免启动内存高峰
                        self.startNetworkMonitoring()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
                            self?.processQueue()
                        }
                    }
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

// MARK: - Upload Progress Delegate

class UploadProgressDelegate: NSObject, URLSessionTaskDelegate {
    private let onProgress: (Int64, Int64) -> Void
    
    init(onProgress: @escaping (Int64, Int64) -> Void) {
        self.onProgress = onProgress
    }
    
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        onProgress(totalBytesSent, totalBytesExpectedToSend)
    }
}

// MARK: - Upload ExtendedRuntimeSession Delegate

class UploadRuntimeDelegate: NSObject, WKExtendedRuntimeSessionDelegate {
    static let shared = UploadRuntimeDelegate()
    
    func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        LogManager.shared.info(.network, "UploadRuntimeDelegate: session started — background upload enabled")
        DispatchQueue.main.async {
            VaultUploader.shared.forceRetryAll()
        }
    }
    
    func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        LogManager.shared.warning(.network, "UploadRuntimeDelegate: session will expire (~30s remaining)")
    }
    
    func extendedRuntimeSession(_ extendedRuntimeSession: WKExtendedRuntimeSession,
                                 didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
                                 error: Error?) {
        LogManager.shared.info(.network, "UploadRuntimeDelegate: session invalidated — reason=\(reason.rawValue), error=\(error?.localizedDescription ?? "none")")
        // 还有待上传项时注册后台刷新继续
        DispatchQueue.main.async {
            if !VaultUploader.shared.pendingUploads.isEmpty {
                VaultUploader.shared.scheduleBackgroundUploadRefresh()
            }
        }
    }
}
