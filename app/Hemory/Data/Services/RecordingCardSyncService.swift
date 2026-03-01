//
//  RecordingCardSyncService.swift
//  Hemory
//
//  录音卡文件同步服务 - 支持蓝牙和WiFi传输
//

import Foundation
import Combine

// MARK: - 同步进度模型

struct SyncProgress {
    let currentFileIndex: Int
    let totalFiles: Int
    let currentFileName: String
    let bytesTransferred: Int64
    let totalBytes: Int64
    let speed: Double // KB/s
    let isWiFiMode: Bool
    
    var fileProgress: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(bytesTransferred) / Double(totalBytes)
    }
    
    var overallProgress: Double {
        guard totalFiles > 0 else { return 0 }
        let fileWeight = 1.0 / Double(totalFiles)
        let completedWeight = Double(currentFileIndex - 1) * fileWeight
        return completedWeight + (fileProgress * fileWeight)
    }
    
    var speedString: String {
        String(format: "%.1f KB/s", speed)
    }
}

// MARK: - 同步任务状态

enum SyncTaskState: Equatable {
    case pending
    case downloading(progress: Double)
    case completed
    case failed(String)
    case cancelled
}

struct SyncTask: Identifiable, Equatable {
    let id: String
    let file: RemoteAudioFile
    var state: SyncTaskState = .pending
    var bytesDownloaded: Int64 = 0
    var localPath: URL?
    
    static func == (lhs: SyncTask, rhs: SyncTask) -> Bool {
        lhs.id == rhs.id && lhs.state == rhs.state && lhs.bytesDownloaded == rhs.bytesDownloaded
    }
}

// MARK: - 同步服务

@MainActor
class RecordingCardSyncService: ObservableObject {
    static let shared = RecordingCardSyncService()
    
    // MARK: - Published Properties
    @Published var isSyncing = false
    @Published var isWiFiMode = false
    @Published var currentProgress: SyncProgress?
    @Published var syncTasks: [SyncTask] = []
    @Published var errorMessage: String?
    
    // MARK: - Private Properties
    private let bluetoothManager = BluetoothManager.shared
    private let logManager = BluetoothLogManager.shared
    private var syncTask: Task<Void, Error>?
    private var shouldCancel = false
    
    // WiFi 配置
    private let wifiServerIP = "192.168.43.1"
    private let wifiDataPort: UInt16 = 3005
    private let wifiCommandPort: UInt16 = 3006
    
    private init() {}
    
    // MARK: - Public API
    
    /// 开始同步选中的文件
    func startSync(files: [RemoteAudioFile]) {
        guard !isSyncing else {
            logManager.warning("Sync already in progress")
            return
        }
        
        isSyncing = true
        shouldCancel = false
        errorMessage = nil
        
        // 创建同步任务列表
        syncTasks = files.map { SyncTask(id: $0.id, file: $0) }
        
        syncTask = Task {
            do {
                try await performSync()
            } catch {
                logManager.error("Sync failed: \(error.localizedDescription)")
                errorMessage = error.localizedDescription
            }
            isSyncing = false
        }
    }
    
    /// 停止同步
    func stopSync() {
        shouldCancel = true
        syncTask?.cancel()
        syncTask = nil
        isSyncing = false
        logManager.info("Sync cancelled by user")
    }
    
    /// 切换到 WiFi 加速模式
    func enableWiFiMode() async throws {
        guard isSyncing else { return }
        
        logManager.info("Switching to WiFi mode...")
        
        // 请求位置权限（获取 WiFi SSID 需要）
        WiFiManager.shared.requestLocationPermission()
        
        // 发送命令让设备开启 WiFi 热点
        try await bluetoothManager.enableDeviceWiFi()
        
        // 等待设备开启热点
        try await Task.sleep(for: .seconds(2))
        
        // 获取设备 WiFi 信息
        if let wifiInfo = try? await bluetoothManager.getDeviceWiFiInfo() {
            logManager.info("Device WiFi: SSID=\(wifiInfo.ssid), Password=\(wifiInfo.password)")
            
            // 检查是否已连接到设备热点
            if WiFiManager.shared.isConnectedToWiFi(ssid: wifiInfo.ssid) {
                logManager.info("Already connected to device WiFi, establishing connection...")
                try await WiFiManager.shared.connect()
                isWiFiMode = true
                logManager.info("WiFi mode enabled successfully")
            } else {
                logManager.warning("Please connect to WiFi: \(wifiInfo.ssid) with password: \(wifiInfo.password)")
                // 用户需要手动连接 WiFi
            }
        }
    }
    
    /// 切换回蓝牙模式
    func disableWiFiMode() async throws {
        if WiFiManager.shared.isConnected {
            WiFiManager.shared.disconnect()
        }
        
        isWiFiMode = false
        
        // 发送命令让设备关闭 WiFi
        try await bluetoothManager.disableDeviceWiFi()
        
        logManager.info("Switched back to Bluetooth mode")
    }
    
    // MARK: - Private Methods
    
    private func performSync() async throws {
        let totalFiles = syncTasks.count
        logManager.info("Starting sync of \(totalFiles) files")
        
        // 同步前先刷新文件列表，确保文件存在
        logManager.info("Refreshing file list before sync...")
        _ = try await bluetoothManager.fetchFullFileList()
        try? await Task.sleep(for: .milliseconds(1000))
        
        // 获取最新的文件列表
        let currentFiles = bluetoothManager.remoteFiles
        let currentFileNames = Set(currentFiles.map { $0.filename })
        logManager.info("📋 Device currently has \(currentFiles.count) files:")
        for file in currentFiles {
            logManager.info("   - \(file.filename) (duration: \(file.duration)s)")
        }
        
        // 打印要同步的文件
        logManager.info("📋 Files to sync:")
        for task in syncTasks {
            let exists = currentFileNames.contains(task.file.filename)
            logManager.info("   - \(task.file.filename) (exists on device: \(exists))")
        }
        
        for (index, task) in syncTasks.enumerated() {
            guard !shouldCancel else {
                updateTaskState(id: task.id, state: .cancelled)
                throw CancellationError()
            }
            
            // 检查文件是否仍存在于设备上
            if !currentFileNames.contains(task.file.filename) {
                logManager.warning("File not found on device: \(task.file.filename), skipping...")
                updateTaskState(id: task.id, state: .failed("文件不存在"))
                continue
            }
            
            // 更新当前任务状态
            updateTaskState(id: task.id, state: .downloading(progress: 0))
            
            do {
                let localURL = try await downloadFile(task: task, index: index, total: totalFiles)
                updateTaskState(id: task.id, state: .completed)
                updateTaskLocalPath(id: task.id, path: localURL)
                logManager.info("File synced: \(task.file.filename)")
                
                // 立即刷新文件列表状态
                _ = bluetoothManager.getMergedFileList()
            } catch {
                if shouldCancel {
                    updateTaskState(id: task.id, state: .cancelled)
                } else {
                    updateTaskState(id: task.id, state: .failed(error.localizedDescription))
                    logManager.error("Failed to sync \(task.file.filename): \(error)")
                }
            }
        }
        
        logManager.info("Sync completed: \(syncTasks.filter { $0.state == .completed }.count)/\(totalFiles) files")
    }
    
    private func downloadFile(task: SyncTask, index: Int, total: Int) async throws -> URL {
        let file = task.file
        let startTime = Date()
        
        // 计算预估文件大小
        let estimatedSize = Int64(file.duration * 4096)
        
        if isWiFiMode {
            return try await downloadViaWiFi(file: file, index: index, total: total, estimatedSize: estimatedSize, startTime: startTime)
        } else {
            return try await downloadViaBluetooth(file: file, index: index, total: total, estimatedSize: estimatedSize, startTime: startTime)
        }
    }
    
    private func downloadViaBluetooth(file: RemoteAudioFile, index: Int, total: Int, estimatedSize: Int64, startTime: Date) async throws -> URL {
        logManager.info("Downloading via Bluetooth: \(file.filename)")
        
        let data = try await bluetoothManager.downloadFile(file) { [weak self] bytesReceived, speedString in
            guard let self = self else { return }
            
            let progress = SyncProgress(
                currentFileIndex: index + 1,
                totalFiles: total,
                currentFileName: file.filename,
                bytesTransferred: Int64(bytesReceived),
                totalBytes: estimatedSize,
                speed: self.parseSpeed(speedString),
                isWiFiMode: false
            )
            
            Task { @MainActor in
                self.currentProgress = progress
                self.updateTaskState(id: file.id, state: .downloading(progress: progress.fileProgress))
                self.updateTaskBytes(id: file.id, bytes: Int64(bytesReceived))
            }
        }
        
        // 保存文件
        return try saveFile(data: data, filename: file.filename)
    }
    
    private func downloadViaWiFi(file: RemoteAudioFile, index: Int, total: Int, estimatedSize: Int64, startTime: Date) async throws -> URL {
        logManager.info("Downloading via WiFi: \(file.filename)")
        
        guard WiFiManager.shared.isConnected else {
            logManager.warning("WiFi not connected, falling back to Bluetooth")
            return try await downloadViaBluetooth(file: file, index: index, total: total, estimatedSize: estimatedSize, startTime: startTime)
        }
        
        let data = try await WiFiManager.shared.downloadFile(fileName: file.filename) { [weak self] bytesReceived, speedString in
            guard let self = self else { return }
            
            let progress = SyncProgress(
                currentFileIndex: index + 1,
                totalFiles: total,
                currentFileName: file.filename,
                bytesTransferred: Int64(bytesReceived * 1024 * 1024), // Convert MB to bytes
                totalBytes: estimatedSize,
                speed: self.parseSpeed(speedString),
                isWiFiMode: true
            )
            
            Task { @MainActor in
                self.currentProgress = progress
                self.updateTaskState(id: file.id, state: .downloading(progress: progress.fileProgress))
                self.updateTaskBytes(id: file.id, bytes: Int64(bytesReceived * 1024 * 1024))
            }
        }
        
        // 保存文件到临时目录
        let tempDir = FileManager.default.temporaryDirectory
        let tempURL = tempDir.appendingPathComponent(file.filename)
        try data.write(to: tempURL)
        
        // 移动到最终位置
        return try saveFile(data: tempURL, filename: file.filename)
    }
    
    private func saveFile(data: URL, filename: String) throws -> URL {
        // 从文件名提取设备ID和时间戳
        // 格式: YYYYMMDD_HHMMSS.asr
        let baseName = filename.replacingOccurrences(of: ".asr", with: "")
        
        // 获取录音卡ID (使用已连接设备的ID)
        let deviceId = bluetoothManager.connectedDevice?.id.uuidString ?? "unknown"
        let shortDeviceId = String(deviceId.prefix(8))
        
        // 创建目标目录: Documents/Hemory/users/<user>/audio/{deviceId}/
        let documentsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        let audioDir = documentsDir.appendingPathComponent("Hemory/users/\(dirName)/audio", isDirectory: true)
        let deviceDir = audioDir.appendingPathComponent(shortDeviceId, isDirectory: true)
        
        // 确保目录存在
        try FileManager.default.createDirectory(at: deviceDir, withIntermediateDirectories: true)
        
        // 目标文件路径: audio/{deviceId}/{原始文件名}
        let destURL = deviceDir.appendingPathComponent(filename)
        
        // 如果文件已存在，先删除
        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        
        // 移动文件
        try FileManager.default.moveItem(at: data, to: destURL)
        
        logManager.info("File saved to: \(destURL.path)")
        return destURL
    }
    
    private func parseSpeed(_ speedString: String) -> Double {
        // 解析 "123.4 KB/s" 格式
        let components = speedString.split(separator: " ")
        if let first = components.first, let speed = Double(first) {
            return speed
        }
        return 0
    }
    
    private func updateTaskState(id: String, state: SyncTaskState) {
        if let index = syncTasks.firstIndex(where: { $0.id == id }) {
            syncTasks[index].state = state
        }
    }
    
    private func updateTaskBytes(id: String, bytes: Int64) {
        if let index = syncTasks.firstIndex(where: { $0.id == id }) {
            syncTasks[index].bytesDownloaded = bytes
        }
    }
    
    private func updateTaskLocalPath(id: String, path: URL) {
        if let index = syncTasks.firstIndex(where: { $0.id == id }) {
            syncTasks[index].localPath = path
        }
    }
}
