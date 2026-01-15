//
//  BluetoothLogManager.swift
//  Hemory
//
//  蓝牙日志管理器 - 管理蓝牙日志和设备持久化
//

import Foundation
import Combine

// MARK: - 日志级别
enum BluetoothLogLevel: String {
    case debug = "DEBUG"
    case info = "INFO"
    case warning = "WARN"
    case error = "ERROR"
}

// MARK: - 日志条目
struct BluetoothLogEntry: Identifiable {
    let id = UUID()
    let level: BluetoothLogLevel
    let message: String
    let timestamp: Date
    
    var timeString: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter.string(from: timestamp)
    }
}

// MARK: - 保存的设备信息
struct SavedBluetoothDevice: Codable {
    let id: String  // UUID string
    let name: String
    let lastConnectedAt: Date
}

// MARK: - 蓝牙日志管理器
@MainActor
class BluetoothLogManager: ObservableObject {
    static let shared = BluetoothLogManager()
    
    @Published var logs: [BluetoothLogEntry] = []
    @Published var savedDevice: SavedBluetoothDevice?
    
    private let maxLogCount = 200
    private let userDefaultsKey = "savedBluetoothDevice"
    
    private init() {
        loadSavedDevice()
    }
    
    // MARK: - 日志方法
    
    func log(_ level: BluetoothLogLevel, _ message: String) {
        let entry = BluetoothLogEntry(level: level, message: message, timestamp: Date())
        logs.insert(entry, at: 0)
        
        // 限制日志数量
        if logs.count > maxLogCount {
            logs.removeLast()
        }
        
        // 同时输出到控制台
        print("[\(level.rawValue)] \(entry.timeString) - \(message)")
    }
    
    func debug(_ message: String) {
        log(.debug, message)
    }
    
    func info(_ message: String) {
        log(.info, message)
    }
    
    func warning(_ message: String) {
        log(.warning, message)
    }
    
    func error(_ message: String) {
        log(.error, message)
    }
    
    func clearLogs() {
        logs.removeAll()
    }
    
    // MARK: - 设备持久化
    
    func saveDevice(id: UUID, name: String) {
        let device = SavedBluetoothDevice(
            id: id.uuidString,
            name: name,
            lastConnectedAt: Date()
        )
        savedDevice = device
        
        if let data = try? JSONEncoder().encode(device) {
            UserDefaults.standard.set(data, forKey: userDefaultsKey)
            info("Device saved: \(name)")
        }
    }
    
    func loadSavedDevice() {
        guard let data = UserDefaults.standard.data(forKey: userDefaultsKey),
              let device = try? JSONDecoder().decode(SavedBluetoothDevice.self, from: data) else {
            return
        }
        savedDevice = device
    }
    
    func clearSavedDevice() {
        savedDevice = nil
        UserDefaults.standard.removeObject(forKey: userDefaultsKey)
        info("Saved device cleared")
    }
    
    func getSavedDeviceUUID() -> UUID? {
        guard let device = savedDevice else { return nil }
        return UUID(uuidString: device.id)
    }
}
