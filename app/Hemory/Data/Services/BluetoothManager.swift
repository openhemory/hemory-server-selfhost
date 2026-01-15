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

struct RemoteAudioFile: Identifiable {
    let id: String
    let filename: String
    let size: Int
    let duration: Int
    let createdAt: Date
    var isDownloaded: Bool = false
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
    
    // 状态
    @Published var isScanning = false
    @Published var isBluetoothEnabled = false
    @Published var discoveredDevices: [BluetoothDevice] = []
    @Published var connectedDevice: BluetoothDevice?
    @Published var remoteFiles: [RemoteAudioFile] = []
    @Published var downloadProgress: Double = 0
    @Published var currentError: BluetoothError?
    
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
        logger.info("📱 Bluetooth state: \(self.centralManager.state.rawValue)")
        
        guard centralManager.state == .poweredOn else {
            if centralManager.state == .unknown {
                logger.info("⏳ Bluetooth initializing, will start scan when ready...")
                pendingScanRequest = true
            } else {
                logger.warning("⚠️ Bluetooth not available")
                currentError = .bluetoothNotAvailable
            }
            return
        }
        
        pendingScanRequest = false
        isScanning = true
        discoveredDevices.removeAll()
        
        // 扫描所有设备，在 didDiscover 回调中按名称过滤
        // 这与 hearme Flutter SDK 的行为一致
        centralManager.scanForPeripherals(
            withServices: nil,  // 扫描所有设备
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
        logger.info("🔍 Started scanning for recording devices...")
        
        // 10秒后自动停止扫描
        Task {
            try? await Task.sleep(for: .seconds(10))
            if isScanning {
                stopScanning()
            }
        }
    }
    
    func stopScanning() {
        logger.info("Stopping Bluetooth scan")
        centralManager.stopScan()
        isScanning = false
    }
    
    func connect(to device: BluetoothDevice) async throws {
        logger.info("Connecting to device: \(device.name)")
        
        guard let peripheral = findPeripheral(for: device) else {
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
                }
            }
        }
    }
    
    private var connectionContinuation: CheckedContinuation<Void, Error>?
    
    func disconnect() {
        guard let peripheral = connectedPeripheral else { return }
        logger.info("Disconnecting from device")
        centralManager.cancelPeripheralConnection(peripheral)
        connectedPeripheral = nil
        connectedDevice = nil
        remoteFiles.removeAll()
    }
    
    func fetchFileList() async throws -> [RemoteAudioFile] {
        logger.info("Fetching file list from device")
        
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
    
    func downloadFile(_ file: RemoteAudioFile, progressHandler: ((Double) -> Void)? = nil) async throws -> URL {
        logger.info("Downloading file: \(file.filename)")
        
        guard let commandChar = commandCharacteristic,
              let peripheral = connectedPeripheral else {
            throw BluetoothError.notConnected
        }
        
        downloadBuffer = Data()
        expectedFileSize = file.size
        currentDownloadFilename = file.filename
        downloadProgress = 0
        
        return try await withCheckedThrowingContinuation { continuation in
            self.downloadContinuation = continuation
            
        // 发送下载命令 (0x04)
        var command = Data([0x04, UInt8(min(file.id.count, 255))])
        command.append(file.id.data(using: .utf8) ?? Data())
        peripheral.writeValue(command, for: commandChar, type: .withResponse)
        }
    }
    
    func getDeviceStatus() async throws -> (battery: Int, storageUsed: Int, storageTotal: Int) {
        guard let commandChar = commandCharacteristic,
              let peripheral = connectedPeripheral else {
            throw BluetoothError.notConnected
        }
        
        // 发送获取电量命令 (0xE1)
        let batteryCommand = Data([0xE1])
        peripheral.writeValue(batteryCommand, for: commandChar, type: .withResponse)
        
        try await Task.sleep(for: .milliseconds(500))
        
        // 发送获取存储空间命令 (0xE8)
        let storageCommand = Data([0xE8])
        peripheral.writeValue(storageCommand, for: commandChar, type: .withResponse)
        
        try await Task.sleep(for: .milliseconds(500))
        
        return (
            connectedDevice?.batteryLevel ?? 0,
            connectedDevice?.storageUsed ?? 0,
            connectedDevice?.storageTotal ?? 0
        )
    }
    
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
        
        logger.info("File saved: \(fileURL.lastPathComponent), \(self.downloadBuffer.count) bytes")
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
                logger.info("✅ Bluetooth is ready")
                // 如果之前有待处理的扫描请求，现在开始扫描
                if pendingScanRequest {
                    logger.info("🔄 Starting pending scan request...")
                    startScanning()
                }
            case .poweredOff:
                isBluetoothEnabled = false
                currentError = .bluetoothNotAvailable
                logger.warning("❌ Bluetooth is powered off")
            case .unauthorized:
                isBluetoothEnabled = false
                currentError = .bluetoothNotAvailable
                logger.error("⚠️ Bluetooth unauthorized - Check Settings > Privacy > Bluetooth")
            case .unsupported:
                isBluetoothEnabled = false
                currentError = .bluetoothNotAvailable
                logger.error("⚠️ Bluetooth not supported on this device")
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
                    logger.debug("Device \(deviceName) failed Manufacturer Data validation")
                    // 暂时允许通过，与 hearme 行为一致
                }
            }
            
            let device = BluetoothDevice(id: peripheral.identifier, name: deviceName, rssi: RSSI.intValue)
            
            peripheralMap[peripheral.identifier] = peripheral
            
            if !discoveredDevices.contains(where: { $0.id == device.id }) {
                discoveredDevices.append(device)
                logger.info("✅ Discovered recording device: \(deviceName), RSSI: \(RSSI)")
            }
        }
    }
    
    /// 检查 Manufacturer Data (基于 hearme Flutter 实现)
    private func checkManufacturerData(_ data: Data, deviceName: String) -> Bool {
        guard data.count >= 24 else {
            logger.debug("Manufacturer Data length insufficient: \(data.count) bytes")
            return true // 暂时允许
        }
        
        // 提取 clientID (前 8 字节)
        let clientIdBytes = data.prefix(8)
        guard let clientId = String(data: clientIdBytes, encoding: .utf8) else {
            logger.debug("Failed to decode clientID")
            return true // 暂时允许
        }
        
        // 检查 clientID 是否匹配
        if clientId == "dNCPdSgm" {
            // 提取 SN code (接下来的 16 字节)
            if data.count >= 24 {
                let snBytes = data.subdata(in: 8..<24)
                if let snCode = String(data: snBytes, encoding: .utf8) {
                    logger.debug("Device SN code: \(snCode)")
                }
            }
            return true
        } else {
            logger.debug("clientID mismatch: \(clientId)")
            return true // 暂时允许，可以改为 false 进行严格过滤
        }
    }
    
    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            logger.info("✅ Connected to: \(peripheral.name ?? "Unknown")")
            connectedPeripheral = peripheral
            peripheral.delegate = self
            // 发现 Nordic UART 服务
            peripheral.discoverServices([ServiceUUID.nordicUART])
            
            if let device = discoveredDevices.first(where: { $0.id == peripheral.identifier }) {
                var connected = device
                connected.isConnected = true
                connectedDevice = connected
            }
            
            connectionContinuation?.resume()
            connectionContinuation = nil
        }
    }
    
    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            logger.error("Failed to connect: \(error?.localizedDescription ?? "Unknown")")
            connectionContinuation?.resume(throwing: BluetoothError.connectionFailed)
            connectionContinuation = nil
        }
    }
    
    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            logger.info("Disconnected from: \(peripheral.name ?? "Unknown")")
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
                logger.error("Service discovery error: \(error!.localizedDescription)")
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
                logger.error("Characteristic discovery error: \(error!.localizedDescription)")
                return 
            }
            
            for characteristic in service.characteristics ?? [] {
                switch characteristic.uuid {
                case CharacteristicUUID.command:
                    commandCharacteristic = characteristic
                    logger.info("Found command characteristic")
                case CharacteristicUUID.response:
                    responseCharacteristic = characteristic
                    peripheral.setNotifyValue(true, for: characteristic)
                    logger.info("Found response characteristic")
                case CharacteristicUUID.audio:
                    audioCharacteristic = characteristic
                    peripheral.setNotifyValue(true, for: characteristic)
                    logger.info("Found audio characteristic")
                case CharacteristicUUID.file:
                    fileCharacteristic = characteristic
                    peripheral.setNotifyValue(true, for: characteristic)
                    logger.info("Found file characteristic")
                default:
                    break
                }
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
        
        switch command {
        case 0xE1: // 电量响应
            if data.count >= 2 {
                let batteryLevel = Int(data[1])
                if var device = connectedDevice {
                    device.batteryLevel = batteryLevel
                    connectedDevice = device
                }
                logger.info("Battery level: \(batteryLevel)%")
            }
        case 0xE8: // 存储空间响应
            if data.count >= 2 {
                let dataLength = Int(data[1])
                if data.count >= 2 + dataLength, dataLength > 0 {
                    let spaceBytes = data.subdata(in: 3..<(2 + dataLength))
                    if let spaceInfo = String(data: spaceBytes, encoding: .utf8) {
                        logger.info("Storage info: \(spaceInfo)")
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
        case 0x03: // 文件列表响应
            parseFileListResponse(data)
        default:
            logger.debug("Received response: \(data.map { String(format: "%02x", $0) }.joined(separator: " "))")
        }
    }
    
    private func parseFileListResponse(_ data: Data) {
        guard data.count >= 2 else { return }
        
        let fileCount = Int(data[1])
        logger.info("File count: \(fileCount)")
        
        // TODO: 解析文件列表详情
    }
    
    private func handleFileData(_ data: Data) {
        downloadBuffer.append(data)
        downloadProgress = Double(downloadBuffer.count) / Double(expectedFileSize)
        
        if downloadBuffer.count >= expectedFileSize {
            do {
                let fileURL = try saveDownloadedFile()
                downloadContinuation?.resume(returning: fileURL)
            } catch {
                downloadContinuation?.resume(throwing: error)
            }
            downloadContinuation = nil
        }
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
    
    var errorDescription: String? {
        switch self {
        case .bluetoothNotAvailable: return "蓝牙不可用"
        case .deviceNotFound: return "设备未找到"
        case .connectionFailed: return "连接失败"
        case .connectionTimeout: return "连接超时"
        case .notConnected: return "未连接设备"
        case .downloadFailed: return "下载失败"
        case .transferInterrupted: return "传输中断"
        }
    }
}
