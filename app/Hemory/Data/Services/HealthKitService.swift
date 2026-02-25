//
//  HealthKitService.swift
//  Hemory
//
//  HealthKit 数据读取服务 — 授权、查询心率/步数/睡眠、内存缓存
//

import Foundation
import HealthKit
import os.log

actor HealthKitService {
    static let shared = HealthKitService()
    
    private let healthStore = HKHealthStore()
    private let logger = Logger(subsystem: "app.hemory", category: "HealthKit")
    private var cache: [String: HealthDayData] = [:]
    
    private let readTypes: Set<HKObjectType> = {
        var types = Set<HKObjectType>()
        if let heartRate = HKQuantityType.quantityType(forIdentifier: .heartRate) {
            types.insert(heartRate)
        }
        if let stepCount = HKQuantityType.quantityType(forIdentifier: .stepCount) {
            types.insert(stepCount)
        }
        if let sleep = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) {
            types.insert(sleep)
        }
        return types
    }()
    
    // MARK: - Availability & Authorization
    
    var isAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }
    
    var isAuthorized: Bool {
        guard isAvailable else { return false }
        guard let heartRateType = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return false }
        return healthStore.authorizationStatus(for: heartRateType) == .sharingAuthorized
    }
    
    func requestAuthorization() async throws {
        guard isAvailable else {
            logger.warning("HealthKit not available on this device")
            return
        }
        try await healthStore.requestAuthorization(toShare: [], read: readTypes)
        logger.info("HealthKit authorization requested")
    }
    
    // MARK: - Queries
    
    func loadHealthData(for dateString: String, forceRefresh: Bool = false) async -> HealthDayData {
        if !forceRefresh, let cached = cache[dateString] {
            return cached
        }
        
        guard isAvailable else { return .empty }
        
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current
        
        guard let date = formatter.date(from: dateString),
              let dayStart = calendar.date(bySettingHour: 0, minute: 0, second: 0, of: date),
              let dayEnd = calendar.date(bySettingHour: 23, minute: 59, second: 59, of: date) else {
            return .empty
        }
        
        async let heartRates = queryHeartRate(start: dayStart, end: dayEnd)
        async let stepCounts = queryStepCount(start: dayStart, end: dayEnd)
        async let sleepSamples = querySleep(start: dayStart, end: dayEnd, clampStart: dayStart, clampEnd: dayEnd)
        
        let sleepResult = (try? await sleepSamples) ?? []
        
        let tz = TimeZone.current
        let localFmt = DateFormatter()
        localFmt.dateFormat = "HH:mm"
        localFmt.timeZone = tz
        
        logger.info("😴 [sleep] date=\(dateString) tz=\(tz.identifier) dayStart=\(localFmt.string(from: dayStart)) dayEnd=\(localFmt.string(from: dayEnd)) rawSamples=\(sleepResult.count)")
        for (i, s) in sleepResult.enumerated() {
            logger.info("😴 [sleep]   [\(i)] \(s.stage.rawValue) \(localFmt.string(from: s.startDate))~\(localFmt.string(from: s.endDate)) (\(Int(s.endDate.timeIntervalSince(s.startDate)/60))min)")
        }
        
        // 无睡眠数据时，查询前天 18:00~昨天 23:59 的睡眠取均值作为回退
        var fallbackSleepMinutes: Int? = nil
        if sleepResult.isEmpty {
            logger.info("😴 [sleep] 无当日数据，查询昨日回退值")
            if let yesterday = calendar.date(byAdding: .day, value: -1, to: date),
               let yStart = calendar.date(bySettingHour: 0, minute: 0, second: 0, of: yesterday),
               let yEnd = calendar.date(bySettingHour: 23, minute: 59, second: 59, of: yesterday) {
                let yesterdaySleep = (try? await querySleep(start: yStart, end: yEnd, clampStart: yStart, clampEnd: yEnd)) ?? []
                if !yesterdaySleep.isEmpty {
                    let totalMinutes = yesterdaySleep.reduce(0) { $0 + Int($1.endDate.timeIntervalSince($1.startDate) / 60) }
                    fallbackSleepMinutes = totalMinutes
                    logger.info("😴 [sleep] 昨日回退值=\(totalMinutes)min (from \(yesterdaySleep.count) samples)")
                } else {
                    logger.info("😴 [sleep] 昨日也无数据，使用默认 420min")
                }
            }
        }
        
        let totalSleepMin = sleepResult.filter { $0.stage != .inBed }.reduce(0) { $0 + Int($1.endDate.timeIntervalSince($1.startDate) / 60) }
        let bedTime = sleepResult.first(where: { $0.stage == .inBed })?.startDate
        let wakeTime = sleepResult.last(where: { $0.stage == .inBed })?.endDate
        let estimated = totalSleepMin > 0 ? totalSleepMin : (fallbackSleepMinutes ?? 420)
        logger.info("😴 [sleep] 最终: asleepCore=\(totalSleepMin)min 上床=\(bedTime.map { localFmt.string(from: $0) } ?? "nil") 起床=\(wakeTime.map { localFmt.string(from: $0) } ?? "nil") estimated=\(estimated)min")
        
        let data = HealthDayData(
            date: dateString,
            heartRates: (try? await heartRates) ?? [],
            stepCounts: (try? await stepCounts) ?? [],
            sleepSamples: sleepResult,
            fallbackSleepMinutes: fallbackSleepMinutes
        )
        
        cache[dateString] = data
        return data
    }
    
    func clearCache(for dateString: String? = nil) {
        if let dateString {
            cache.removeValue(forKey: dateString)
        } else {
            cache.removeAll()
        }
    }
    
    // MARK: - Heart Rate
    
    private func queryHeartRate(start: Date, end: Date) async throws -> [HeartRateSample] {
        guard let heartRateType = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return [] }
        
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let sortDescriptor = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
        
        let samples: [HKQuantitySample] = try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: heartRateType,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sortDescriptor]
            ) { _, results, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: (results as? [HKQuantitySample]) ?? [])
                }
            }
            healthStore.execute(query)
        }
        
        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        let allSamples = samples.map { sample in
            HeartRateSample(date: sample.startDate, bpm: sample.quantity.doubleValue(for: bpmUnit))
        }
        
        return aggregateHeartRateIfNeeded(allSamples)
    }
    
    private func aggregateHeartRateIfNeeded(_ samples: [HeartRateSample]) -> [HeartRateSample] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: samples) { calendar.component(.hour, from: $0.date) }
        
        var result: [HeartRateSample] = []
        for hour in 0..<24 {
            guard let hourSamples = grouped[hour], !hourSamples.isEmpty else { continue }
            if hourSamples.count <= 60 {
                result.append(contentsOf: hourSamples)
            } else {
                let avgBpm = hourSamples.reduce(0.0) { $0 + $1.bpm } / Double(hourSamples.count)
                let representativeDate = hourSamples[hourSamples.count / 2].date
                result.append(HeartRateSample(date: representativeDate, bpm: avgBpm))
            }
        }
        return result
    }
    
    // MARK: - Step Count
    
    private func queryStepCount(start: Date, end: Date) async throws -> [StepCountSample] {
        guard let stepType = HKQuantityType.quantityType(forIdentifier: .stepCount) else { return [] }
        
        let calendar = Calendar.current
        let interval = DateComponents(hour: 1)
        let anchorDate = calendar.startOfDay(for: start)
        
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: stepType,
                quantitySamplePredicate: HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate),
                options: .cumulativeSum,
                anchorDate: anchorDate,
                intervalComponents: interval
            )
            
            query.initialResultsHandler = { _, collection, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                
                var results: [StepCountSample] = []
                collection?.enumerateStatistics(from: start, to: end) { statistics, _ in
                    let hour = calendar.component(.hour, from: statistics.startDate)
                    let count = Int(statistics.sumQuantity()?.doubleValue(for: .count()) ?? 0)
                    results.append(StepCountSample(startHour: hour, count: count))
                }
                continuation.resume(returning: results)
            }
            
            healthStore.execute(query)
        }
    }
    
    // MARK: - Sleep
    
    private func querySleep(start: Date, end: Date, clampStart: Date, clampEnd: Date) async throws -> [SleepSample] {
        guard let sleepType = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) else { return [] }
        
        // 不使用 strictStartDate，匹配所有与时间范围有交集的睡眠样本（覆盖跨天场景）
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let sortDescriptor = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
        
        let samples: [HKCategorySample] = try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: sleepType,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sortDescriptor]
            ) { _, results, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: (results as? [HKCategorySample]) ?? [])
                }
            }
            healthStore.execute(query)
        }
        
        return samples.compactMap { sample in
            guard let stage = mapSleepStage(sample.value) else { return nil }
            let clampedStart = max(sample.startDate, clampStart)
            let clampedEnd = min(sample.endDate, clampEnd)
            guard clampedStart < clampedEnd else { return nil }
            return SleepSample(startDate: clampedStart, endDate: clampedEnd, stage: stage)
        }
    }
    
    private func mapSleepStage(_ value: Int) -> SleepStage? {
        switch HKCategoryValueSleepAnalysis(rawValue: value) {
        case .inBed: return .inBed
        case .asleepCore: return .asleepCore
        case .asleepDeep: return .asleepDeep
        case .asleepREM: return .asleepREM
        case .asleepUnspecified: return .asleepUnspecified
        case .asleep: return .asleepUnspecified  // 旧版 API 兼容
        default: return nil
        }
    }
}
