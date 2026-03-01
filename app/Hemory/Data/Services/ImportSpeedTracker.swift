//
//  ImportSpeedTracker.swift
//  Hemory
//
//  记录历史转码速率，基于文件大小估算处理时间
//

import Foundation

final class ImportSpeedTracker {
    static let shared = ImportSpeedTracker()
    
    private let key = "hemory_import_speed_bps"
    private let defaultBytesPerSecond: Double = 500_000 // 默认 ~500KB/s
    
    /// 历史平均处理速率 (bytes/second)
    var bytesPerSecond: Double {
        let stored = UserDefaults.standard.double(forKey: key)
        return stored > 0 ? stored : defaultBytesPerSecond
    }
    
    /// 根据文件大小估算转码耗时（秒）
    func estimateSeconds(fileSize: Int64) -> Double {
        max(1.0, Double(fileSize) / bytesPerSecond)
    }
    
    /// 转码完成后更新速率（指数移动平均）
    func recordTranscode(fileSize: Int64, duration: TimeInterval) {
        guard duration > 0.1 && fileSize > 0 else { return }
        let newRate = Double(fileSize) / duration
        let oldRate = UserDefaults.standard.double(forKey: key)
        // EMA: 70% 历史 + 30% 新值，首次直接用新值
        let smoothed = oldRate > 0 ? oldRate * 0.7 + newRate * 0.3 : newRate
        UserDefaults.standard.set(smoothed, forKey: key)
    }
    
    private init() {}
}
