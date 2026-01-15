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

// MARK: - 蓝牙服务 UUID

private enum ServiceUUID {
    static let audioService = CBUUID(string: "0000180A-0000-1000-8000-00805F9B34FB")
    static let fileTransfer = CBUUID(string: "0000180B-0000-1000-8000-00805F9B34FB")
}

private enum CharacteristicUUID {
    static let fileList = CBUUID(string: "00002A29-0000-1000-8000-00805F9B34FB")
    static let fileData = CBUUID(string: "00002A2A-0000-1000-8000-00805F9B34FB")
    static let fileControl = CBUUID(string: "00002A2B-0000-1000-8000-00805F9B34FB")
    static let deviceInfo = CBUUID(string: "00002A2C-0000-1000-8000-00805F9B34FB")
    static let batteryLevel = CBUUID(string: "00002A19-0000-1000-8000-00805F9B34FB")
}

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
    private var fileListCharacteristic: CBCharacteristic?
    private var fileDataCharacteristic: CBCharacteristic?
    private var fileControlCharacteristic: CBCharacteristic?
    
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
        guard centralManager.state == .poweredOn else {
            currentError = .bluetoothNotAvailable
            return
        }
        
        logger.info("Starting Bluetooth scan")
        isScanning = true
        discoveredDevices.removeAll()
        
        centralManager.scanForPeripherals(
            withServices: [ServiceUUID.audioService],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
        
        // 5秒后自动停止扫描
        Task {
            try? await Task.sleep(for: .seconds(5))
            stopScanning()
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
        
        guard let characteristic = fileControlCharacteristic,
              let peripheral = connectedPeripheral else {
            throw BluetoothError.notConnected
        }
        
        // 发送获取文件列表命令
        let command = Data([0x01]) // LIST_FILES command
        peripheral.writeValue(command, for: characteristic, type: .withResponse)
        
        // 等待响应
        try await Task.sleep(for: .seconds(1))
        return remoteFiles
    }
    
    func downloadFile(_ file: RemoteAudioFile, progressHandler: ((Double) -> Void)? = nil) async throws -> URL {
        logger.info("Downloading file: \(file.filename)")
        
        guard let controlChar = fileControlCharacteristic,
              let peripheral = connectedPeripheral else {
            throw BluetoothError.notConnected
        }
        
        downloadBuffer = Data()
        expectedFileSize = file.size
        currentDownloadFilename = file.filename
        downloadProgress = 0
        
        return try await withCheckedThrowingContinuation { continuation in
            self.downloadContinuation = continuation
            
            // 发送下载命令
            var command = Data([0x02]) // DOWNLOAD_FILE command
            command.append(file.id.data(using: .utf8) ?? Data())
            peripheral.writeValue(command, for: controlChar, type: .withResponse)
        }
    }
    
    func getDeviceStatus() async throws -> (battery: Int, storageUsed: Int, storageTotal: Int) {
        guard let peripheral = connectedPeripheral else {
            throw BluetoothError.notConnected
        }
        
        // 读取设备信息
        if let deviceInfoChar = findCharacteristic(CharacteristicUUID.deviceInfo) {
            peripheral.readValue(for: deviceInfoChar)
        }
        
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
            case .poweredOff:
                isBluetoothEnabled = false
                currentError = .bluetoothNotAvailable
            case .unauthorized:
                isBluetoothEnabled = false
                currentError = .bluetoothNotAvailable
                logger.error("Bluetooth unauthorized - user denied permission")
            case .unsupported:
                isBluetoothEnabled = false
                currentError = .bluetoothNotAvailable
                logger.error("Bluetooth not supported on this device")
            default:
                isBluetoothEnabled = false
            }
        }
    }
    
    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        Task { @MainActor in
            let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? "Unknown"
            let device = BluetoothDevice(id: peripheral.identifier, name: name, rssi: RSSI.intValue)
            
            peripheralMap[peripheral.identifier] = peripheral
            
            if !discoveredDevices.contains(where: { $0.id == device.id }) {
                discoveredDevices.append(device)
                logger.info("Discovered device: \(name)")
            }
        }
    }
    
    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            logger.info("Connected to: \(peripheral.name ?? "Unknown")")
            connectedPeripheral = peripheral
            peripheral.delegate = self
            peripheral.discoverServices([ServiceUUID.audioService, ServiceUUID.fileTransfer])
            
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
            guard error == nil else { return }
            
            for characteristic in service.characteristics ?? [] {
                switch characteristic.uuid {
                case CharacteristicUUID.fileList:
                    fileListCharacteristic = characteristic
                    peripheral.setNotifyValue(true, for: characteristic)
                case CharacteristicUUID.fileData:
                    fileDataCharacteristic = characteristic
                    peripheral.setNotifyValue(true, for: characteristic)
                case CharacteristicUUID.fileControl:
                    fileControlCharacteristic = characteristic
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
            case CharacteristicUUID.fileList:
                parseFileList(data)
            case CharacteristicUUID.fileData:
                handleFileData(data)
            case CharacteristicUUID.deviceInfo:
                parseDeviceInfo(data)
            default:
                break
            }
        }
    }
    
    private func parseFileList(_ data: Data) {
        // 解析文件列表 JSON
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        
        remoteFiles = json.compactMap { item -> RemoteAudioFile? in
            guard let id = item["id"] as? String,
                  let filename = item["filename"] as? String,
                  let size = item["size"] as? Int,
                  let duration = item["duration"] as? Int,
                  let timestamp = item["created_at"] as? TimeInterval else { return nil }
            
            return RemoteAudioFile(
                id: id,
                filename: filename,
                size: size,
                duration: duration,
                createdAt: Date(timeIntervalSince1970: timestamp)
            )
        }
        logger.info("Received \(self.remoteFiles.count) files from device")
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
    
    private func parseDeviceInfo(_ data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        
        if var device = connectedDevice {
            device.batteryLevel = json["battery"] as? Int
            device.storageUsed = json["storage_used"] as? Int
            device.storageTotal = json["storage_total"] as? Int
            device.firmwareVersion = json["firmware"] as? String
            connectedDevice = device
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
