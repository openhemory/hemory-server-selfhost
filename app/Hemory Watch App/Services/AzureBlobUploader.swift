//
//  AzureBlobUploader.swift
//  Hemory Watch App
//
//  Azure Blob Storage 上传服务
//  使用 REST API + Shared Key 认证
//  支持边录制边上传，每15分钟上传一个segment
//  支持离线缓存和网络恢复后自动上传
//
//  设计说明：
//  - 不创建独立录音器（避免与主录音器冲突）
//  - 通过定时器触发 segment 切分回调
//  - 由 RecordingViewModel 负责实际的录音切分
//  - 本服务负责上传切分后的文件
//

import Foundation
import CryptoKit
import Network

class AzureBlobUploader: ObservableObject {
    static let shared = AzureBlobUploader()
    
    // MARK: - Azure 配置
    
    private let storageAccountName = "hemorys3"
    private let containerName = "watch"
    private let accessKey = "NWVPaYRIBZOSaGwCwjRocmN/rXvvnYvEfTJaNjyQCp+YjnuMLpU9VGpFZRXwiBWgelhXI3Hmq4uK+AStpG68OQ=="
    
    private var baseURL: String {
        "https://\(storageAccountName).blob.core.windows.net/\(containerName)"
    }
    
    // MARK: - Segment 上传配置
    
    let segmentDurationSeconds: TimeInterval = 900.0  // 15分钟一个segment
    private var segmentTimer: DispatchSourceTimer?
    private let segmentTimerQueue = DispatchQueue(label: "app.hemory.segmenttimer")
    private var currentBaseFileName: String?
    private var isStreamingActive: Bool = false
    
    /// segment 切分回调，由 RecordingViewModel 设置
    var onSegmentRotate: (() -> Void)?
    
    // MARK: - 网络状态监控
    
    private let networkMonitor = NWPathMonitor()
    private let networkQueue = DispatchQueue(label: "app.hemory.network")
    @Published private(set) var isNetworkAvailable: Bool = false  // 默认 false，等待实际检测
    
    // MARK: - 离线缓存队列
    
    private var pendingUploads: [PendingUpload] = []
    private let pendingUploadsURL: URL = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pending_uploads")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("pending_queue.json")
    }()
    private var isProcessingPendingUploads = false
    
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
    
    private init() {
        loadPendingUploads()
        startNetworkMonitoring()
    }
    
    deinit {
        networkMonitor.cancel()
    }
    
    // MARK: - 网络监控
    
    private func startNetworkMonitoring() {
        networkMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                let wasAvailable = self?.isNetworkAvailable ?? false
                let nowAvailable = path.status == .satisfied
                self?.isNetworkAvailable = nowAvailable
                
                LogManager.shared.info(.network, "Network status: \(nowAvailable ? "available" : "unavailable")")
                
                // 网络恢复时，处理待上传队列
                if !wasAvailable && nowAvailable {
                    LogManager.shared.info(.network, "Network restored, processing pending uploads...")
                    self?.processPendingUploads()
                }
            }
        }
        networkMonitor.start(queue: networkQueue)
        
        // 立即获取当前网络状态
        let currentPath = networkMonitor.currentPath
        DispatchQueue.main.async { [weak self] in
            self?.isNetworkAvailable = currentPath.status == .satisfied
            LogManager.shared.info(.network, "Initial network status: \(currentPath.status == .satisfied ? "available" : "unavailable")")
        }
    }
    
    // MARK: - 离线缓存管理
    
    /// 待上传项
    struct PendingUpload: Codable {
        let id: UUID
        let blobName: String
        let localPath: String
        let fileSize: Int64
        let createdAt: Date
        var retryCount: Int
        var lastAttemptAt: Date?
        
        static let maxRetries = 10
    }
    
    private func loadPendingUploads() {
        guard FileManager.default.fileExists(atPath: pendingUploadsURL.path) else { return }
        
        do {
            let data = try Data(contentsOf: pendingUploadsURL)
            pendingUploads = try JSONDecoder().decode([PendingUpload].self, from: data)
            pendingSegments = pendingUploads.count
            LogManager.shared.info(.azure, "Loaded \(pendingUploads.count) pending uploads")
            
            // 清理已不存在的文件
            cleanupOrphanedPendingUploads()
            
            // 启动时如果有待上传且网络可用，尝试处理
            if !pendingUploads.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                    self?.processPendingUploads()
                }
            }
        } catch {
            LogManager.shared.error(.azure, "Failed to load pending uploads: \(error)")
            pendingUploads = []
        }
    }
    
    private func savePendingUploads() {
        do {
            let data = try JSONEncoder().encode(pendingUploads)
            try data.write(to: pendingUploadsURL, options: .atomic)
            DispatchQueue.main.async {
                self.pendingSegments = self.pendingUploads.count
            }
        } catch {
            LogManager.shared.error(.azure, "Failed to save pending uploads: \(error)")
        }
    }
    
    private func cleanupOrphanedPendingUploads() {
        let originalCount = pendingUploads.count
        pendingUploads = pendingUploads.filter { upload in
            let exists = FileManager.default.fileExists(atPath: upload.localPath)
            if !exists {
                LogManager.shared.warning(.azure, "Removing orphaned pending upload: \(upload.blobName)")
            }
            return exists
        }
        
        if pendingUploads.count < originalCount {
            savePendingUploads()
        }
    }
    
    private func addToPendingQueue(blobName: String, localPath: String, fileSize: Int64) {
        // 检查是否已存在，如果存在则更新重试计数
        if let existingIndex = pendingUploads.firstIndex(where: { $0.blobName == blobName }) {
            pendingUploads[existingIndex].retryCount += 1
            pendingUploads[existingIndex].lastAttemptAt = Date()
            // 更新本地路径（可能文件位置变化）
            pendingUploads[existingIndex] = PendingUpload(
                id: pendingUploads[existingIndex].id,
                blobName: blobName,
                localPath: localPath,
                fileSize: fileSize,
                createdAt: pendingUploads[existingIndex].createdAt,
                retryCount: pendingUploads[existingIndex].retryCount,
                lastAttemptAt: Date()
            )
            savePendingUploads()
            LogManager.shared.debug(.azure, "Updated pending queue item: \(blobName), retryCount: \(pendingUploads[existingIndex].retryCount)")
            return
        }
        
        let pending = PendingUpload(
            id: UUID(),
            blobName: blobName,
            localPath: localPath,
            fileSize: fileSize,
            createdAt: Date(),
            retryCount: 0,
            lastAttemptAt: nil
        )
        
        pendingUploads.append(pending)
        savePendingUploads()
        LogManager.shared.info(.azure, "Added to pending queue: \(blobName)")
    }
    
    private func removeFromPendingQueue(blobName: String) {
        pendingUploads.removeAll { $0.blobName == blobName }
        savePendingUploads()
    }
    
    /// 处理待上传队列（网络恢复时调用）
    func processPendingUploads() {
        guard !isProcessingPendingUploads else { return }
        guard isNetworkAvailable else {
            LogManager.shared.debug(.azure, "Network unavailable, skipping pending uploads")
            return
        }
        guard !pendingUploads.isEmpty else {
            LogManager.shared.debug(.azure, "No pending uploads")
            return
        }
        
        isProcessingPendingUploads = true
        LogManager.shared.info(.azure, "Processing \(pendingUploads.count) pending uploads...")
        
        Task {
            // 复制一份避免遍历时修改
            let uploadsToProcess = pendingUploads
            var successCount = 0
            var failedCount = 0
            var removedCount = 0
            
            for upload in uploadsToProcess {
                guard isNetworkAvailable else {
                    LogManager.shared.warning(.azure, "Network lost during processing, stopping")
                    break
                }
                
                // 检查重试次数，超过最大次数则移除
                guard upload.retryCount < PendingUpload.maxRetries else {
                    LogManager.shared.error(.azure, "Max retries (\(PendingUpload.maxRetries)) exceeded, removing: \(upload.blobName)")
                    try? FileManager.default.removeItem(atPath: upload.localPath)
                    removeFromPendingQueue(blobName: upload.blobName)
                    removedCount += 1
                    continue
                }
                
                // 检查文件是否存在
                guard FileManager.default.fileExists(atPath: upload.localPath) else {
                    LogManager.shared.warning(.azure, "File not found, removing from queue: \(upload.localPath)")
                    removeFromPendingQueue(blobName: upload.blobName)
                    removedCount += 1
                    continue
                }
                
                // 检查文件可读性
                guard FileManager.default.isReadableFile(atPath: upload.localPath) else {
                    LogManager.shared.warning(.azure, "File not readable, removing from queue: \(upload.localPath)")
                    removeFromPendingQueue(blobName: upload.blobName)
                    removedCount += 1
                    continue
                }
                
                do {
                    let fileData = try Data(contentsOf: URL(fileURLWithPath: upload.localPath))
                    LogManager.shared.info(.azure, "Retrying upload (\(upload.retryCount + 1)/\(PendingUpload.maxRetries)): \(upload.blobName) (\(fileData.count) bytes)")
                    
                    let success = try await uploadBlob(data: fileData, blobName: upload.blobName)
                    
                    if success {
                        LogManager.shared.info(.azure, "Pending upload succeeded: \(upload.blobName)")
                        
                        // 上传成功，删除本地文件和队列项
                        try? FileManager.default.removeItem(atPath: upload.localPath)
                        removeFromPendingQueue(blobName: upload.blobName)
                        successCount += 1
                        
                        await MainActor.run {
                            self.uploadedSegments += 1
                        }
                    }
                } catch {
                    LogManager.shared.error(.azure, "Pending upload failed: \(upload.blobName) - \(error.localizedDescription)")
                    failedCount += 1
                    
                    // 更新重试计数
                    if let idx = pendingUploads.firstIndex(where: { $0.id == upload.id }) {
                        pendingUploads[idx].retryCount += 1
                        pendingUploads[idx].lastAttemptAt = Date()
                        savePendingUploads()
                    }
                }
                
                // 短暂延迟，避免过于频繁的请求
                try? await Task.sleep(nanoseconds: 500_000_000) // 0.5s
            }
            
            isProcessingPendingUploads = false
            LogManager.shared.info(.azure, "Finished processing pending uploads - success: \(successCount), failed: \(failedCount), removed: \(removedCount), remaining: \(pendingUploads.count)")
        }
    }
    
    // MARK: - 流式上传控制
    
    /// 开始流式上传会话（录音开始时调用）
    func startStreamingUpload(baseFileName: String) {
        guard !isStreamingActive else { return }
        
        isStreamingActive = true
        currentBaseFileName = baseFileName.replacingOccurrences(of: ".m4a", with: "")
        uploadedSegments = 0
        
        LogManager.shared.info(.azure, "Starting streaming session for: \(baseFileName)")
        LogManager.shared.info(.azure, "Segment duration: \(Int(segmentDurationSeconds))s (\(Int(segmentDurationSeconds / 60)) minutes)")
        LogManager.shared.info(.azure, "Network available: \(isNetworkAvailable)")
        
        // 使用 DispatchSourceTimer 替代 Timer，确保后台也能触发
        let timer = DispatchSource.makeTimerSource(queue: segmentTimerQueue)
        timer.schedule(deadline: .now() + segmentDurationSeconds, repeating: segmentDurationSeconds)
        timer.setEventHandler { [weak self] in
            DispatchQueue.main.async {
                self?.triggerSegmentRotation()
            }
        }
        timer.resume()
        segmentTimer = timer
        
        LogManager.shared.info(.azure, "Segment timer started")
    }
    
    /// 停止流式上传会话（录音结束时调用）
    func stopStreamingUpload() {
        guard isStreamingActive else { return }
        
        LogManager.shared.info(.azure, "Stopping streaming session")
        
        segmentTimer?.cancel()
        segmentTimer = nil
        
        isStreamingActive = false
        currentBaseFileName = nil
        
        // 如果有待上传的，尝试处理
        if !pendingUploads.isEmpty && isNetworkAvailable {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.processPendingUploads()
            }
        }
    }
    
    /// 触发 segment 切分（由定时器调用）
    private func triggerSegmentRotation() {
        LogManager.shared.info(.azure, "Triggering segment rotation")
        onSegmentRotate?()
    }
    
    // MARK: - 上传 Segment 文件
    
    /// 上传已完成的 segment 文件（由 RecordingViewModel 调用）
    func uploadSegmentFile(fileURL: URL, segmentIndex: Int) {
        let blobName = fileURL.lastPathComponent
        
        Task {
            // 校验文件存在性
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                LogManager.shared.error(.azure, "Segment file not found, cannot upload: \(fileURL.path)")
                await MainActor.run {
                    self.status = .failed(error: "File not found")
                }
                return
            }
            
            // 校验文件可读性
            guard FileManager.default.isReadableFile(atPath: fileURL.path) else {
                LogManager.shared.error(.azure, "Segment file not readable: \(fileURL.path)")
                await MainActor.run {
                    self.status = .failed(error: "File not readable")
                }
                return
            }
            
            // 校验文件大小
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
                  let fileSize = attrs[.size] as? Int64,
                  fileSize > 0 else {
                LogManager.shared.error(.azure, "Segment file is empty or cannot get size: \(fileURL.path)")
                await MainActor.run {
                    self.status = .failed(error: "File is empty")
                }
                return
            }
            
            do {
                let fileData = try Data(contentsOf: fileURL)
                
                LogManager.shared.info(.azure, "Uploading segment \(segmentIndex): \(blobName) (\(fileData.count) bytes)")
                
                // 直接尝试上传，不依赖网络状态检测（watchOS 后台网络状态可能不准确）
                let success = try await uploadBlob(data: fileData, blobName: blobName)
                
                if success {
                    await MainActor.run {
                        self.uploadedSegments += 1
                        self.status = .success
                    }
                    LogManager.shared.info(.azure, "Segment \(segmentIndex) uploaded successfully")
                    
                    // 上传成功后删除本地快照文件
                    try? FileManager.default.removeItem(at: fileURL)
                }
            } catch {
                LogManager.shared.error(.azure, "Segment \(segmentIndex) upload failed: \(error.localizedDescription)")
                
                // 上传失败，加入待上传队列
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int64) ?? 0
                    addToPendingQueue(blobName: blobName, localPath: fileURL.path, fileSize: fileSize)
                    await MainActor.run {
                        self.status = .failed(error: error.localizedDescription)
                    }
                } else {
                    LogManager.shared.error(.azure, "Segment file disappeared during upload: \(fileURL.path)")
                }
            }
        }
    }
    
    // MARK: - 上传方法
    
    /// 上传录音文件到 Azure Blob Storage（录音完成后调用）
    func uploadRecording(_ recording: Recording) async -> Bool {
        let storage = StorageManager.shared
        let fileURL = storage.recordingURL(for: recording.fileName)
        
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            LogManager.shared.error(.azure, "File not found: \(recording.fileName)")
            status = .failed(error: "File not found")
            return false
        }
        
        do {
            let fileData = try Data(contentsOf: fileURL)
            let blobName = recording.fileName
            
            LogManager.shared.info(.azure, "Starting upload: \(blobName) (\(fileData.count) bytes)")
            status = .uploading(progress: 0)
            
            let success = try await uploadBlob(data: fileData, blobName: blobName)
            
            if success {
                LogManager.shared.info(.azure, "Upload successful: \(blobName)")
                status = .success
                return true
            } else {
                LogManager.shared.error(.azure, "Upload failed: \(blobName)")
                status = .failed(error: "Upload failed")
                return false
            }
        } catch {
            LogManager.shared.error(.azure, "Upload error: \(error.localizedDescription)")
            status = .failed(error: error.localizedDescription)
            return false
        }
    }
    
    /// 上传数据到 Azure Blob
    func uploadBlob(data: Data, blobName: String) async throws -> Bool {
        let urlString = "\(baseURL)/\(blobName)"
        guard let url = URL(string: urlString) else {
            throw AzureUploadError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.httpBody = data
        
        // 设置必要的 headers
        let date = rfc1123Date()
        let contentLength = String(data.count)
        let contentType = "audio/mp4"
        
        request.setValue(contentLength, forHTTPHeaderField: "Content-Length")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("BlockBlob", forHTTPHeaderField: "x-ms-blob-type")
        request.setValue(date, forHTTPHeaderField: "x-ms-date")
        request.setValue("2021-06-08", forHTTPHeaderField: "x-ms-version")
        
        // 生成授权签名
        let authHeader = try generateAuthorizationHeader(
            method: "PUT",
            contentLength: contentLength,
            contentType: contentType,
            blobName: blobName,
            date: date
        )
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        
        let (_, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AzureUploadError.invalidResponse
        }
        
        if httpResponse.statusCode == 201 {
            status = .uploading(progress: 1.0)
            return true
        } else {
            LogManager.shared.error(.azure, "HTTP error: \(httpResponse.statusCode)")
            throw AzureUploadError.httpError(statusCode: httpResponse.statusCode)
        }
    }
    
    // MARK: - 授权签名
    
    private func generateAuthorizationHeader(
        method: String,
        contentLength: String,
        contentType: String,
        blobName: String,
        date: String
    ) throws -> String {
        let canonicalizedHeaders = "x-ms-blob-type:BlockBlob\nx-ms-date:\(date)\nx-ms-version:2021-06-08"
        let canonicalizedResource = "/\(storageAccountName)/\(containerName)/\(blobName)"
        
        let stringToSign = [
            method,
            "",
            "",
            contentLength,
            "",
            contentType,
            "",
            "",
            "",
            "",
            "",
            "",
            canonicalizedHeaders,
            canonicalizedResource
        ].joined(separator: "\n")
        
        guard let keyData = Data(base64Encoded: accessKey) else {
            throw AzureUploadError.invalidKey
        }
        
        let signature = hmacSHA256(stringToSign: stringToSign, key: keyData)
        
        return "SharedKey \(storageAccountName):\(signature)"
    }
    
    private func hmacSHA256(stringToSign: String, key: Data) -> String {
        let stringData = Data(stringToSign.utf8)
        let symmetricKey = SymmetricKey(data: key)
        let signature = HMAC<SHA256>.authenticationCode(for: stringData, using: symmetricKey)
        return Data(signature).base64EncodedString()
    }
    
    private func rfc1123Date() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: Date())
    }
}

// MARK: - 错误类型

enum AzureUploadError: Error, LocalizedError {
    case invalidURL
    case invalidKey
    case invalidResponse
    case httpError(statusCode: Int)
    case fileNotFound
    
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid URL"
        case .invalidKey: return "Invalid access key"
        case .invalidResponse: return "Invalid response"
        case .httpError(let code): return "HTTP error: \(code)"
        case .fileNotFound: return "File not found"
        }
    }
}
