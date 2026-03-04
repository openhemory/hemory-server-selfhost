//
//  iPhoneVaultUploader.swift
//  Hemory
//
//  iPhone 录音上传服务 — 对标 Watch VaultUploader 的完整分块断点续传体系
//  - 分块上传 512KB + CRC32 校验
//  - 断点续传（uploadId + uploadedChunks 持久化）
//  - Vault 地址解析：LAN → tunnel → fallback
//  - Wi-Fi Only 模式 + 蜂窝手动放行
//  - userId 绑定校验 + 账号切换清理
//  - 服务端状态同步（syncUploadStatus）
//  - 上传进度跟踪（progress / speed / fileName）
//

import Foundation
import Network
import os.log

// MARK: - Pending Upload Model

struct PendingiPhoneUpload: Codable, Identifiable {
    let id: UUID
    var userId: String
    let convId: String
    let segmentIndex: Int
    let fileName: String
    let recordedAt: String
    let durationMs: Int
    let source: String
    let createdAt: Date
    var retryCount: Int
    var lastAttemptAt: Date?
    let isLastSegment: Bool
    var uploadId: String?
    var uploadedChunks: Set<Int>

    var deduplicationKey: String { "\(convId)_\(segmentIndex)" }

    var baseName: String {
        convId.hasPrefix("conv_") ? String(convId.dropFirst(5)) : convId
    }

    enum CodingKeys: String, CodingKey {
        case id, userId, convId, segmentIndex, fileName, recordedAt
        case durationMs, source, createdAt, retryCount, lastAttemptAt
        case isLastSegment, uploadId, uploadedChunks
    }

    init(id: UUID, userId: String, convId: String, segmentIndex: Int, fileName: String,
         recordedAt: String, durationMs: Int, source: String, createdAt: Date,
         retryCount: Int, lastAttemptAt: Date?, isLastSegment: Bool,
         uploadId: String? = nil, uploadedChunks: Set<Int> = []) {
        self.id = id; self.userId = userId; self.convId = convId
        self.segmentIndex = segmentIndex; self.fileName = fileName
        self.recordedAt = recordedAt; self.durationMs = durationMs
        self.source = source; self.createdAt = createdAt
        self.retryCount = retryCount; self.lastAttemptAt = lastAttemptAt
        self.isLastSegment = isLastSegment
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
        isLastSegment = try c.decodeIfPresent(Bool.self, forKey: .isLastSegment) ?? true
        userId = try c.decodeIfPresent(String.self, forKey: .userId) ?? ""
        uploadId = try c.decodeIfPresent(String.self, forKey: .uploadId)
        uploadedChunks = try c.decodeIfPresent(Set<Int>.self, forKey: .uploadedChunks) ?? []
    }
}

// MARK: - Upload Error

private enum iPhoneUploadError: Error {
    case networkError(String)
    case authError
    case sessionValidationUnavailable
    case clientError(Int, String)
    case serverError(Int)
}

// MARK: - Upload Result

private enum UploadResult {
    case confirmed
    case chunkOnly
}

// MARK: - Upload Progress Delegate (iOS)

private class iPhoneUploadProgressDelegate: NSObject, URLSessionTaskDelegate {
    private let onProgress: (Int64, Int64) -> Void

    init(onProgress: @escaping (Int64, Int64) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        onProgress(totalBytesSent, totalBytesExpectedToSend)
    }
}

// MARK: - iPhoneVaultUploader

class iPhoneVaultUploader: ObservableObject {
    static let shared = iPhoneVaultUploader()

    private let logger = Logger(subsystem: "app.hemory", category: "iPhoneUploader")
    private let maxRetries = 10

    // MARK: - Published State

    @Published var pendingCount: Int = 0
    @Published var isUploading = false
    @Published private(set) var uploadProgress: Double = 0.0
    @Published private(set) var uploadSpeed: Double = 0.0
    @Published private(set) var currentUploadFileName: String? = nil
    @Published private(set) var isNetworkAvailable: Bool = false
    @Published private(set) var isWiFi: Bool = false
    @Published private(set) var pendingUploads: [PendingiPhoneUpload] = []
    var allowCellularOnce: Bool = false

    // MARK: - Internal State

    private var isProcessingQueue = false
    private var processingKeys: Set<String> = []
    private var retryWorkItem: DispatchWorkItem?
    private var uploadStartTime: Date?
    private var confirmedFileNames: Set<String> = []

    // Vault URL Resolution — 委托给 AuthManager.resolveVaultURL()

    // Network Monitor
    private var networkMonitor: NWPathMonitor?
    private let networkQueue = DispatchQueue(label: "app.hemory.iphone.uploader.network")
    private var isMonitoringNetwork = false

    // Sync throttle
    private var isSyncing = false
    private var lastSyncTime: Date?
    private let syncThrottleInterval: TimeInterval = 5.0

    // Upload session with progress delegate
    private lazy var uploadDelegate = iPhoneUploadProgressDelegate { [weak self] bytesSent, totalBytes in
        guard let self = self, totalBytes > 0 else { return }
        let now = Date()
        if let start = self.uploadStartTime {
            let elapsed = now.timeIntervalSince(start)
            let speed = elapsed > 0 ? Double(bytesSent) / elapsed : 0
            DispatchQueue.main.async {
                self.uploadSpeed = speed
            }
        }
    }

    private lazy var uploadSession: URLSession = {
        let config = NetworkLogInterceptor.configuration()
        config.timeoutIntervalForRequest = 120
        return URLSession(configuration: config, delegate: uploadDelegate, delegateQueue: nil)
    }()

    // MARK: - Queue File

    private var queueFileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("Hemory/iphone_upload_queue.json")
    }

    private var confirmedFileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("Hemory/iphone_confirmed_uploads.json")
    }

    // MARK: - Init

    init() {
        loadConfirmedFileNames()
        loadPendingUploads()
        observeAuthChanges()
        if !pendingUploads.isEmpty {
            startNetworkMonitoring()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.resumePendingUploadsIfNeeded(trigger: "init")
            }
        }
    }

    deinit {
        stopNetworkMonitoring()
    }

    // MARK: - Auth Change Listener

    private func observeAuthChanges() {
        NotificationCenter.default.addObserver(
            forName: .authSessionInvalidated, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            self.logger.warning("Auth invalidated, pausing queue")
            self.isProcessingQueue = false
        }
    }

    // MARK: - Public API

    func enqueueUpload(
        convId: String, segmentIndex: Int, fileName: String,
        recordedAt: Date, durationMs: Int, source: String = "iphone_recorded",
        isLastSegment: Bool = true
    ) {
        Task {
            guard let user = await AuthManager.shared.getCurrentUser() else {
                self.logger.warning("No current user, cannot enqueue upload")
                return
            }

            let formatter = ISO8601DateFormatter()
            let upload = PendingiPhoneUpload(
                id: UUID(), userId: user.id,
                convId: convId, segmentIndex: segmentIndex, fileName: fileName,
                recordedAt: formatter.string(from: recordedAt), durationMs: durationMs,
                source: source, createdAt: Date(), retryCount: 0, lastAttemptAt: nil,
                isLastSegment: isLastSegment
            )

            await MainActor.run {
                let key = upload.deduplicationKey
                if let idx = self.pendingUploads.firstIndex(where: { $0.deduplicationKey == key }) {
                    self.pendingUploads[idx] = upload
                    self.logger.info("Replaced existing upload for \(key)")
                } else {
                    self.pendingUploads.append(upload)
                    self.logger.info("Enqueued upload for \(key)")
                }

                iPhoneLogger.shared.info("上传入队: \(fileName), convId=\(convId), seg=\(segmentIndex), source=\(source)", category: "Upload")

                self.pendingCount = self.pendingUploads.count
                self.savePendingUploads()
                self.startNetworkMonitoring()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    self?.resumePendingUploadsIfNeeded(trigger: "enqueue")
                }
            }
        }
    }

    /// 生命周期兜底：确保有待上传文件时队列始终可被拉起（不依赖具体页面）
    func resumePendingUploadsIfNeeded(trigger: String = "manual") {
        guard pendingCount > 0 else { return }
        startNetworkMonitoring()
        if !isProcessingQueue {
            processQueue()
        }
        BackgroundTaskManager.shared.scheduleAudioUploadTask()
        logger.info("Resume upload queue: trigger=\(trigger), pending=\(self.pendingCount), processing=\(self.isProcessingQueue)")
    }

    func retryUpload(fileName: String) {
        if let index = pendingUploads.firstIndex(where: { $0.fileName == fileName }) {
            pendingUploads[index].retryCount = 0
            pendingUploads[index].lastAttemptAt = nil
            savePendingUploads()
            startNetworkMonitoring()
            processQueue()
        }
    }

    func forceRetryAll() {
        guard !isProcessingQueue else { return }

        let fm = FileManager.default
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let audioDir = docs.appendingPathComponent("Hemory/users/\(dirName)/audio/iphone")

        // Clean invalid items
        pendingUploads.removeAll { upload in
            let path = audioDir.appendingPathComponent(upload.fileName).path
            let exists = fm.fileExists(atPath: path)
            if !exists { logger.info("Purged missing file: \(upload.fileName)") }
            return !exists
        }

        // Deduplicate
        var seen = [String: Int]()
        var deduped = [PendingiPhoneUpload]()
        for upload in pendingUploads {
            let key = upload.deduplicationKey
            if let existing = seen[key] {
                if upload.createdAt > deduped[existing].createdAt { deduped[existing] = upload }
            } else {
                seen[key] = deduped.count
                deduped.append(upload)
            }
        }
        pendingUploads = deduped

        // Reset all
        for i in 0..<pendingUploads.count {
            pendingUploads[i].retryCount = 0
            pendingUploads[i].lastAttemptAt = nil
            pendingUploads[i].uploadId = nil
            pendingUploads[i].uploadedChunks = []
        }

        pendingCount = pendingUploads.count
        savePendingUploads()
        startNetworkMonitoring()
        isNetworkAvailable = true
        processQueue()
    }

    func finalizeConversation(convId: String, baseName: String) {
        if let idx = pendingUploads.lastIndex(where: { $0.convId == convId }) {
            pendingUploads[idx].retryCount = 0
            pendingUploads[idx].lastAttemptAt = nil
            savePendingUploads()
            processQueue()
            return
        }

        Task {
            guard let token = try? await AuthManager.shared.ensureValidToken(),
                  let user = await AuthManager.shared.getCurrentUser(),
                  let vaultURL = await getVaultURL() else { return }

            let url = URL(string: "\(vaultURL)/ingest/audio/\(user.id)/\(baseName)/finalize")!
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: [:])
            request.timeoutInterval = 30

            let (_, response) = try await URLSession.shared.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            self.logger.info("Finalize \(baseName): HTTP \(statusCode)")
        }
    }

    // MARK: - Vault URL Resolution (委托给 AuthManager)

    private func getVaultURL() async -> String? {
        await AuthManager.shared.resolveVaultURL()
    }

    private func invalidateResolvedURL() {
        Task { await AuthManager.shared.invalidateVaultURL() }
    }

    // MARK: - Network Monitoring (5.1-5.4)

    private func startNetworkMonitoring() {
        guard !isMonitoringNetwork else { return }
        isMonitoringNetwork = true

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self = self else { return }
                let wasAvailable = self.isNetworkAvailable
                let wasWiFi = self.isWiFi
                let nowAvailable = path.status == .satisfied
                let nowWiFi = !path.isExpensive

                self.isNetworkAvailable = nowAvailable
                self.isWiFi = nowWiFi

                // Reset cellular override when back on Wi-Fi
                if !wasWiFi && nowWiFi {
                    self.allowCellularOnce = false
                    self.logger.info("Wi-Fi restored (was cellular), resetting vault resolution")
                    Task { await AuthManager.shared.resetVaultResolution() }
                }

                if !wasAvailable && nowAvailable {
                    self.logger.info("Network restored (wifi=\(nowWiFi)), resetting vault resolution")
                    Task { await AuthManager.shared.resetVaultResolution() }

                    // Reset suspended items
                    var resetCount = 0
                    for i in 0..<self.pendingUploads.count {
                        if self.pendingUploads[i].retryCount >= self.maxRetries {
                            self.pendingUploads[i].retryCount = 0
                            self.pendingUploads[i].lastAttemptAt = nil
                            resetCount += 1
                        }
                    }
                    if resetCount > 0 { self.savePendingUploads() }

                    let wifiOnly = UserDefaults.standard.bool(forKey: "wifiOnlyUpload")
                    if wifiOnly && !nowWiFi && !self.allowCellularOnce {
                        self.logger.info("Network restored but cellular — Wi-Fi Only mode")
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
    }

    private func stopNetworkMonitoring() {
        guard isMonitoringNetwork else { return }
        networkMonitor?.cancel()
        networkMonitor = nil
        isMonitoringNetwork = false
    }

    // MARK: - Queue Processing (4.1-4.6)

    private func processQueue() {
        guard !isProcessingQueue else { return }
        guard isNetworkAvailable else {
            logger.info("processQueue skipped — network unavailable")
            return
        }

        let wifiOnly = UserDefaults.standard.bool(forKey: "wifiOnlyUpload")
        if wifiOnly && !isWiFi && !allowCellularOnce {
            logger.info("processQueue skipped — cellular (Wi-Fi only mode)")
            return
        }

        isProcessingQueue = true
        DispatchQueue.main.async { self.isUploading = true }
        processNextItem()
    }

    private func processNextItem() {
        let fm = FileManager.default
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let audioDir = docs.appendingPathComponent("Hemory/users/\(dirName)/audio/iphone")

        // Batch clean invalid items
        var indicesToRemove: [Int] = []
        var candidate: PendingiPhoneUpload? = nil

        for (index, upload) in pendingUploads.enumerated() {
            let key = upload.deduplicationKey
            if processingKeys.contains(key) { continue }

            let fileURL = audioDir.appendingPathComponent(upload.fileName)
            guard fm.fileExists(atPath: fileURL.path) else {
                indicesToRemove.append(index)
                continue
            }

            let attrs = try? fm.attributesOfItem(atPath: fileURL.path)
            let size = attrs?[.size] as? Int64 ?? 0
            guard size > 0 else {
                indicesToRemove.append(index)
                continue
            }

            // Check retry backoff
            if upload.retryCount > 0, upload.retryCount < maxRetries, let last = upload.lastAttemptAt {
                let backoff = min(pow(2.0, Double(upload.retryCount)), 300)
                if Date().timeIntervalSince(last) < backoff { continue }
            }
            if upload.retryCount >= maxRetries { continue }

            candidate = upload
            break
        }

        for index in indicesToRemove.reversed() {
            logger.info("Purged invalid: \(self.pendingUploads[index].fileName)")
            pendingUploads.remove(at: index)
        }
        if !indicesToRemove.isEmpty {
            pendingCount = pendingUploads.count
            savePendingUploads()
        }

        guard let upload = candidate else {
            finishProcessing()
            return
        }

        // Verify userId
        Task {
            guard let currentUser = await AuthManager.shared.getCurrentUser() else {
                await MainActor.run {
                    self.logger.warning("No logged in user, pausing queue")
                    self.finishProcessing()
                }
                return
            }

            if !upload.userId.isEmpty && currentUser.id != upload.userId {
                await MainActor.run {
                    self.logger.warning("User mismatch, removing: \(upload.fileName)")
                    self.pendingUploads.removeAll { $0.deduplicationKey == upload.deduplicationKey }
                    self.pendingCount = self.pendingUploads.count
                    self.savePendingUploads()
                    self.processNextItem()
                }
                return
            }

            await MainActor.run { self.doProcessItem(upload) }
        }
    }

    private func doProcessItem(_ upload: PendingiPhoneUpload) {
        let key = upload.deduplicationKey
        processingKeys.insert(key)

        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let fileURL = docs.appendingPathComponent("Hemory/users/\(dirName)/audio/iphone/\(upload.fileName)")

        currentUploadFileName = upload.fileName
        uploadProgress = 0
        uploadSpeed = 0
        uploadStartTime = Date()

        Task {
            do {
                let result = try await uploadToVault(upload: upload, fileURL: fileURL)

                await MainActor.run {
                    self.processingKeys.remove(key)
                    self.markFileConfirmed(upload.fileName)
                    self.pendingUploads.removeAll { $0.deduplicationKey == key }
                    self.pendingCount = self.pendingUploads.count
                    self.savePendingUploads()
                    self.currentUploadFileName = nil
                    self.uploadProgress = 0
                    self.uploadSpeed = 0

                    self.logger.info("Upload success: \(upload.fileName) (\(result == .confirmed ? "confirmed" : "chunkOnly"))")
                    iPhoneLogger.shared.info("上传成功: \(upload.fileName)", category: "Upload")

                    self.processNextItem()
                }
            } catch let error as iPhoneUploadError {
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

    private func finishProcessing() {
        isProcessingQueue = false
        isUploading = false
        currentUploadFileName = nil
        uploadProgress = 0
        uploadSpeed = 0
        pendingCount = pendingUploads.count
        allowCellularOnce = false

        if pendingUploads.isEmpty {
            stopNetworkMonitoring()
        } else {
            // 还有待上传项时调度后台任务继续
            BackgroundTaskManager.shared.scheduleAudioUploadTask()
            scheduleNextRetry()
        }
    }

    // MARK: - Chunked Upload (3.1-3.8)

    private func uploadToVault(upload: PendingiPhoneUpload, fileURL: URL) async throws -> UploadResult {
        // 1. Get token
        var token: String
        do {
            token = try await AuthManager.shared.ensureValidToken()
        } catch {
            throw iPhoneUploadError.authError
        }

        // 2. Verify user
        guard let currentUser = await AuthManager.shared.getCurrentUser() else {
            throw iPhoneUploadError.authError
        }
        if !upload.userId.isEmpty && currentUser.id != upload.userId {
            throw iPhoneUploadError.authError
        }

        // 3. Get vault URL
        guard let vaultURL = await getVaultURL() else {
            throw iPhoneUploadError.networkError("No vault endpoint")
        }

        // 4. File info + CRC32
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        guard let fileSize = fileAttrs[.size] as? Int64 else {
            throw iPhoneUploadError.networkError("Cannot get file size")
        }

        let fileCRC32 = try CRC32.calculate(at: fileURL)
        let fileCRC32Hex = String(format: "%08x", fileCRC32)

        // 动态 chunk 策略：LAN 用 2MB，WAN 用 512KB
        let isLAN = await AuthManager.shared.isResolvedLAN
        let chunkSize = isLAN ? (2 * 1024 * 1024) : (512 * 1024)
        let totalChunks = (Int(fileSize) + chunkSize - 1) / chunkSize
        logger.info("Chunked upload: \(upload.fileName), \(fileSize) bytes, \(totalChunks) chunks (chunkSize=\(chunkSize / 1024)KB, \(isLAN ? "LAN" : "WAN")), crc32=\(fileCRC32Hex)")

        // 5. Init upload session (or resume)
        var uploadId = upload.uploadId
        var uploadedChunks = upload.uploadedChunks

        if uploadId == nil {
            let initBody: [String: Any] = [
                "user_id": currentUser.id,
                "base_name": upload.baseName,
                "segment_index": upload.segmentIndex,
                "recorded_at": upload.recordedAt,
                "duration_ms": upload.durationMs,
                "source": upload.source,
                "total_size": Int(fileSize),
                "file_crc32": fileCRC32Hex,
            ]

            let (initData, initResponse) = try await jsonRequest(
                url: "\(vaultURL)/ingest/audio/init", method: "POST", body: initBody, token: token
            )
            let initStatus = (initResponse as? HTTPURLResponse)?.statusCode ?? 0

            if initStatus == 401 {
                token = try await AuthManager.shared.ensureValidToken()
                let (retryData, retryResp) = try await jsonRequest(
                    url: "\(vaultURL)/ingest/audio/init", method: "POST", body: initBody, token: token
                )
                let retryStatus = (retryResp as? HTTPURLResponse)?.statusCode ?? 0
                guard retryStatus >= 200 && retryStatus < 300 else { throw iPhoneUploadError.authError }
                guard let parsed = try? JSONSerialization.jsonObject(with: retryData) as? [String: Any],
                      let uid = parsed["upload_id"] as? String else {
                    throw iPhoneUploadError.networkError("Invalid init response")
                }
                uploadId = uid
            } else {
                try handleHTTPStatus(initStatus, data: initData)
                guard let parsed = try? JSONSerialization.jsonObject(with: initData) as? [String: Any],
                      let uid = parsed["upload_id"] as? String else {
                    throw iPhoneUploadError.networkError("Invalid init response")
                }
                uploadId = uid
            }

            uploadedChunks = []

            // Persist uploadId immediately
            await MainActor.run {
                if let index = self.pendingUploads.firstIndex(where: { $0.deduplicationKey == upload.deduplicationKey }) {
                    self.pendingUploads[index].uploadId = uploadId
                    self.pendingUploads[index].uploadedChunks = []
                    self.savePendingUploads()
                }
            }

            logger.info("Upload session created: \(uploadId!)")
        } else {
            logger.info("Resuming session: \(uploadId!), \(uploadedChunks.count)/\(totalChunks) chunks done")
        }

        guard let activeUploadId = uploadId else {
            throw iPhoneUploadError.networkError("Failed to get upload_id")
        }

        // 6. Upload chunks
        guard let fileHandle = try? FileHandle(forReadingFrom: fileURL) else {
            throw iPhoneUploadError.networkError("Cannot open file")
        }
        defer { try? fileHandle.close() }

        var newChunkCount = 0
        for chunkIndex in 0..<totalChunks {
            if uploadedChunks.contains(chunkIndex) { continue }

            let (body, boundary): (Data, String) = try autoreleasepool {
                let start = Int64(chunkIndex * chunkSize)
                let end = min(start + Int64(chunkSize), fileSize)
                let length = Int(end - start)

                try fileHandle.seek(toOffset: UInt64(start))
                guard let chunkData = try fileHandle.read(upToCount: length) else {
                    throw iPhoneUploadError.networkError("Failed to read chunk \(chunkIndex)")
                }

                let chunkCRC32 = CRC32.calculate(data: chunkData)
                let chunkCRC32Hex = String(format: "%08x", chunkCRC32)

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
                buf.append("\r\n--\(bnd)--\r\n".data(using: .utf8)!)

                return (buf, bnd)
            }

            var request = URLRequest(url: URL(string: "\(vaultURL)/ingest/audio/chunk")!)
            request.httpMethod = "PUT"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            request.timeoutInterval = 60

            let (respData, response) = try await uploadSession.upload(for: request, from: body)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0

            if status == 401 {
                token = try await AuthManager.shared.ensureValidToken()
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                let (retryData, retryResp) = try await uploadSession.upload(for: request, from: body)
                let retryStatus = (retryResp as? HTTPURLResponse)?.statusCode ?? 0
                if retryStatus == 401 { throw iPhoneUploadError.authError }
                try handleHTTPStatus(retryStatus, data: retryData)
            } else {
                try handleHTTPStatus(status, data: respData)
            }

            uploadedChunks.insert(chunkIndex)
            newChunkCount += 1

            // 减少 MainActor 切换频率：每 5 个 chunk 或最后一个 chunk 才更新 UI
            let isLastChunk = uploadedChunks.count == totalChunks
            if newChunkCount % 5 == 0 || isLastChunk {
                await MainActor.run {
                    if let index = self.pendingUploads.firstIndex(where: { $0.deduplicationKey == upload.deduplicationKey }) {
                        self.pendingUploads[index].uploadedChunks = uploadedChunks
                        if newChunkCount % 5 == 0 || isLastChunk {
                            self.savePendingUploads()
                        }
                    }
                    let progress = Double(uploadedChunks.count) / Double(totalChunks)
                    self.uploadProgress = progress
                    if let start = self.uploadStartTime {
                        let elapsed = Date().timeIntervalSince(start)
                        let bytes = uploadedChunks.count * chunkSize
                        self.uploadSpeed = elapsed > 0 ? Double(bytes) / elapsed : 0
                    }
                }
            }
        }

        logger.info("All chunks uploaded: \(newChunkCount) new, \(uploadedChunks.count) total")

        // 7. Complete
        let completeBody: [String: Any] = [
            "upload_id": activeUploadId,
            "file_crc32": fileCRC32Hex,
        ]

        let (completeData, completeResponse) = try await jsonRequest(
            url: "\(vaultURL)/ingest/audio/complete", method: "POST", body: completeBody, token: token
        )
        let completeStatus = (completeResponse as? HTTPURLResponse)?.statusCode ?? 0

        if completeStatus == 401 {
            token = try await AuthManager.shared.ensureValidToken()
            let (retryData, retryResp) = try await jsonRequest(
                url: "\(vaultURL)/ingest/audio/complete", method: "POST", body: completeBody, token: token
            )
            let retryStatus = (retryResp as? HTTPURLResponse)?.statusCode ?? 0
            if retryStatus == 401 { throw iPhoneUploadError.authError }
            try handleHTTPStatus(retryStatus, data: retryData)
        } else {
            try handleHTTPStatus(completeStatus, data: completeData)
        }

        logger.info("Chunked upload complete ✅ (\(totalChunks) chunks, \(fileSize) bytes)")

        // 8. Finalize (only for last segment)
        guard upload.isLastSegment else { return .chunkOnly }

        let (finalizeData, finalizeResponse) = try await jsonRequest(
            url: "\(vaultURL)/ingest/audio/\(currentUser.id)/\(upload.baseName)/finalize",
            method: "POST", body: [:], token: token
        )
        let finalizeStatus = (finalizeResponse as? HTTPURLResponse)?.statusCode ?? 0

        if finalizeStatus == 401 {
            token = try await AuthManager.shared.ensureValidToken()
            let (retryData, retryResp) = try await jsonRequest(
                url: "\(vaultURL)/ingest/audio/\(currentUser.id)/\(upload.baseName)/finalize",
                method: "POST", body: [:], token: token
            )
            let retryStatus = (retryResp as? HTTPURLResponse)?.statusCode ?? 0
            if retryStatus == 401 { throw iPhoneUploadError.authError }
            try handleHTTPStatus(retryStatus, data: retryData)
        } else {
            try handleHTTPStatus(finalizeStatus, data: finalizeData)
        }

        logger.info("Finalized ✅")
        return .confirmed
    }

    // MARK: - HTTP Helpers

    private func jsonRequest(url: String, method: String, body: [String: Any], token: String) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 30
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await URLSession.shared.data(for: request)
    }

    private func handleHTTPStatus(_ statusCode: Int, data: Data) throws {
        let body = String(data: data.prefix(500), encoding: .utf8) ?? ""
        switch statusCode {
        case 200...299: return
        case 401: throw iPhoneUploadError.authError
        case 502, 504: throw iPhoneUploadError.networkError("Gateway error \(statusCode)")
        case 503:
            if body.contains("SESSION_VALIDATION_UNAVAILABLE") {
                throw iPhoneUploadError.sessionValidationUnavailable
            }
            throw iPhoneUploadError.serverError(statusCode)
        case 400, 403, 404, 422:
            throw iPhoneUploadError.clientError(statusCode, body)
        default:
            throw iPhoneUploadError.serverError(statusCode)
        }
    }

    // MARK: - Error Handling (4.3-4.5)

    @MainActor
    private func handleUploadError(_ error: iPhoneUploadError, for upload: PendingiPhoneUpload) {
        currentUploadFileName = nil
        uploadProgress = 0
        uploadSpeed = 0
        invalidateResolvedURL()

        if !isNetworkAvailable {
            isProcessingQueue = false
            isUploading = false
            return
        }

        let key = upload.deduplicationKey

        switch error {
        case .clientError(let code, _):
            // 404: upload session lost on server restart — clear and retry
            if code == 404 && upload.uploadId != nil {
                guard let index = pendingUploads.firstIndex(where: { $0.deduplicationKey == key }) else {
                    finishProcessing(); return
                }
                pendingUploads[index].uploadId = nil
                pendingUploads[index].uploadedChunks = []
                pendingUploads[index].retryCount += 1
                pendingUploads[index].lastAttemptAt = Date()
                savePendingUploads()

                if pendingUploads[index].retryCount >= maxRetries {
                    iPhoneLogger.shared.error("上传达到最大重试: \(upload.fileName)", category: "Upload")
                    finishProcessing()
                } else {
                    isProcessingQueue = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                        self?.processQueue()
                    }
                }
                return
            }

            // Other 4xx: unrecoverable — mark as failed, keep in queue
            logger.error("Client error \(code) for \(key)")
            iPhoneLogger.shared.error("上传不可恢复错误: \(upload.fileName), HTTP \(code)", category: "Upload")
            if let index = pendingUploads.firstIndex(where: { $0.deduplicationKey == key }) {
                pendingUploads[index].retryCount = maxRetries
            }
            savePendingUploads()
            processNextItem()

        case .authError:
            logger.error("Auth error, pausing queue")
            finishProcessing()

        case .sessionValidationUnavailable:
            guard let index = pendingUploads.firstIndex(where: { $0.deduplicationKey == key }) else {
                finishProcessing(); return
            }
            pendingUploads[index].retryCount += 1
            pendingUploads[index].lastAttemptAt = Date()
            savePendingUploads()
            let delay = min(5.0 * pow(2.0, Double(pendingUploads[index].retryCount - 1)), 300.0)
            isProcessingQueue = false
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.processQueue()
            }

        case .networkError, .serverError:
            guard let index = pendingUploads.firstIndex(where: { $0.deduplicationKey == key }) else {
                finishProcessing(); return
            }
            pendingUploads[index].retryCount += 1
            pendingUploads[index].lastAttemptAt = Date()
            savePendingUploads()

            if pendingUploads[index].retryCount >= maxRetries {
                iPhoneLogger.shared.error("上传暂停（最大重试）: \(upload.fileName)", category: "Upload")
                finishProcessing()
            } else {
                let delay = min(pow(2.0, Double(pendingUploads[index].retryCount - 1)), 300.0)
                isProcessingQueue = false
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.processQueue()
                }
            }
        }
    }

    // MARK: - Retry Scheduling

    private func scheduleNextRetry() {
        retryWorkItem?.cancel()
        let now = Date()
        var soonest: TimeInterval = .greatestFiniteMagnitude

        for upload in pendingUploads {
            guard upload.retryCount > 0, upload.retryCount < maxRetries,
                  let last = upload.lastAttemptAt else { continue }
            let backoff = min(pow(2.0, Double(upload.retryCount)), 300)
            let nextRetry = last.addingTimeInterval(backoff)
            let delay = nextRetry.timeIntervalSince(now)
            soonest = min(soonest, max(delay, 0))
        }

        guard soonest < .greatestFiniteMagnitude else { return }

        let work = DispatchWorkItem { [weak self] in self?.processQueue() }
        retryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + soonest, execute: work)
    }

    // MARK: - Sync Upload Status (7.1-7.3)

    @discardableResult
    func syncUploadStatus() async -> (synced: Int, requeued: Int) {
        let shouldProceed = await MainActor.run { () -> Bool in
            guard !self.isSyncing else { return false }
            if let last = self.lastSyncTime, Date().timeIntervalSince(last) < self.syncThrottleInterval {
                return false
            }
            self.isSyncing = true
            return true
        }
        guard shouldProceed else { return (0, 0) }
        defer { Task { @MainActor in self.isSyncing = false } }

        guard let token = try? await AuthManager.shared.ensureValidToken(),
              let vaultURL = await getVaultURL() else { return (0, 0) }

        // Fetch server segments
        let serverFileNames: Set<String>
        do {
            var request = URLRequest(url: URL(string: "\(vaultURL)/ingest/audio/segments")!)
            request.httpMethod = "GET"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.timeoutInterval = 30

            let (data, response) = try await URLSession.shared.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard statusCode >= 200 && statusCode < 300 else { return (0, 0) }

            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let segments = json["segments"] as? [[String: Any]] else { return (0, 0) }

            serverFileNames = Set(segments.compactMap { $0["file_name"] as? String })
        } catch {
            return (0, 0)
        }

        var synced = 0
        var requeued = 0

        await MainActor.run {
            let pendingFileNames = Set(self.pendingUploads.map { $0.fileName })

            // Server has it but still in local queue → remove from queue
            var toRemove = Set<String>()
            for upload in self.pendingUploads {
                if serverFileNames.contains(upload.fileName) {
                    toRemove.insert(upload.fileName)
                    synced += 1
                }
            }
            if !toRemove.isEmpty {
                self.pendingUploads.removeAll { toRemove.contains($0.fileName) }
                self.pendingCount = self.pendingUploads.count
                self.savePendingUploads()
            }

            self.lastSyncTime = Date()
        }

        logger.info("syncUploadStatus done — synced=\(synced), requeued=\(requeued)")
        return (synced, requeued)
    }

    // MARK: - Persistence

    private func savePendingUploads() {
        do {
            let encoder = JSONEncoder()
            let data = try encoder.encode(pendingUploads)
            let dir = queueFileURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: queueFileURL, options: .atomic)
        } catch {
            logger.error("Failed to save pending uploads: \(error)")
        }
    }

    private func loadPendingUploads() {
        guard let data = try? Data(contentsOf: queueFileURL),
              var uploads = try? JSONDecoder().decode([PendingiPhoneUpload].self, from: data) else { return }

        // Migrate legacy items without userId
        Task {
            var needsSave = false
            if let currentUser = await AuthManager.shared.getCurrentUser() {
                let userId = currentUser.id

                for i in 0..<uploads.count {
                    if uploads[i].userId.isEmpty {
                        uploads[i].userId = userId
                        needsSave = true
                    }
                }

                // Remove items from different user
                let before = uploads.count
                uploads = uploads.filter { $0.userId.isEmpty || $0.userId == userId }
                if uploads.count != before { needsSave = true }

                // Reset suspended items on app restart
                for i in 0..<uploads.count {
                    if uploads[i].retryCount >= self.maxRetries {
                        uploads[i].retryCount = 0
                        uploads[i].lastAttemptAt = nil
                        needsSave = true
                    }
                }
            }

            await MainActor.run {
                self.pendingUploads = uploads
                self.pendingCount = uploads.count
                if needsSave { self.savePendingUploads() }
                if !uploads.isEmpty {
                    self.startNetworkMonitoring()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                        self?.resumePendingUploadsIfNeeded(trigger: "loadPendingUploads")
                    }
                }
            }
        }
    }

    // MARK: - Confirmed Uploads Persistence

    private func saveConfirmedFileNames() {
        do {
            let data = try JSONEncoder().encode(Array(confirmedFileNames))
            let dir = confirmedFileURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: confirmedFileURL, options: .atomic)
        } catch {
            logger.error("Failed to save confirmed uploads: \(error)")
        }
    }

    private func loadConfirmedFileNames() {
        guard let data = try? Data(contentsOf: confirmedFileURL),
              let names = try? JSONDecoder().decode([String].self, from: data) else { return }
        confirmedFileNames = Set(names)
    }

    private func markFileConfirmed(_ fileName: String) {
        confirmedFileNames.insert(fileName)
        saveConfirmedFileNames()
    }

    // MARK: - Upload Status Helpers (for UI)

    enum UploadStatusForUI {
        case pending
        case uploading
        case uploaded
        case failed
    }

    var isQueueProcessing: Bool {
        isProcessingQueue
    }

    func uploadStatus(for fileName: String) -> UploadStatusForUI {
        if let upload = pendingUploads.first(where: { $0.fileName == fileName }) {
            if upload.retryCount >= maxRetries { return .failed }
            if currentUploadFileName == fileName { return .uploading }
            return .pending
        }
        if confirmedFileNames.contains(fileName) { return .uploaded }
        return .pending
    }

    static func formatSpeed(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1_048_576 {
            return "\(Int(bytesPerSec / 1024)) KB/s"
        } else {
            return String(format: "%.1f MB/s", bytesPerSec / 1_048_576)
        }
    }
}
