//
//  HealthData.swift
//  Hemory
//
//  健康数据实体 - HealthKit 查询结果的 Swift 表示
//

import Foundation

struct HeartRateSample: Identifiable {
    let id = UUID()
    let date: Date
    let bpm: Double
}

struct StepCountSample: Identifiable {
    let id = UUID()
    let startHour: Int  // 0-23
    let count: Int
}

enum SleepStage: String {
    case inBed
    case asleepUnspecified
    case asleepCore
    case asleepDeep
    case asleepREM
}

struct SleepSample: Identifiable {
    let id = UUID()
    let startDate: Date
    let endDate: Date
    let stage: SleepStage
    var isFallback: Bool = false  // 回退合成块标记
}

struct HealthDayData {
    let date: String  // yyyy-MM-dd
    var heartRates: [HeartRateSample]
    var stepCounts: [StepCountSample]
    var sleepSamples: [SleepSample]
    var fallbackSleepMinutes: Int?  // 无实际睡眠数据时的回退值
    
    var averageHeartRate: Double? {
        guard !heartRates.isEmpty else { return nil }
        return heartRates.reduce(0.0) { $0 + $1.bpm } / Double(heartRates.count)
    }
    
    var totalSteps: Int {
        stepCounts.reduce(0) { $0 + $1.count }
    }
    
    var totalSleepMinutes: Int {
        guard !sleepSamples.isEmpty else { return 0 }
        // 计算实际睡眠时长 = 快速眼动 + 核心睡眠 + 深度睡眠 + 未分类睡眠（排除 inBed 中的清醒时段）
        return sleepSamples
            .filter { $0.stage != .inBed }
            .reduce(0) { total, sample in
                total + Int(sample.endDate.timeIntervalSince(sample.startDate) / 60)
            }
    }
    
    /// 上床时间：第一个 inBed 样本的开始时间
    var bedTime: Date? {
        sleepSamples.first(where: { $0.stage == .inBed })?.startDate
    }
    
    /// 起床时间：取昨晚睡眠（中午前结束）的最后一个 inBed 样本的 endDate
    var wakeTime: Date? {
        guard let dateValue = Self.dateFormatter.date(from: date) else {
            return sleepSamples.first(where: { $0.stage == .inBed })?.endDate
        }
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: dateValue)!
        return sleepSamples
            .filter { $0.stage == .inBed && $0.endDate <= noon }
            .last?.endDate
    }
    
    private static let dateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt
    }()
    
    /// 实际睡眠时长，无数据时使用回退值（昨日均值或默认 7 小时）
    var estimatedSleepMinutes: Int {
        if totalSleepMinutes > 0 { return totalSleepMinutes }
        return fallbackSleepMinutes ?? 420  // 7 * 60
    }
    
    static let empty = HealthDayData(date: "", heartRates: [], stepCounts: [], sleepSamples: [])
}
