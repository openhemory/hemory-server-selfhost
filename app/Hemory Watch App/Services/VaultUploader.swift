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
    
    /// 缓存的 endpoint 列表（从 Router 获取）
    private var cachedEndpoints: [WatchAuthManager.VaultEndpoint] = []
    /// 上次刷新 endpoints 的时间
    private var endpointsFetchedAt: Date?
    /// endpoints 缓存有效期（5 分钟）
    private let endpointsCacheTTL: TimeInterval = 300
    /// 当前已验证可用的 vault URL（避免每次请求都探测）
    private var resolvedVaultURL: String?
    /// resolved URL 的过期时间
    private var resolvedURLExpiry: Date?
    /// resolved URL 有效期（2 分钟，LAN 环境可能变化）
    private let resolvedURLTTL: TimeInterval = 120
    /// LAN 健康探测超时（秒）
    private let lanProbeTimeout: TimeInterval = 2.0
    
    /// 获取最优 Vault 地址：LAN 优先，失败 fallback 到 tunnel/默认
    private func getVaultURL() async -> String {
        // 1. 如果 resolved URL 仍在有效期内，直接返回
        if let resolved = resolvedVaultURL,
           let expiry = resolvedURLExpiry,
           Date() < expiry {
            return resolved
        }
        
        // 2. 刷新 endpoints 缓存（如果过期）
        if cachedEndpoints.isEmpty ||
           endpointsFetchedAt == nil ||
           Date().timeIntervalSince(endpointsFetchedAt!) > endpointsCacheTTL {
            do {
                cachedEndpoints = try await WatchAuthManager.shared.fetchVaultEndpoints()
                endpointsFetchedAt = Date()
                LogManager.shared.info(.network, "VaultUploader: refreshed endpoints cache, count=\(cachedEndpoints.count)")
            } catch {
                LogManager.shared.warning(.network, "VaultUploader: failed to fetch endpoints: \(error.localizedDescription)")
                // 获取失败，使用旧缓存或 fallback
            }
        }
        
        // 3. 按优先级排序：LAN > tunnel > loopback
        let sorted = cachedEndpoints.sorted { a, b in
            a.type.priority < b.type.priority
        }
        
        // 4. 尝试 LAN 地址（快速探测）
        for ep in sorted where ep.type == .lan {
            if await probeLAN(url: ep.url) {
                resolvedVaultURL = ep.url
                resolvedURLExpiry = Date().addingTimeInterval(resolvedURLTTL)
                LogManager.shared.info(.network, "VaultUploader: using LAN endpoint: \(ep.url)")
                return ep.url
            }
            LogManager.shared.info(.network, "VaultUploader: LAN endpoint unreachable: \(ep.url)")
        }
        
        // 5. LAN 不可用，使用 tunnel 地址
        if let tunnel = sorted.first(where: { $0.type == .tunnel }) {
            resolvedVaultURL = tunnel.url
            resolvedURLExpiry = Date().addingTimeInterval(resolvedURLTTL)
            LogManager.shared.info(.network, "VaultUploader: using tunnel endpoint: \(tunnel.url)")
            return tunnel.url
        }
        
        // 6. 最终 fallback：Keychain 缓存或默认值
        let fallback = await WatchAuthManager.shared.getVaultEndpoint()
        resolvedVaultURL = fallback
        resolvedURLExpiry = Date().addingTimeInterval(resolvedURLTTL)
        LogManager.shared.info(.network, "VaultUploader: using fallback endpoint: \(fallback)")
        return fallback
    }
    
    /// 快速探测 LAN endpoint 是否可达（GET /health，短超时）
    private func probeLAN(url: String) async -> Bool {
        guard let healthURL = URL(string: "\(url)/health") else { return false }
        var request = URLRequest(url: healthURL)
        request.httpMethod = "GET"
        request.timeoutInterval = lanProbeTimeout
        
        #if DEBUG
        print("🌐 [Network] GET \(healthURL.absoluteString) (host: \(healthURL.host ?? "unknown"), port: \(healthURL.port ?? 80))")
        #endif
        
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            return statusCode == 200
        } catch {
            return false
        }
    }
    
    /// 当上传失败时，清除 resolved URL 缓存，下次请求重新探测
    private func invalidateResolvedURL() {
        resolvedVaultURL = nil
        resolvedURLExpiry = nil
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
            case uploadId, uploadedChunks
        }
        
        init(id: UUID, userId: String, convId: String, segmentIndex: Int, fileName: String,
             recordedAt: String, durationMs: Int, source: String, createdAt: Date,
             retryCount: Int, lastAttemptAt: Date?, uploadId: String? = nil, uploadedChunks: Set<Int> = []) {
            self.id = id; self.userId = userId; self.convId = convId
            self.segmentIndex = segmentIndex; self.fileName = fileName
            self.recordedAt = recordedAt; self.durationMs = durationMs
            self.source = source; self.createdAt = createdAt
            self.retryCount = retryCount; self.lastAttemptAt = lastAttemptAt
            self.uploadId = uploadId; self.uploadedChunks = uploadedChunks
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
    
    // MARK: - 网络监控（按需启停，无待上传时不运行）
    
    private var networkMonitor: NWPathMonitor?
    private let networkQueue = DispatchQueue(label: "app.hemory.vault.network")
    @Published private(set) var isNetworkAvailable: Bool = false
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
        source: String = "watch"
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
    
    /// 查询指定文件是否在待上传队列中
    func isUploadPending(fileName: String) -> Bool {
        pendingUploads.contains { $0.fileName == fileName }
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
                    durationMs: Int(recording.duration) * 1000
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
        
        let localRecordings = RecordingManager.shared.recordings
        
        // 收集需要重新入队的录音
        struct RequeueItem {
            let convId: String
            let segmentIndex: Int
            let fileName: String
            let recordedAt: Date
            let durationMs: Int
        }
        var requeueItems: [RequeueItem] = []
        
        for recording in localRecordings {
            let onServer = serverFileNames.contains(recording.fileName)
            
            if onServer && recording.uploadStatus != .uploaded {
                statusUpdates.append((fileName: recording.fileName, status: .uploaded))
                fileNamesToRemoveFromQueue.insert(recording.fileName)
                synced += 1
                LogManager.shared.info(.network, "VaultUploader: sync → \(recording.fileName) marked uploaded")
                
            } else if !onServer && recording.uploadStatus == .uploaded {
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
        
        // 批量入队（enqueueUpload 内部会逐个处理，但避免了循环中频繁 await）
        for item in requeueItems {
            await self.enqueueUpload(
                convId: item.convId,
                segmentIndex: item.segmentIndex,
                fileName: item.fileName,
                recordedAt: item.recordedAt,
                durationMs: item.durationMs
            )
        }
        
        LogManager.shared.info(.network, "VaultUploader: syncUploadStatus done — synced=\(synced), requeued=\(requeued)")
        return (synced, requeued)
    }
    
    /// 从服务端获取已上传的 audio segment 文件名列表
    private func fetchServerSegments() async throws -> Set<String> {
        let token = try await WatchAuthManager.shared.ensureValidToken()
        let vaultURL = await getVaultURL()
        
        var request = URLRequest(url: URL(string: "\(vaultURL)/ingest/audio/segments")!)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 30
        
        #if DEBUG
        print("🌐 [Network] GET \(request.url!.absoluteString) (host: \(request.url!.host ?? "unknown"), port: \(request.url!.port ?? 443))")
        #endif
        
        let (data, response) = try await URLSession.shared.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        
        if statusCode == 401 {
            // Retry with refreshed token
            let newToken = try await WatchAuthManager.shared.ensureValidToken(forceRefresh: true)
            var retryRequest = request
            retryRequest.setValue("Bearer \(newToken)", forHTTPHeaderField: "Authorization")
            let (retryData, retryResponse) = try await URLSession.shared.data(for: retryRequest)
            let retryStatus = (retryResponse as? HTTPURLResponse)?.statusCode ?? 0
            guard retryStatus >= 200 && retryStatus < 300 else {
                throw UploadError.authError
            }
            return parseSegmentsResponse(retryData)
        }
        
        guard statusCode >= 200 && statusCode < 300 else {
            throw UploadError.networkError("Server returned \(statusCode)")
        }
        
        return parseSegmentsResponse(data)
    }
    
    /// 解析服务端返回的 segments JSON
    private func parseSegmentsResponse(_ data: Data) -> Set<String> {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let segments = json["segments"] as? [[String: Any]] else {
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
            DispatchQueue.main.async {
                let wasAvailable = self?.isNetworkAvailable ?? false
                let nowAvailable = path.status == .satisfied
                self?.isNetworkAvailable = nowAvailable
                
                if !wasAvailable && nowAvailable {
                    LogManager.shared.info(.network, "VaultUploader: network restored, resetting suspended uploads...")
                    
                    // 网络恢复时重置已暂停项的重试计数
                    var resetCount = 0
                    if let uploads = self?.pendingUploads {
                        for i in 0..<uploads.count {
                            if uploads[i].retryCount >= PendingUpload.maxRetries {
                                self?.pendingUploads[i].retryCount = 0
                                self?.pendingUploads[i].lastAttemptAt = nil
                                resetCount += 1
                            }
                        }
                    }
                    if resetCount > 0 {
                        self?.savePendingUploads()
                        LogManager.shared.info(.network, "VaultUploader: Network restored, reset retry count for \(resetCount) suspended uploads")
                    }
                    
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
    
    /// 强制重试整个队列（清理无效项、去重、重置重试计数）
    func forceRetryAll() {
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
        
        // 重置处理状态
        isProcessingQueue = false
        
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
        guard !pendingUploads.isEmpty else {
            LogManager.shared.info(.network, "VaultUploader: processQueue skipped — queue empty")
            return
        }
        
        LogManager.shared.info(.network, "VaultUploader: processQueue starting (\(pendingUploads.count) items)")
        isProcessingQueue = true
        processNextItem()
    }
    
    private func processNextItem() {
        guard let upload = pendingUploads.first else {
            isProcessingQueue = false
            DispatchQueue.main.async {
                self.currentUploadFileName = nil
                self.uploadProgress = 0
                self.uploadSpeed = 0
                self.uploadedSegments = 0  // 队列清空时重置计数，避免下次入队时进度失真
                self.status = .idle
                self.stopNetworkMonitoring()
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
                    self.pendingUploads.removeFirst()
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
                try await uploadToVault(upload: upload, fileURL: fileURL)
                
                await MainActor.run {
                    self.pendingUploads.removeFirst()
                    self.uploadedSegments += 1
                    self.pendingSegments = self.pendingUploads.count
                    self.savePendingUploads()
                    self.currentUploadFileName = nil
                    self.uploadProgress = 0
                    self.uploadSpeed = 0
                    self.status = .success
                    LogManager.shared.info(.network, "VaultUploader: uploaded \(upload.deduplicationKey)")
                    
                    // 更新录音状态为已上传
                    RecordingManager.shared.updateUploadStatus(fileName: upload.fileName, status: .uploaded)
                    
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
        case sessionValidationUnavailable  // 503 - validation service down, retry
        case clientError(Int, String)      // 400, 403, 404, 422
        case serverError(Int)              // 5xx (except 503 session validation)
    }
    
    private func uploadToVault(upload: PendingUpload, fileURL: URL) async throws {
        // 获取 JWT token
        LogManager.shared.info(.network, "VaultUploader: [1/5] Getting JWT token...")
        var token: String
        do {
            token = try await WatchAuthManager.shared.ensureValidToken()
            LogManager.shared.info(.network, "VaultUploader: [1/5] JWT token OK (len=\(token.count))")
        } catch {
            LogManager.shared.error(.network, "VaultUploader: [1/5] JWT token FAILED: \(error.localizedDescription)")
            throw UploadError.authError
        }
        
        // 验证当前登录用户与上传项绑定的用户一致
        LogManager.shared.info(.network, "VaultUploader: [2/5] Verifying user...")
        guard let currentUser = await WatchAuthManager.shared.getCurrentUser() else {
            LogManager.shared.error(.network, "VaultUploader: [2/5] No current user")
            throw UploadError.authError
        }
        
        if currentUser.appleUserId != upload.userId {
            LogManager.shared.error(.network, "VaultUploader: [2/5] User mismatch")
            throw UploadError.authError
        }
        LogManager.shared.info(.network, "VaultUploader: [2/5] User verified: \(currentUser.appleUserId.prefix(10))…")
        
        let user = currentUser
        let vaultURL = await getVaultURL()
        
        // Read file and compute CRC32
        let fileData = try Data(contentsOf: fileURL)
        let fileCRC32 = CRC32.calculate(data: fileData)
        let fileCRC32Hex = String(format: "%08x", fileCRC32)
        
        // Chunk size: 512KB
        let chunkSize = 512 * 1024
        let totalChunks = (fileData.count + chunkSize - 1) / chunkSize
        
        LogManager.shared.info(.network, "VaultUploader: [3/5] Chunked upload: \(fileData.count) bytes, \(totalChunks) chunks, crc32=\(fileCRC32Hex)")
        
        // Step 1: Init chunked upload (or resume existing session)
        var uploadId = upload.uploadId
        var uploadedChunks = upload.uploadedChunks
        
        if uploadId == nil {
            // New upload session
            let initBody: [String: Any] = [
                "user_id": user.appleUserId,
                "base_name": upload.baseName,
                "segment_index": upload.segmentIndex,
                "recorded_at": upload.recordedAt,
                "duration_ms": upload.durationMs,
                "source": upload.source,
                "total_size": fileData.count,
                "file_crc32": fileCRC32Hex,
            ]
            
            let (initData, initResponse) = try await jsonRequest(
                url: "\(vaultURL)/ingest/audio/init",
                method: "POST",
                body: initBody,
                token: token
            )
            
            let initStatus = (initResponse as? HTTPURLResponse)?.statusCode ?? 0
            
            if initStatus == 401 {
                // Try token refresh
                token = try await WatchAuthManager.shared.ensureValidToken(forceRefresh: true)
                let (retryData, retryResponse) = try await jsonRequest(
                    url: "\(vaultURL)/ingest/audio/init",
                    method: "POST",
                    body: initBody,
                    token: token
                )
                let retryStatus = (retryResponse as? HTTPURLResponse)?.statusCode ?? 0
                guard retryStatus >= 200 && retryStatus < 300 else {
                    throw UploadError.authError
                }
                guard let parsed = try? JSONSerialization.jsonObject(with: retryData) as? [String: Any],
                      let uid = parsed["upload_id"] as? String else {
                    throw UploadError.networkError("Invalid init response")
                }
                uploadId = uid
            } else {
                try handleHTTPStatus(initStatus, data: initData)
                guard let parsed = try? JSONSerialization.jsonObject(with: initData) as? [String: Any],
                      let uid = parsed["upload_id"] as? String else {
                    throw UploadError.networkError("Invalid init response")
                }
                uploadId = uid
            }
            
            uploadedChunks = []
            
            // Persist upload_id immediately
            await MainActor.run {
                if !self.pendingUploads.isEmpty {
                    self.pendingUploads[0].uploadId = uploadId
                    self.pendingUploads[0].uploadedChunks = []
                    self.savePendingUploads()
                }
            }
            
            LogManager.shared.info(.network, "VaultUploader: [3/5] Upload session created: \(uploadId!)")
        } else {
            LogManager.shared.info(.network, "VaultUploader: [3/5] Resuming upload session: \(uploadId!), \(uploadedChunks.count)/\(totalChunks) chunks done")
        }
        
        guard let activeUploadId = uploadId else {
            throw UploadError.networkError("Failed to get upload_id")
        }
        
        // Step 2: Upload chunks (skip already uploaded ones)
        LogManager.shared.info(.network, "VaultUploader: [4/5] Uploading chunks...")
        
        for chunkIndex in 0..<totalChunks {
            // Skip already uploaded chunks (resume support)
            if uploadedChunks.contains(chunkIndex) {
                continue
            }
            
            let start = chunkIndex * chunkSize
            let end = min(start + chunkSize, fileData.count)
            let chunkData = fileData[start..<end]
            let chunkCRC32 = CRC32.calculate(data: Data(chunkData))
            let chunkCRC32Hex = String(format: "%08x", chunkCRC32)
            
            // Build multipart for chunk upload
            let boundary = UUID().uuidString
            var body = Data()
            
            let fields: [(String, String)] = [
                ("upload_id", activeUploadId),
                ("chunk_index", String(chunkIndex)),
                ("chunk_crc32", chunkCRC32Hex),
            ]
            
            for (key, value) in fields {
                body.append("--\(boundary)\r\n".data(using: .utf8)!)
                body.append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".data(using: .utf8)!)
                body.append("\(value)\r\n".data(using: .utf8)!)
            }
            
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"chunk\"; filename=\"chunk_\(chunkIndex)\"\r\n".data(using: .utf8)!)
            body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
            body.append(chunkData)
            body.append("\r\n".data(using: .utf8)!)
            body.append("--\(boundary)--\r\n".data(using: .utf8)!)
            
            var request = URLRequest(url: URL(string: "\(vaultURL)/ingest/audio/chunk")!)
            request.httpMethod = "PUT"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            request.timeoutInterval = 60
            
            #if DEBUG
            print("🌐 [Network] PUT \(request.url!.absoluteString) (host: \(request.url!.host ?? "unknown"), port: \(request.url!.port ?? 443), chunk: \(chunkIndex + 1)/\(totalChunks))")
            #endif
            
            let (respData, response) = try await uploadSession.upload(for: request, from: body)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            
            if status == 401 {
                // Refresh token and retry this chunk
                token = try await WatchAuthManager.shared.ensureValidToken(forceRefresh: true)
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                let (retryData, retryResp) = try await uploadSession.upload(for: request, from: body)
                let retryStatus = (retryResp as? HTTPURLResponse)?.statusCode ?? 0
                if retryStatus == 401 { throw UploadError.authError }
                try handleHTTPStatus(retryStatus, data: retryData)
            } else {
                try handleHTTPStatus(status, data: respData)
            }
            
            // Mark chunk as uploaded and persist
            uploadedChunks.insert(chunkIndex)
            await MainActor.run {
                if !self.pendingUploads.isEmpty {
                    self.pendingUploads[0].uploadedChunks = uploadedChunks
                    self.savePendingUploads()
                }
                // Update progress: based on chunks completed
                let progress = Double(uploadedChunks.count) / Double(totalChunks)
                self.uploadProgress = progress
                self.status = .uploading(progress: progress)
                if let start = self.uploadStartTime {
                    let elapsed = Date().timeIntervalSince(start)
                    let bytesUploaded = uploadedChunks.count * chunkSize
                    self.uploadSpeed = elapsed > 0 ? Double(bytesUploaded) / elapsed : 0
                }
            }
            
            LogManager.shared.debug(.network, "VaultUploader: chunk \(chunkIndex + 1)/\(totalChunks) uploaded (crc32=\(chunkCRC32Hex))")
        }
        
        // Step 3: Complete upload
        LogManager.shared.info(.network, "VaultUploader: [5/5] Completing chunked upload...")
        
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
        
        if completeStatus == 401 {
            token = try await WatchAuthManager.shared.ensureValidToken(forceRefresh: true)
            let (retryData, retryResp) = try await jsonRequest(
                url: "\(vaultURL)/ingest/audio/complete",
                method: "POST",
                body: completeBody,
                token: token
            )
            let retryStatus = (retryResp as? HTTPURLResponse)?.statusCode ?? 0
            if retryStatus == 401 { throw UploadError.authError }
            try handleHTTPStatus(retryStatus, data: retryData)
        } else {
            try handleHTTPStatus(completeStatus, data: completeData)
        }
        
        LogManager.shared.info(.network, "VaultUploader: [5/5] Chunked upload SUCCESS ✅ (\(totalChunks) chunks, crc32=\(fileCRC32Hex))")
        
        // Step 4: Finalize upload to transition task to pending state
        LogManager.shared.info(.network, "VaultUploader: [6/6] Finalizing upload...")
        
        let (finalizeData, finalizeResponse) = try await jsonRequest(
            url: "\(vaultURL)/ingest/audio/\(user.appleUserId)/\(upload.baseName)/finalize",
            method: "POST",
            body: [:],
            token: token
        )
        
        let finalizeStatus = (finalizeResponse as? HTTPURLResponse)?.statusCode ?? 0
        
        if finalizeStatus == 401 {
            token = try await WatchAuthManager.shared.ensureValidToken(forceRefresh: true)
            let (retryData, retryResp) = try await jsonRequest(
                url: "\(vaultURL)/ingest/audio/\(user.appleUserId)/\(upload.baseName)/finalize",
                method: "POST",
                body: [:],
                token: token
            )
            let retryStatus = (retryResp as? HTTPURLResponse)?.statusCode ?? 0
            if retryStatus == 401 { throw UploadError.authError }
            try handleHTTPStatus(retryStatus, data: retryData)
        } else {
            try handleHTTPStatus(finalizeStatus, data: finalizeData)
        }
        
        LogManager.shared.info(.network, "VaultUploader: [6/6] Upload finalized, task ready for Worker ✅")
    }
    
    // MARK: - HTTP Helpers
    
    /// Send a JSON request and return raw response
    private func jsonRequest(url: String, method: String, body: [String: Any], token: String) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 30
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        #if DEBUG
        print("🌐 [Network] \(method) \(request.url!.absoluteString) (host: \(request.url!.host ?? "unknown"), port: \(request.url!.port ?? 443))")
        #endif
        return try await URLSession.shared.data(for: request)
    }
    
    /// Handle HTTP status codes, throw appropriate UploadError for non-success
    private func handleHTTPStatus(_ statusCode: Int, data: Data) throws {
        let responseBody = String(data: data, encoding: .utf8) ?? "(empty)"
        switch statusCode {
        case 200...299:
            return // Success
        case 401:
            if responseBody.contains("SESSION_REVOKED") {
                throw UploadError.authError
            }
            throw UploadError.authError
        case 503:
            if responseBody.contains("SESSION_VALIDATION_UNAVAILABLE") {
                throw UploadError.sessionValidationUnavailable
            }
            throw UploadError.serverError(statusCode)
        case 400, 403, 404, 422:
            throw UploadError.clientError(statusCode, responseBody)
        default:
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
        switch error {
        case .clientError(let code, let detail):
            // 404 特殊处理：分块上传 session 丢失（服务重启）→ 清空 uploadId 重试，而非丢弃
            if code == 404 && upload.uploadId != nil {
                LogManager.shared.warning(.network, "VaultUploader: 404 for chunked upload \(upload.deduplicationKey), clearing session and retrying (server may have restarted)")
                var updated = upload
                updated.uploadId = nil
                updated.uploadedChunks = []
                updated.retryCount += 1
                updated.lastAttemptAt = Date()
                
                if updated.retryCount >= PendingUpload.maxRetries {
                    LogManager.shared.error(.network, "VaultUploader: max retries reached for \(upload.deduplicationKey)")
                    pendingUploads.removeFirst()
                    pendingSegments = pendingUploads.count
                    savePendingUploads()
                    status = .failed(error: "Max retries exceeded")
                    RecordingManager.shared.updateUploadStatus(fileName: upload.fileName, status: .failed)
                    processNextItem()
                } else {
                    pendingUploads[0] = updated
                    savePendingUploads()
                    
                    let delay = 2.0  // 短延迟后重新初始化 session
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
            LogManager.shared.error(.network, "VaultUploader: client error \(code) for \(upload.deduplicationKey): \(detail)")
            pendingUploads.removeFirst()
            pendingSegments = pendingUploads.count
            savePendingUploads()
            status = .failed(error: "Error \(code)")
            // 标记录音为上传失败
            RecordingManager.shared.updateUploadStatus(fileName: upload.fileName, status: .failed)
            processNextItem()
            
        case .authError:
            // 认证失败（refresh 后仍然 401），暂停队列
            // 注意：首次 401 会先尝试 refresh，只有 refresh 后仍失败才到这里
            LogManager.shared.error(.network, "VaultUploader: auth error after refresh attempt, pausing queue")
            isProcessingQueue = false
            status = .failed(error: "Authentication failed")
            
        case .sessionValidationUnavailable:
            // 会话校验服务暂时不可用 — 永不丢弃数据，长期保留队列 + 指数退避
            // 这是瞬态错误（Router 宕机/网络抖动），数据本身没问题，必须保留
            var updated = upload
            updated.retryCount += 1
            updated.lastAttemptAt = Date()
            pendingUploads[0] = updated
            savePendingUploads()
            
            // 指数退避: 5, 10, 20, 40, 80, 160, 300(cap)...
            // 基础 5s（与 Retry-After 一致），上限 5 分钟
            let delay = min(5.0 * pow(2.0, Double(updated.retryCount - 1)), 300.0)
            LogManager.shared.warning(.network, "VaultUploader: session validation unavailable for \(upload.deduplicationKey), retry #\(updated.retryCount) in \(Int(delay))s (never discard)")
            
            isProcessingQueue = false
            status = .failed(error: "Validation service unavailable, retrying in \(Int(delay))s...")
            
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.processQueue()
            }
            
        case .networkError, .serverError:
            // 可恢复错误，重试
            var updated = upload
            updated.retryCount += 1
            updated.lastAttemptAt = Date()
            
            if updated.retryCount >= PendingUpload.maxRetries {
                // 达到最大重试次数，暂停队列但保留上传项
                // App 重启或网络恢复时会自动重置重试计数
                LogManager.shared.warning(.network, "VaultUploader: max retries reached for \(upload.deduplicationKey), suspending (will auto-retry on app restart or network change)")
                pendingUploads[0] = updated
                savePendingUploads()
                status = .failed(error: "Max retries, suspended")
                RecordingManager.shared.updateUploadStatus(fileName: upload.fileName, status: .pending)
                isProcessingQueue = false
                // 不调用 processNextItem()，暂停队列
            } else {
                pendingUploads[0] = updated
                savePendingUploads()
                
                // 指数退避: 1, 2, 4, 8, 16, 32, 64, 128, 256, 上限 300s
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
                        // 启动网络监听，确保队列能自动处理
                        self.startNetworkMonitoring()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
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
