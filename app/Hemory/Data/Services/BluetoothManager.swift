//
//  BluetoothManager.swift
//  Hemory
//
//  蓝牙音频设备管理服务
//

import Foundation
import CoreBluetooth
import os.log

// MARK: - 蓝牙设备模型

struct BluetoothDevice: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int
    var isConnected: Bool = false
    var batteryLevel: Int?
    var storageUsed: Int?
    var storageTotal: Int?
    var firmwareVersion: String?
    
    static func == (lhs: BluetoothDevice, rhs: BluetoothDevice) -> Bool {
        lhs.id == rhs.id
    }
}

struct RemoteAudioFile: Identifiable, Equatable {
    let id: String
    let filename: String
    let size: Int
    let duration: Int
    let createdAt: Date
    var isDownloaded: Bool = false
    
    static func == (lhs: RemoteAudioFile, rhs: RemoteAudioFile) -> Bool {
        lhs.id == rhs.id && lhs.filename == rhs.filename && lhs.isDownloaded == rhs.isDownloaded
    }
}

/// 合并的文件状态（本地+远程）
enum FileStatus {
    case synced        // 已同步：app和录音卡都有
    case notSynced     // 未同步：只在录音卡上
    case deletedOnCard // 卡中已删除：只在app中
}

struct MergedAudioFile: Identifiable {
    let id: String
    let filename: String
    let size: Int
    let duration: Int
    let createdAt: Date
    let status: FileStatus
    let localPath: URL?
    let remoteFile: RemoteAudioFile?
}

// MARK: - 蓝牙服务 UUID (基于 hearme 录音卡协议)

private enum ServiceUUID {
    // Nordic UART Service (NUS) - 录音卡使用的主服务
    static let nordicUART = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
}

private enum CharacteristicUUID {
    // Nordic UART Characteristics
    static let command = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")   // TX - 发送命令
    static let response = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")  // RX - 接收响应
    static let audio = CBUUID(string: "6E400004-B5A3-F393-E0A9-E50E24DCCA9E")     // 音频数据
    static let file = CBUUID(string: "6E400006-B5A3-F393-E0A9-E50E24DCCA9E")      // 文件传输
}

// 录音卡设备名称前缀 (与 hearme Flutter SDK 一致)
private let validDevicePrefixes = ["AI Note", "GJ_AI_MIC", "AI_MIC_RL301", "AI_MIC_RL300", "ARP300", "ARP301"]

// MARK: - BluetoothManager

@MainActor
class BluetoothManager: NSObject, ObservableObject {
    static let shared = BluetoothManager()
    
    private let logger = Logger(subsystem: "app.hemory", category: "Bluetooth")
    private var logManager: BluetoothLogManager { BluetoothLogManager.shared }
    
    // 状态
    @Published var isScanning = false
    @Published var isBluetoothEnabled = false
    @Published var discoveredDevices: [BluetoothDevice] = []
    @Published var connectedDevice: BluetoothDevice?
    @Published var remoteFiles: [RemoteAudioFile] = []
    @Published var downloadProgress: Double = 0
    @Published var currentError: BluetoothError?
    
    // 自动重连
    @Published var isAutoReconnecting = false
    private var autoReconnectAttempts = 0
    private let maxAutoReconnectAttempts = 3
    private var autoReconnectTask: Task<Void, Never>?
    
    // CoreBluetooth
    private var centralManager: CBCentralManager!
    private var connectedPeripheral: CBPeripheral?
    private var commandCharacteristic: CBCharacteristic?
    private var responseCharacteristic: CBCharacteristic?
    private var audioCharacteristic: CBCharacteristic?
    private var fileCharacteristic: CBCharacteristic?
    
    // 扫描状态
    private var pendingScanRequest = false
    
    // 下载状态
    private var downloadContinuation: CheckedContinuation<URL, Error>?
    private var downloadBuffer = Data()
    private var expectedFileSize: Int = 0
    private var currentDownloadFilename: String?
    
    override init() {
        super.init()
        centralManager = CBCentralManager(delegate: nil, queue: .main)
        centralManager.delegate = self
    }
    
    // MARK: - Public API
    
    func startScanning() {
        logManager.info("📱 Bluetooth state: \(self.centralManager.state.rawValue)")
        
        guard centralManager.state == .poweredOn else {
            if centralManager.state == .unknown {
                logManager.info("⏳ Bluetooth initializing, will start scan when ready...")
                pendingScanRequest = true
            } else {
                logManager.warning("⚠️ Bluetooth not available")
                currentError = .bluetoothNotAvailable
            }
            return
        }
        
        // 防止重复扫描
        guard !isScanning else {
            logManager.debug("Already scanning, skipping")
            return
        }
        
        pendingScanRequest = false
        isScanning = true
        discoveredDevices.removeAll()
        
        centralManager.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
        logManager.info("🔍 Started scanning for recording devices...")
        
        // 10秒后自动停止扫描
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self = self else { return }
            if self.isScanning {
                self.stopScanning()
            }
        }
    }
    
    func stopScanning() {
        logManager.info("Stopping Bluetooth scan")
        centralManager.stopScan()
        isScanning = false
    }
    
    func connect(to device: BluetoothDevice) async throws {
        logManager.info("Connecting to device: \(device.name)")
        
        guard let peripheral = findPeripheral(for: device) else {
            logManager.error("Device not found in peripheral map")
            throw BluetoothError.deviceNotFound
        }
        
        return try await withCheckedThrowingContinuation { continuation in
            self.connectionContinuation = continuation
            self.centralManager.connect(peripheral, options: nil)
            
            // 10秒超时
            Task {
                try? await Task.sleep(for: .seconds(10))
                if self.connectionContinuation != nil {
                    self.centralManager.cancelPeripheralConnection(peripheral)
                    self.connectionContinuation?.resume(throwing: BluetoothError.connectionTimeout)
                    self.connectionContinuation = nil
                    self.logManager.error("Connection timeout")
                }
            }
        }
    }
    
    private var connectionContinuation: CheckedContinuation<Void, Error>?
    
    func disconnect() {
        guard let peripheral = connectedPeripheral else { return }
        logManager.info("Disconnecting from device")
        
        // 取消自动重连
        autoReconnectTask?.cancel()
        autoReconnectTask = nil
        isAutoReconnecting = false
        
        centralManager.cancelPeripheralConnection(peripheral)
        connectedPeripheral = nil
        connectedDevice = nil
        remoteFiles.removeAll()
        downloadBuffer = Data()
        // 清除特征引用
        commandCharacteristic = nil
        responseCharacteristic = nil
        audioCharacteristic = nil
        fileCharacteristic = nil
    }
    
    /// 尝试自动重连已保存的设备（防重入，同一时间只允许一个重连流程）
    func tryAutoReconnect() {
        // 防重入：如果已有重连任务在运行，直接跳过
        guard autoReconnectTask == nil else {
            logManager.debug("Auto-reconnect already in progress, skipping")
            return
        }
        
        guard connectedDevice == nil else {
            logManager.debug("Already connected, skipping auto-reconnect")
            return
        }
        
        guard let savedDevice = logManager.savedDevice,
              let deviceUUID = UUID(uuidString: savedDevice.id) else {
            logManager.debug("No saved device to reconnect")
            return
        }
        
        logManager.info("🔄 Attempting auto-reconnect to: \(savedDevice.name)")
        isAutoReconnecting = true
        autoReconnectAttempts = 0
        
        autoReconnectTask = Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.autoReconnectTask = nil
                    self?.isAutoReconnecting = false
                }
            }
            
            for attempt in 0..<3 {
                guard !Task.isCancelled else { return }
                guard let self = self else { return }
                
                if attempt > 0 {
                    self.logManager.info("Auto-reconnect attempt \(attempt + 1)/3")
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled else { return }
                }
                
                self.startScanning()
                
                // 等待扫描完成或找到设备（最多10秒）
                for _ in 0..<20 {
                    guard !Task.isCancelled else {
                        self.stopScanning()
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(500))
                    
                    if let device = self.discoveredDevices.first(where: { $0.id == deviceUUID }) {
                        self.stopScanning()
                        do {
                            try await self.connect(to: device)
                            _ = try await self.getDeviceStatus()
                            self.logManager.info("✅ Auto-reconnect successful")
                            return
                        } catch {
                            self.logManager.error("Auto-reconnect failed: \(error.localizedDescription)")
                            break
                        }
                    }
                }
                
                self.stopScanning()
            }
            
            self?.logManager.warning("Auto-reconnect failed after 3 attempts")
        }
    }
    
    /// 保存当前连接的设备
    func saveConnectedDevice() {
        guard let device = connectedDevice else { return }
        logManager.saveDevice(id: device.id, name: device.name)
    }
    
    /// 清除保存的设备
    func clearSavedDevice() {
        logManager.clearSavedDevice()
    }
    
    func fetchFileList() async throws -> [RemoteAudioFile] {
        logManager.info("Fetching file list from device")
        
        guard let characteristic = commandCharacteristic,
              let peripheral = connectedPeripheral else {
            throw BluetoothError.notConnected
        }
        
        // 发送获取文件列表命令 (0x03)
        let command = Data([0x03])
        peripheral.writeValue(command, for: characteristic, type: .withResponse)
        
        // 等待响应
        try await Task.sleep(for: .seconds(1))
        return remoteFiles
    }
    
    /// 获取合并的文件列表（本地+远程）
    func getMergedFileList() -> [MergedAudioFile] {
        var mergedFiles: [MergedAudioFile] = []
        let localFiles = getLocalFiles()
        let remoteFileNames = Set(remoteFiles.map { $0.filename })
        let localFileNames = Set(localFiles.keys)
        
        // 1. 处理远程文件
        for remoteFile in remoteFiles {
            let isLocal = localFiles[remoteFile.filename] != nil
            let status: FileStatus = isLocal ? .synced : .notSynced
            
            mergedFiles.append(MergedAudioFile(
                id: remoteFile.id,
                filename: remoteFile.filename,
                size: remoteFile.size,
                duration: remoteFile.duration,
                createdAt: remoteFile.createdAt,
                status: status,
                localPath: localFiles[remoteFile.filename],
                remoteFile: remoteFile
            ))
        }
        
        // 2. 处理只在本地存在的文件（卡中已删除）
        for (filename, localPath) in localFiles {
            if !remoteFileNames.contains(filename) {
                // 从文件名解析信息
                let createdAt = parseFileNameToDate(filename) ?? Date()
                let fileSize = (try? FileManager.default.attributesOfItem(atPath: localPath.path)[.size] as? Int) ?? 0
                let duration = fileSize / 4096 // 估算时长
                
                mergedFiles.append(MergedAudioFile(
                    id: "local_\(filename)",
                    filename: filename,
                    size: fileSize,
                    duration: duration,
                    createdAt: createdAt,
                    status: .deletedOnCard,
                    localPath: localPath,
                    remoteFile: nil
                ))
            }
        }
        
        // 按创建时间排序（最新的在前）
        return mergedFiles.sorted { $0.createdAt > $1.createdAt }
    }
    
    /// 获取本地已同步的文件
    private func getLocalFiles() -> [String: URL] {
        var localFiles: [String: URL] = [:]
        
        guard let deviceId = connectedDevice?.id.uuidString else { return localFiles }
        let shortDeviceId = String(deviceId.prefix(8))
        
        let documentsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let deviceDir = documentsDir.appendingPathComponent("record/\(shortDeviceId)", isDirectory: true)
        
        guard FileManager.default.fileExists(atPath: deviceDir.path) else { return localFiles }
        
        do {
            let files = try FileManager.default.contentsOfDirectory(at: deviceDir, includingPropertiesForKeys: nil)
            for file in files where file.pathExtension == "asr" {
                localFiles[file.lastPathComponent] = file
            }
        } catch {
            logManager.error("Failed to list local files: \(error)")
        }
        
        return localFiles
    }
    
    /// 下载文件 (0x04 命令，严格参考 hearme BluetoothManager.downloadFile 实现)
    func downloadFile(_ file: RemoteAudioFile, progressHandler: @escaping (Double, String) -> Void) async throws -> URL {
        guard let commandChar = commandCharacteristic,
              let peripheral = connectedPeripheral else {
            throw BluetoothError.notConnected
        }
        
        logManager.info("📥 Downloading file: \(file.filename)")
        
        // 重置下载状态
        downloadBuffer = Data()
        currentDownloadFilename = file.filename
        shouldCancelDownload = false
        
        return try await withCheckedThrowingContinuation { continuation in
            self.downloadContinuation = continuation
            var isCompleted = false
            let startTime = Date()
            var lastDataReceivedTime = Date()
            var timeoutWorkItem: DispatchWorkItem?
            
            // 超时调度函数
            func scheduleTimeout() {
                timeoutWorkItem?.cancel()
                let workItem = DispatchWorkItem {
                    guard !isCompleted else { return }
                    Task { @MainActor [weak self] in
                        guard let self = self else { return }
                        self.logManager.error("⏱️ Download timeout after 300s of inactivity")
                        self.fileDataHandler = nil
                        self.downloadBuffer = Data()
                        self.downloadContinuation?.resume(throwing: BluetoothError.connectionTimeout)
                        self.downloadContinuation = nil
                    }
                }
                timeoutWorkItem = workItem
                DispatchQueue.main.asyncAfter(deadline: .now() + 300, execute: workItem)
            }
            
            // 设置文件数据接收回调
            self.fileDataHandler = { [weak self] data in
                guard let self = self, !isCompleted else { return }
                
                // 检查文件不存在错误 (0x04 0x00)
                if data.count >= 2 && data[0] == 0x04 && data[1] == 0x00 {
                    self.logManager.error("❌ File not found on device")
                    isCompleted = true
                    timeoutWorkItem?.cancel()
                    self.fileDataHandler = nil
                    self.downloadBuffer = Data()
                    self.downloadContinuation?.resume(throwing: BluetoothError.fileNotFound)
                    self.downloadContinuation = nil
                    return
                }
                
                // 检查是否取消
                if self.shouldCancelDownload {
                    self.logManager.info("🛑 Transfer cancelled by user")
                    isCompleted = true
                    timeoutWorkItem?.cancel()
                    self.fileDataHandler = nil
                    self.downloadBuffer = Data()
                    self.downloadContinuation?.resume(throwing: BluetoothError.transferInterrupted)
                    self.downloadContinuation = nil
                    return
                }
                
                // 更新最后接收时间并重置超时
                lastDataReceivedTime = Date()
                scheduleTimeout()
                
                // 检查完成标记 (0x04 0x02)
                if data.count >= 2 && data[0] == 0x04 && data[1] == 0x02 {
                    self.logManager.info("✅ File download completed: \(self.downloadBuffer.count) bytes")
                    isCompleted = true
                    timeoutWorkItem?.cancel()
                    self.fileDataHandler = nil
                    
                    do {
                        let fileURL = try self.saveDownloadedFile()
                        self.downloadContinuation?.resume(returning: fileURL)
                    } catch {
                        self.downloadContinuation?.resume(throwing: error)
                    }
                    self.downloadContinuation = nil
                    return
                }
                
                // 累积文件数据
                self.downloadBuffer.append(data)
                
                // 计算进度和速度
                let elapsed = Date().timeIntervalSince(startTime)
                let speed = elapsed > 0 ? Double(self.downloadBuffer.count) / elapsed / 1024.0 : 0.0
                progressHandler(Double(self.downloadBuffer.count), String(format: "%.1f KB/s", speed))
            }
            
            // 构建并发送下载命令: [0x04, nameLength, ...filename]
            let fileNameData = file.filename.data(using: .utf8) ?? Data()
            let nameLength = UInt8(min(fileNameData.count, 255))
            var command = Data([0x04, nameLength])
            command.append(fileNameData)
            
            // 打印完整命令用于调试
            self.logManager.info("📤 Download command hex: \(command.map { String(format: "%02x", $0) }.joined(separator: " "))")
            self.logManager.info("📤 Filename: '\(file.filename)', length: \(nameLength)")
            
            peripheral.writeValue(command, for: commandChar, type: .withResponse)
            self.logManager.info("📤 Sent download request for: \(file.filename)")
            
            // 启动初始超时
            scheduleTimeout()
        }
    }
    
    // 文件数据接收回调
    private var fileDataHandler: ((Data) -> Void)?
    private var shouldCancelDownload = false
    
    /// 取消当前下载
    func cancelDownload() {
        shouldCancelDownload = true
        downloadBuffer = Data()
        logManager.info("Download cancelled by user")
    }
    
    /// 启用设备 WiFi 热点 (0xF3 0x01)
    func enableDeviceWiFi() async throws {
        guard let commandChar = commandCharacteristic,
              let peripheral = connectedPeripheral else {
            throw BluetoothError.notConnected
        }
        
        logManager.info("📶 Enabling WiFi on device...")
        let command = Data([0xF3, 0x01])
        peripheral.writeValue(command, for: commandChar, type: .withResponse)
        
        try await Task.sleep(for: .seconds(2))
        logManager.info("WiFi enable command sent")
    }
    
    /// 获取设备 WiFi 信息 (0xF4 命令)
    func getDeviceWiFiInfo() async throws -> (ssid: String, password: String) {
        guard let commandChar = commandCharacteristic,
              let peripheral = connectedPeripheral else {
            throw BluetoothError.notConnected
        }
        
        logManager.info("📶 Requesting WiFi info...")
        
        return try await withCheckedThrowingContinuation { continuation in
            self.wifiInfoContinuation = continuation
            
            let command = Data([0xF4])
            peripheral.writeValue(command, for: commandChar, type: .withResponse)
            
            // 15秒超时
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(15))
                if self.wifiInfoContinuation != nil {
                    self.wifiInfoContinuation?.resume(throwing: BluetoothError.connectionTimeout)
                    self.wifiInfoContinuation = nil
                }
            }
        }
    }
    
    private var wifiInfoContinuation: CheckedContinuation<(ssid: String, password: String), Error>?
    
    /// 禁用设备 WiFi (0xF3 0x00)
    func disableDeviceWiFi() async throws {
        guard let commandChar = commandCharacteristic,
              let peripheral = connectedPeripheral else {
            throw BluetoothError.notConnected
        }
        
        logManager.info("📶 Disabling WiFi on device...")
        let command = Data([0xF3, 0x00])
        peripheral.writeValue(command, for: commandChar, type: .withResponse)
        
        try await Task.sleep(for: .seconds(1))
        logManager.info("WiFi disable command sent")
    }
    
    func getDeviceStatus() async throws -> (battery: Int, storageUsed: Int, storageTotal: Int) {
        guard let commandChar = commandCharacteristic,
              let peripheral = connectedPeripheral else {
            throw BluetoothError.notConnected
        }
        
        // 发送获取电量命令 (0xE1)
        let batteryCommand = Data([0xE1])
        peripheral.writeValue(batteryCommand, for: commandChar, type: .withResponse)
        logManager.info("Sent battery command: 0xE1")
        
        try await Task.sleep(for: .milliseconds(500))
        
        // 发送获取存储空间命令 (0xE8)
        let storageCommand = Data([0xE8])
        peripheral.writeValue(storageCommand, for: commandChar, type: .withResponse)
        logManager.info("Sent storage command: 0xE8")
        
        try await Task.sleep(for: .milliseconds(500))
        
        // 发送获取固件版本命令 (0xE3)
        let firmwareCommand = Data([0xE3])
        peripheral.writeValue(firmwareCommand, for: commandChar, type: .withResponse)
        logManager.info("Sent firmware version command: 0xE3")
        
        try await Task.sleep(for: .milliseconds(500))
        
        return (
            connectedDevice?.batteryLevel ?? 0,
            connectedDevice?.storageUsed ?? 0,
            connectedDevice?.storageTotal ?? 0
        )
    }
    
    /// 同步设备时间 (0xE5)
    func syncDeviceTime() async throws {
        guard let commandChar = commandCharacteristic,
              let peripheral = connectedPeripheral else {
            throw BluetoothError.notConnected
        }
        
        // 获取当前时间戳（秒）
        let timestamp = UInt32(Date().timeIntervalSince1970)
        
        // 构建时间同步命令: 0xE5 + 4字节时间戳（大端序）
        var command = Data([0xE5])
        command.append(UInt8((timestamp >> 24) & 0xFF))
        command.append(UInt8((timestamp >> 16) & 0xFF))
        command.append(UInt8((timestamp >> 8) & 0xFF))
        command.append(UInt8(timestamp & 0xFF))
        
        peripheral.writeValue(command, for: commandChar, type: .withResponse)
        logManager.info("Sent time sync command: \(command.map { String(format: "%02x", $0) }.joined(separator: " "))")
    }
    
    /// 获取完整文件列表 (0x03 命令，参考 hearme 实现)
    func fetchFullFileList() async throws -> [RemoteAudioFile] {
        guard let commandChar = commandCharacteristic,
              let peripheral = connectedPeripheral else {
            throw BluetoothError.notConnected
        }
        
        // 清空状态
        fileListBuffer.removeAll()
        fileListAccumulatedSecondByte = 0
        isWaitingForNextPacket = false
        pendingFileListPages.removeAll()
        
        logManager.info("📂 Requesting file list with 0x03 command...")
        
        // 发送获取文件列表命令 (0x03)
        let command = Data([0x03])
        peripheral.writeValue(command, for: commandChar, type: .withResponse)
        
        return try await withCheckedThrowingContinuation { continuation in
            self.fileListContinuation = continuation
            
            // 15秒超时
            Task {
                try? await Task.sleep(for: .seconds(15))
                if self.fileListContinuation != nil {
                    self.logManager.error("File list request timeout")
                    self.fileListContinuation?.resume(throwing: BluetoothError.connectionTimeout)
                    self.fileListContinuation = nil
                }
            }
        }
    }
    
    // 用于存储多页文件列表
    private var pendingFileListPages: [RemoteAudioFile] = []
    
    // 文件列表多包处理状态
    private var fileListBuffer: Data = Data()
    private var fileListAccumulatedSecondByte: UInt8 = 0
    private var isWaitingForNextPacket: Bool = false
    private var fileListContinuation: CheckedContinuation<[RemoteAudioFile], Error>?
    
    // MARK: - Private Helpers
    
    private var peripheralMap: [UUID: CBPeripheral] = [:]
    
    private func findPeripheral(for device: BluetoothDevice) -> CBPeripheral? {
        peripheralMap[device.id]
    }
    
    private func findCharacteristic(_ uuid: CBUUID) -> CBCharacteristic? {
        connectedPeripheral?.services?.flatMap { $0.characteristics ?? [] }
            .first { $0.uuid == uuid }
    }
    
    private func saveDownloadedFile() throws -> URL {
        guard let filename = currentDownloadFilename else {
            throw BluetoothError.downloadFailed
        }
        
        let tempDir = FileManager.default.temporaryDirectory
        let fileURL = tempDir.appendingPathComponent(filename)
        try downloadBuffer.write(to: fileURL)
        
        logManager.info("File saved: \(fileURL.lastPathComponent), \(self.downloadBuffer.count) bytes")
        downloadBuffer = Data()
        return fileURL
    }
}

// MARK: - CBCentralManagerDelegate

extension BluetoothManager: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            switch central.state {
            case .poweredOn:
                isBluetoothEnabled = true
                currentError = nil
                logManager.info("✅ Bluetooth is ready")
                // 如果之前有待处理的扫描请求，现在开始扫描
                if pendingScanRequest {
                    logManager.info("🔄 Starting pending scan request...")
                    startScanning()
                }
            case .poweredOff:
                isBluetoothEnabled = false
                currentError = .bluetoothNotAvailable
                logManager.warning("❌ Bluetooth is powered off")
            case .unauthorized:
                isBluetoothEnabled = false
                currentError = .bluetoothNotAvailable
                logManager.error("⚠️ Bluetooth unauthorized - Check Settings > Privacy > Bluetooth")
            case .unsupported:
                isBluetoothEnabled = false
                currentError = .bluetoothNotAvailable
                logManager.error("⚠️ Bluetooth not supported on this device")
            default:
                isBluetoothEnabled = false
            }
        }
    }
    
    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        Task { @MainActor in
            // 获取设备名称
            guard let deviceName = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String,
                  !deviceName.isEmpty else {
                return
            }
            
            // 按名称前缀过滤设备 (与 hearme Flutter SDK 一致)
            guard validDevicePrefixes.contains(where: { deviceName.hasPrefix($0) }) else {
                return
            }
            
            // 检查 Manufacturer Data (可选)
            if let manufacturerData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data {
                if !checkManufacturerData(manufacturerData, deviceName: deviceName) {
                    logManager.debug("Device \(deviceName) failed Manufacturer Data validation")
                    // 暂时允许通过，与 hearme 行为一致
                }
            }
            
            let device = BluetoothDevice(id: peripheral.identifier, name: deviceName, rssi: RSSI.intValue)
            
            peripheralMap[peripheral.identifier] = peripheral
            
            if !discoveredDevices.contains(where: { $0.id == device.id }) {
                discoveredDevices.append(device)
                logManager.info("✅ Discovered recording device: \(deviceName), RSSI: \(RSSI)")
            }
        }
    }
    
    /// 检查 Manufacturer Data (基于 hearme Flutter 实现)
    private func checkManufacturerData(_ data: Data, deviceName: String) -> Bool {
        guard data.count >= 24 else {
            logManager.debug("Manufacturer Data length insufficient: \(data.count) bytes")
            return true // 暂时允许
        }
        
        // 提取 clientID (前 8 字节)
        let clientIdBytes = data.prefix(8)
        guard let clientId = String(data: clientIdBytes, encoding: .utf8) else {
            logManager.debug("Failed to decode clientID")
            return true // 暂时允许
        }
        
        // 检查 clientID 是否匹配
        if clientId == "dNCPdSgm" {
            // 提取 SN code (接下来的 16 字节)
            if data.count >= 24 {
                let snBytes = data.subdata(in: 8..<24)
                if let snCode = String(data: snBytes, encoding: .utf8) {
                    logManager.debug("Device SN code: \(snCode)")
                }
            }
            return true
        } else {
            logManager.debug("clientID mismatch: \(clientId)")
            return true // 暂时允许，可以改为 false 进行严格过滤
        }
    }
    
    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            logManager.info("✅ Connected to: \(peripheral.name ?? "Unknown")")
            connectedPeripheral = peripheral
            peripheral.delegate = self
            // 发现 Nordic UART 服务
            peripheral.discoverServices([ServiceUUID.nordicUART])
            
            if let device = discoveredDevices.first(where: { $0.id == peripheral.identifier }) {
                var connected = device
                connected.isConnected = true
                connectedDevice = connected
            }
            
            // 注意: 不在这里 resume，等待特征发现完成后再 resume
            // connectionContinuation 会在 didDiscoverCharacteristicsFor 中被 resume
        }
    }
    
    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            logManager.error("Failed to connect: \(error?.localizedDescription ?? "Unknown")")
            connectionContinuation?.resume(throwing: BluetoothError.connectionFailed)
            connectionContinuation = nil
        }
    }
    
    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            logManager.info("Disconnected from: \(peripheral.name ?? "Unknown")")
            connectedPeripheral = nil
            connectedDevice = nil
            remoteFiles.removeAll()
        }
    }
}

// MARK: - CBPeripheralDelegate

extension BluetoothManager: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor in
            guard error == nil else {
                logManager.error("Service discovery error: \(error!.localizedDescription)")
                return
            }
            
            for service in peripheral.services ?? [] {
                peripheral.discoverCharacteristics(nil, for: service)
            }
        }
    }
    
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        Task { @MainActor in
            guard error == nil else { 
                logManager.error("Characteristic discovery error: \(error!.localizedDescription)")
                return 
            }
            
            for characteristic in service.characteristics ?? [] {
                switch characteristic.uuid {
                case CharacteristicUUID.command:
                    commandCharacteristic = characteristic
                    logManager.info("Found command characteristic")
                case CharacteristicUUID.response:
                    responseCharacteristic = characteristic
                    peripheral.setNotifyValue(true, for: characteristic)
                    logManager.info("Found response characteristic")
                case CharacteristicUUID.audio:
                    audioCharacteristic = characteristic
                    peripheral.setNotifyValue(true, for: characteristic)
                    logManager.info("Found audio characteristic")
                case CharacteristicUUID.file:
                    fileCharacteristic = characteristic
                    peripheral.setNotifyValue(true, for: characteristic)
                    logManager.info("Found file characteristic")
                default:
                    break
                }
            }
            
            // 发现所有特征后，自动同步时间并完成连接
            if commandCharacteristic != nil && responseCharacteristic != nil {
                logManager.info("All characteristics discovered, syncing device time...")
                try? await syncDeviceTime()
                
                // 保存已连接的设备
                saveConnectedDevice()
                
                // 连接流程完成，resume continuation
                connectionContinuation?.resume()
                connectionContinuation = nil
            }
        }
    }
    
    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        Task { @MainActor in
            guard error == nil, let data = characteristic.value else { return }
            
            switch characteristic.uuid {
            case CharacteristicUUID.response:
                handleResponseData(data)
            case CharacteristicUUID.file:
                handleFileData(data)
            case CharacteristicUUID.audio:
                // 处理音频数据
                break
            default:
                break
            }
        }
    }
    
    private func handleResponseData(_ data: Data) {
        guard data.count >= 1 else { return }
        
        let command = data[0]
        
        // 记录所有响应
        logManager.debug("Received response: \(data.map { String(format: "%02x", $0) }.joined(separator: " "))")
        
        switch command {
        case 0x04: // 文件下载响应
            // 0x04 0x00 = 文件不存在或下载失败
            // 0x04 0x01 = 开始传输
            // 0x04 0x02 = 传输完成
            if data.count >= 2 {
                let status = data[1]
                logManager.debug("📦 Download response: 0x04 0x\(String(format: "%02x", status))")
                if status == 0x00 {
                    logManager.error("❌ File not found or download failed")
                    fileDataHandler?(data) // 通知失败，让 downloadFile 处理
                } else if status == 0x01 {
                    logManager.info("📦 File transfer started")
                } else if status == 0x02 {
                    logManager.info("📦 File transfer completion marker received")
                    fileDataHandler?(data)
                }
            }
        case 0xE1: // 电量响应
            if data.count >= 2 {
                let batteryLevel = Int(data[1])
                if var device = connectedDevice {
                    device.batteryLevel = batteryLevel
                    connectedDevice = device
                }
                logManager.info("Battery level: \(batteryLevel)%")
            }
        case 0xE3: // 固件版本响应
            if data.count >= 10 {
                // 版本格式: 0xE3 + 9字节版本字符串
                let versionBytes = data.subdata(in: 1..<10)
                // 将0替换为'0'的ASCII码（48）
                let processedBytes = versionBytes.map { $0 == 0 ? UInt8(0x30) : $0 }
                if let version = String(data: Data(processedBytes), encoding: .utf8)?.trimmingCharacters(in: .whitespaces) {
                    if var device = connectedDevice {
                        device.firmwareVersion = version
                        connectedDevice = device
                    }
                    logManager.info("Firmware version: \(version)")
                }
            }
        case 0xE5: // 时间同步响应
            if data.count >= 2 && data[1] == 0x01 {
                logManager.info("Time sync successful")
            } else {
                logManager.warning("Time sync failed")
            }
        case 0xE8: // 存储空间响应
            if data.count >= 2 {
                let dataLength = Int(data[1])
                if data.count >= 3 + dataLength, dataLength > 0 {
                    let spaceBytes = data.subdata(in: 3..<(3 + dataLength - 1))
                    if let spaceInfo = String(data: spaceBytes, encoding: .utf8) {
                        logManager.info("Storage info: \(spaceInfo)")
                        // 解析格式: "usedKB/totalKB"
                        let parts = spaceInfo.split(separator: "/")
                        if parts.count == 2,
                           let usedKB = Int(parts[0]),
                           let totalKB = Int(parts[1]) {
                            if var device = connectedDevice {
                                device.storageUsed = usedKB * 1024
                                device.storageTotal = totalKB * 1024
                                connectedDevice = device
                            }
                        }
                    }
                }
            }
        case 0x03: // 文件列表响应 (参考 hearme 实现)
            handleFileListResponse(data)
        case 0xF4: // WiFi 信息响应
            handleWiFiInfoResponse(data)
        default:
            logManager.debug("Received response: \(data.map { String(format: "%02x", $0) }.joined(separator: " "))")
        }
    }
    
    private func handleWiFiInfoResponse(_ data: Data) {
        // 响应格式: 0xF4 + length + "ssid:SSID_NAME:ver:VERSION" + null padding
        guard data.count >= 3 else {
            logManager.error("Invalid WiFi info response")
            wifiInfoContinuation?.resume(throwing: BluetoothError.downloadFailed)
            wifiInfoContinuation = nil
            return
        }
        
        let length = Int(data[1])
        logManager.info("📶 WiFi info length: \(length) bytes")
        
        // 提取 ASCII 文本
        var textData = Data()
        let maxIndex = min(length + 2, data.count)
        for i in 2..<maxIndex {
            if data[i] == 0x00 { break }
            textData.append(data[i])
        }
        
        guard let responseText = String(data: textData, encoding: .utf8) else {
            logManager.error("Failed to decode WiFi info text")
            wifiInfoContinuation?.resume(throwing: BluetoothError.downloadFailed)
            wifiInfoContinuation = nil
            return
        }
        
        logManager.info("📶 WiFi response text: \(responseText)")
        
        // 解析 SSID: 格式 "ssid:SSID_NAME:ver:VERSION" 或 "ssid:SSID_NAME:pwd:PASSWORD:ver:VERSION"
        var ssid = ""
        var password = ""
        
        if let ssidRange = responseText.range(of: "ssid:"),
           let verRange = responseText.range(of: ":ver") {
            let ssidStart = ssidRange.upperBound
            
            if let pwdRange = responseText.range(of: ":pwd:") {
                ssid = String(responseText[ssidStart..<pwdRange.lowerBound])
                let pwdStart = pwdRange.upperBound
                password = String(responseText[pwdStart..<verRange.lowerBound])
            } else {
                ssid = String(responseText[ssidStart..<verRange.lowerBound])
            }
        }
        
        logManager.info("✅ Parsed WiFi SSID: \(ssid), Password: \(password.isEmpty ? "(none)" : "***")")
        
        wifiInfoContinuation?.resume(returning: (ssid: ssid, password: password))
        wifiInfoContinuation = nil
    }
    
    private func parseFileListResponse(_ data: Data) {
        guard data.count >= 2 else { return }
        
        let fileCount = Int(data[1])
        logManager.info("📋 Parsing file list, count: \(fileCount)")
        
        if fileCount == 0 || fileCount == 255 {
            logManager.info("No files on device")
            remoteFiles = []
            fileListContinuation?.resume(returning: [])
            fileListContinuation = nil
            return
        }
        
        var files: [RemoteAudioFile] = []
        var offset = 2
        
        for _ in 0..<fileCount {
            guard offset + 4 <= data.count else { break }
            
            let index = Int(data[offset])
            let duration = (Int(data[offset + 1]) << 8) + Int(data[offset + 2])
            let nameLength = Int(data[offset + 3])
            
            guard offset + 4 + nameLength <= data.count else { break }
            
            let fileNameBytes = data.subdata(in: (offset + 4)..<(offset + 4 + nameLength))
            guard let fileName = String(data: fileNameBytes, encoding: .utf8) else {
                offset += 4 + nameLength
                continue
            }
            
            // 只处理有效的 .asr 文件
            if !fileName.isEmpty && fileName.lowercased().hasSuffix(".asr") {
                let file = RemoteAudioFile(
                    id: "\(index)",
                    filename: fileName,
                    size: duration * 4096,
                    duration: duration,
                    createdAt: parseFileNameToDate(fileName) ?? Date()
                )
                files.append(file)
                logManager.debug("Found file: \(fileName), duration: \(duration)s")
            }
            
            offset += 4 + nameLength
        }
        
        remoteFiles = files
        logManager.info("✅ Parsed \(files.count) files from device")
        
        fileListContinuation?.resume(returning: files)
        fileListContinuation = nil
    }
    
    /// 处理文件列表响应 (参考 hearme 多包处理逻辑)
    private func handleFileListResponse(_ data: Data) {
        guard data.count >= 2 else { return }
        
        let secondByte = data[1]
        logManager.debug("📥 File list packet: secondByte=0x\(String(format: "%02x", secondByte)), length=\(data.count)")
        
        // 0x0d 表示多包数据
        if secondByte == 0x0d {
            if !isWaitingForNextPacket {
                // 第一个包
                logManager.info("📦 Multi-packet file list - first packet")
                fileListBuffer.removeAll()
                fileListAccumulatedSecondByte = secondByte
                isWaitingForNextPacket = true
            } else {
                // 后续包
                logManager.debug("📦 Multi-packet continuation")
                fileListAccumulatedSecondByte += secondByte
            }
            
            // 缓存数据（去掉前两个字节）
            if data.count > 2 {
                fileListBuffer.append(data.subdata(in: 2..<data.count))
            }
            
            // 设置超时等待下一个包（500ms）
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                if isWaitingForNextPacket {
                    finalizeFileListData()
                }
            }
        } else {
            // 单包或最后一个包
            if !isWaitingForNextPacket {
                // 单包响应
                logManager.info("📦 Single packet file list")
                parseFileListResponse(data)
            } else {
                // 最后一个包
                logManager.info("📦 Multi-packet final packet")
                fileListAccumulatedSecondByte += secondByte
                if data.count > 2 {
                    fileListBuffer.append(data.subdata(in: 2..<data.count))
                }
                finalizeFileListData()
            }
        }
    }
    
    /// 完成多包数据拼接并解析
    private func finalizeFileListData() {
        isWaitingForNextPacket = false
        
        guard !fileListBuffer.isEmpty else {
            logManager.warning("File list buffer empty")
            fileListContinuation?.resume(returning: [])
            fileListContinuation = nil
            return
        }
        
        // 构建完整数据: 0x03 + 累加的第二字节 + 缓存数据
        var completeData = Data([0x03, fileListAccumulatedSecondByte])
        completeData.append(fileListBuffer)
        
        logManager.info("📦 Finalized file list data: \(completeData.count) bytes")
        
        // 解析完整数据
        parseFileListResponse(completeData)
        
        // 清空缓存
        fileListBuffer.removeAll()
        fileListAccumulatedSecondByte = 0
    }
    
    /// 从文件名解析日期 (格式: YYYYMMDD_HHMMSS.asr)
    private func parseFileNameToDate(_ fileName: String) -> Date? {
        let baseName = fileName.replacingOccurrences(of: ".asr", with: "")
        guard baseName.count >= 15 else { return nil }
        
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd_HHmmss"
        return dateFormatter.date(from: String(baseName.prefix(15)))
    }
    
    private func handleFileData(_ data: Data) {
        logManager.debug("📦 handleFileData: \(data.count) bytes - \(data.prefix(10).map { String(format: "%02x", $0) }.joined(separator: " "))")
        if let handler = fileDataHandler {
            handler(data)
        }
        // 旧兼容路径已移除，避免双重累积
    }
}

// MARK: - Errors

enum BluetoothError: LocalizedError {
    case bluetoothNotAvailable
    case deviceNotFound
    case connectionFailed
    case connectionTimeout
    case notConnected
    case downloadFailed
    case transferInterrupted
    case fileNotFound
    
    var errorDescription: String? {
        switch self {
        case .bluetoothNotAvailable: return "蓝牙不可用"
        case .deviceNotFound: return "设备未找到"
        case .connectionFailed: return "连接失败"
        case .connectionTimeout: return "连接超时"
        case .notConnected: return "未连接设备"
        case .downloadFailed: return "下载失败"
        case .transferInterrupted: return "传输中断"
        case .fileNotFound: return "文件不存在"
        }
    }
}
