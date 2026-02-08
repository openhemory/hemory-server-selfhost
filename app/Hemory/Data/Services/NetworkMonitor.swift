//
//  NetworkMonitor.swift
//  Hemory
//
//  网络状态监控 - 离线检测与优雅降级
//

import Foundation
import Network
import os.log

@MainActor
@Observable
final class NetworkMonitor {
    static let shared = NetworkMonitor()
    
    private(set) var isConnected: Bool = true
    private(set) var connectionType: ConnectionType = .unknown
    private(set) var isExpensive: Bool = false
    
    private let monitor = NWPathMonitor()
    private let logger = Logger(subsystem: "app.hemory", category: "Network")
    
    enum ConnectionType {
        case wifi
        case cellular
        case wiredEthernet
        case unknown
    }
    
    private init() {
        startMonitoring()
    }
    
    private func startMonitoring() {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self = self else { return }
                
                let wasConnected = self.isConnected
                self.isConnected = path.status == .satisfied
                self.isExpensive = path.isExpensive
                
                if path.usesInterfaceType(.wifi) {
                    self.connectionType = .wifi
                } else if path.usesInterfaceType(.cellular) {
                    self.connectionType = .cellular
                } else if path.usesInterfaceType(.wiredEthernet) {
                    self.connectionType = .wiredEthernet
                } else {
                    self.connectionType = .unknown
                }
                
                // 状态变化时记录日志
                if wasConnected != self.isConnected {
                    if self.isConnected {
                        self.logger.info("Network connected: \(String(describing: self.connectionType))")
                        // 触发后台同步
                        NotificationCenter.default.post(name: .networkDidBecomeAvailable, object: nil)
                    } else {
                        self.logger.info("Network disconnected - entering offline mode")
                        NotificationCenter.default.post(name: .networkDidBecomeUnavailable, object: nil)
                    }
                }
            }
        }
        
        monitor.start(queue: DispatchQueue.global(qos: .utility))
    }
    
    // MARK: - Feature Availability
    
    /// 检查功能是否可用（离线降级）
    func featureAvailability(_ feature: NetworkFeature) -> FeatureStatus {
        switch feature {
        case .recording:
            // 录音始终可用（本地操作）
            return .available
            
        case .playback:
            // 播放始终可用（本地文件）
            return .available
            
        case .viewHistory:
            // 查看历史始终可用（本地存储）
            return .available
            
        case .search:
            // 搜索始终可用（本地索引）
            return .available
            
        case .editMetadata:
            // 编辑始终可用（本地保存，后台同步）
            return .available
            
        case .transcription:
            // 转写需要网络（服务端处理）
            return isConnected ? .available : .degraded("转写功能需要网络连接，录音已保存，联网后将自动转写")
            
        case .aiSummary:
            // AI 摘要需要网络
            return isConnected ? .available : .degraded("AI 摘要需要网络连接，联网后将自动生成")
            
        case .cloudSync:
            // 云端同步需要网络
            return isConnected ? .available : .degraded("数据将在联网后自动同步")
            
        case .voiceprintMatch:
            // 声纹匹配需要网络（服务端处理）
            return isConnected ? .available : .degraded("声纹识别需要网络连接，联网后将自动匹配")
        }
    }
}

// MARK: - Feature Types

enum NetworkFeature {
    case recording
    case playback
    case viewHistory
    case search
    case editMetadata
    case transcription
    case aiSummary
    case cloudSync
    case voiceprintMatch
}

enum FeatureStatus {
    case available
    case degraded(String)
    case unavailable(String)
    
    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
    
    var message: String? {
        switch self {
        case .available:
            return nil
        case .degraded(let msg):
            return msg
        case .unavailable(let msg):
            return msg
        }
    }
}

// MARK: - Notifications

extension Notification.Name {
    static let networkDidBecomeAvailable = Notification.Name("networkDidBecomeAvailable")
    static let networkDidBecomeUnavailable = Notification.Name("networkDidBecomeUnavailable")
}
