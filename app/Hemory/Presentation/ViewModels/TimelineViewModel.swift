//
//  TimelineViewModel.swift
//  Hemory
//
//  时间线视图模型
//

import Foundation
import HealthKit
import os.log

@MainActor
class TimelineViewModel: ObservableObject {
    @Published var currentDate: Date = Date()
    @Published var timeline: DailyTimeline?
    @Published var isLoading = false
    @Published var isOffline = false
    @Published var rangeSummaries: [String: TimelineRangeSummary] = [:]
    
    // MARK: - Health Data
    @Published var healthData: HealthDayData = .empty
    @Published var isHealthKitAvailable: Bool = false
    @Published var showHeartRate: Bool = UserDefaults.standard.object(forKey: "healthOverlay.heartRate") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showHeartRate, forKey: "healthOverlay.heartRate") }
    }
    @Published var showStepCount: Bool = UserDefaults.standard.object(forKey: "healthOverlay.stepCount") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showStepCount, forKey: "healthOverlay.stepCount") }
    }
    @Published var showSleep: Bool = UserDefaults.standard.object(forKey: "healthOverlay.sleep") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showSleep, forKey: "healthOverlay.sleep") }
    }
    
    // MARK: - Calendar Data
    @Published var calendarEvents: [CalendarEvent] = []
    @Published var isCalendarAuthorized: Bool = false
    @Published var showCalendar: Bool = UserDefaults.standard.object(forKey: "calendarOverlay.enabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showCalendar, forKey: "calendarOverlay.enabled") }
    }
    
    // MARK: - Speech Density
    @Published var speechDensityBuckets: [SpeechDensityBucket] = []
    @Published var showSpeechDensity: Bool = UserDefaults.standard.object(forKey: "speechDensityOverlay.enabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showSpeechDensity, forKey: "speechDensityOverlay.enabled") }
    }
    
    // MARK: - Segments Visibility
    @Published var showSegments: Bool = UserDefaults.standard.object(forKey: "segmentsOverlay.enabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showSegments, forKey: "segmentsOverlay.enabled") }
    }
    
    // MARK: - AI Split
    @Published var aiSplitSegments: [AISplitSegment] = []
    @Published var showAISplit: Bool = UserDefaults.standard.object(forKey: "aiSplitOverlay.enabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showAISplit, forKey: "aiSplitOverlay.enabled") }
    }
    @Published var isLoadingAISplit = false
    @Published var aiSplitError: String?
    
    private var isLoadingInProgress = false
    private var loadGeneration: UInt64 = 0
    private var wakeHourObserver: Any?
    
    private let logger = Logger(subsystem: "app.hemory", category: "TimelineVM")
    
    init() {
        wakeHourObserver = NotificationCenter.default.addObserver(
            forName: .defaultWakeHourChanged, object: nil, queue: .main
        ) { [weak self] notification in
            if let hour = notification.userInfo?["hour"] as? Int {
                self?.defaultWakeHour = hour
            }
        }
    }
    
    deinit {
        if let observer = wakeHourObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    
    var hasHealthData: Bool {
        !healthData.heartRates.isEmpty || healthData.totalSteps > 0 || !healthData.sleepSamples.isEmpty
    }
    
    /// 默认起床时间（小时），用户可在设置中调整
    static let defaultWakeHourKey = "timeline.defaultWakeHour"
    @Published var defaultWakeHour: Int = {
        if let stored = UserDefaults.standard.object(forKey: TimelineViewModel.defaultWakeHourKey) as? Int {
            return stored
        }
        return 7
    }()
    
    /// 起床时间（小时）：优先取睡眠数据中的 wakeTime，否则用默认值
    var wakeUpHour: Int {
        if let wakeTime = healthData.wakeTime {
            return Calendar.current.component(.hour, from: wakeTime)
        }
        return defaultWakeHour
    }
    
    /// 录音覆盖率 = 录音总时长 / (24h - 睡眠时间)
    var coveragePercentage: Int {
        let awakeMinutes = max(24 * 60 - healthData.estimatedSleepMinutes, 1)
        let recordingMinutes = totalDurationMs / 60000
        return min(Int(Double(recordingMinutes) / Double(awakeMinutes) * 100), 100)
    }
    
    /// 睡眠显示用样本：合并为连续块，0点到起床时间无数据时显示占位块
    var sleepDisplaySamples: [SleepSample] {
        let cal = Calendar.current
        guard let dayDate = Self.dateFormatter.date(from: healthData.date.isEmpty ? dateString : healthData.date) else { return [] }
        let dayStart = cal.startOfDay(for: dayDate)
        guard let wakeAM = cal.date(bySettingHour: defaultWakeHour, minute: 0, second: 0, of: dayDate) else { return [] }
        
        var result: [SleepSample] = []
        
        if !healthData.sleepSamples.isEmpty {
            result = mergeSleepSamples(healthData.sleepSamples)
        }
        
        // 检查 0点到起床时间是否有实际睡眠数据覆盖
        let hasMorningSleep = result.contains { sample in
            sample.startDate < wakeAM && sample.endDate > dayStart
        }
        
        if !hasMorningSleep {
            // 0点到起床时间无数据，插入占位块
            result.insert(SleepSample(startDate: dayStart, endDate: wakeAM, stage: .asleepCore, isFallback: true), at: 0)
        }
        
        return result
    }
    
    /// 将相邻/重叠的睡眠片段合并为连续大块
    private func mergeSleepSamples(_ samples: [SleepSample]) -> [SleepSample] {
        let sorted = samples.sorted { $0.startDate < $1.startDate }
        var merged: [SleepSample] = []
        for sample in sorted {
            if let last = merged.last, sample.startDate <= last.endDate {
                let newEnd = max(last.endDate, sample.endDate)
                merged[merged.count - 1] = SleepSample(startDate: last.startDate, endDate: newEnd, stage: .asleepCore)
            } else {
                merged.append(SleepSample(startDate: sample.startDate, endDate: sample.endDate, stage: .asleepCore))
            }
        }
        return merged
    }
    
    // MARK: - Computed Properties
    
    var dateString: String {
        Self.dateFormatter.string(from: currentDate)
    }
    
    var segments: [TimelineSegment] {
        timeline?.segments ?? []
    }
    
    /// 前一天跨夜录音在当天的溢出部分（从 00:00 开始）
    var crossMidnightSegments: [CrossMidnightSegment] {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: currentDate)
        
        guard let yesterday = cal.date(byAdding: .day, value: -1, to: currentDate) else { return [] }
        let yesterdayString = Self.dateFormatter.string(from: yesterday)
        guard let yesterdayTimeline = TimelineService.shared.getCachedTimeline(for: yesterdayString) else { return [] }
        
        return yesterdayTimeline.segments.compactMap { segment in
            let endDate = segment.endDate
            // 录音结束时间在当天 00:00 之后 → 跨夜
            guard endDate > dayStart else { return nil }
            let overflowMs = Int(endDate.timeIntervalSince(dayStart) * 1000)
            guard overflowMs > 0 else { return nil }
            return CrossMidnightSegment(
                id: "xmid_\(segment.baseName)",
                endDate: endDate,
                durationMs: overflowMs,
                status: segment.status
            )
        }
    }
    
    var sessionCount: Int {
        segments.count
    }
    
    var totalDurationMs: Int {
        segments.reduce(0) { $0 + $1.durationMs }
    }
    
    var uniqueSpeakerCount: Int {
        let allSpeakers = segments
            .filter { $0.status == .processed }
            .compactMap { $0.speakers }
            .flatMap { $0 }
        return Set(allSpeakers).count
    }
    
    var isEmpty: Bool {
        segments.isEmpty && !isLoading
    }
    
    // MARK: - Date Formatting
    
    /// Date formatter for API requests - uses local timezone to match user's calendar view
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = .current
        return f
    }()
    
    private static let displayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"
        return f
    }()
    
    var displayDate: String {
        if Calendar.current.isDateInToday(currentDate) {
            return "今天"
        } else if Calendar.current.isDateInYesterday(currentDate) {
            return "昨天"
        }
        return Self.displayFormatter.string(from: currentDate)
    }
    
    // MARK: - Actions
    
    func loadTimeline() async {
        loadGeneration &+= 1
        let myGeneration = loadGeneration
        
        logger.info("🔄 [loadTimeline] START: date=\(self.dateString) gen=\(myGeneration)")
        
        // Check HealthKit availability
        isHealthKitAvailable = await HealthKitService.shared.isAvailable
        
        // Phase 1: 立即从本地缓存渲染，避免白屏等待
        let cached = TimelineService.shared.getCachedTimeline(for: dateString)
        if let cached {
            timeline = cached
            isOffline = true
            logger.info("🔄 [loadTimeline] 📦 cache-first render: segments=\(cached.segments.count)")
        } else {
            isLoading = true
        }
        
        // AI Split 缓存恢复
        if let cachedSplit = TimelineService.shared.getCachedAISplit(for: dateString) {
            aiSplitSegments = cachedSplit.segments
            showAISplit = true
        }
        
        // Check Calendar availability
        isCalendarAuthorized = await CalendarService.shared.isAuthorized
        
        // Phase 2: 并行加载时间线、健康数据和日历事件
        async let timelineTask: Void = loadTimelineFromServer(generation: myGeneration)
        async let healthTask: Void = loadHealthData()
        async let calendarTask: Void = loadCalendarEvents()
        
        _ = await (timelineTask, healthTask, calendarTask)
        
        // Phase 3: 异步加载说话密度（不阻塞主时间线）
        await loadSpeechDensity()
    }
    
    private func loadSpeechDensity() async {
        let gen = loadGeneration
        let targetDate = dateString
        let response = await TimelineService.shared.fetchSpeechDensity(for: targetDate)
        guard gen == loadGeneration else { return }
        speechDensityBuckets = response?.buckets ?? []
    }
    
    private func loadTimelineFromServer(generation: UInt64) async {
        do {
            let result = try await TimelineService.shared.refreshTimeline(for: dateString)
            guard generation == loadGeneration else {
                logger.info("🔄 [loadTimeline] STALE gen=\(generation), discarding")
                return
            }
            if let result {
                timeline = result
            }
            isOffline = false
            isLoading = false
            logger.info("🔄 [loadTimeline] ✅ server refresh: segments=\(self.segments.count)")
        } catch {
            guard generation == loadGeneration else {
                logger.info("🔄 [loadTimeline] STALE gen=\(generation), discarding error path")
                return
            }
            logger.warning("🔄 [loadTimeline] ⚠️ server failed: \(error.localizedDescription)")
            isOffline = timeline != nil
            isLoading = false
            if timeline != nil {
                logger.info("🔄 [loadTimeline] 📦 keeping cache (offline mode)")
            } else {
                logger.warning("🔄 [loadTimeline] ❌ no data available")
            }
        }
    }
    
    private func loadHealthData(forceRefresh: Bool = false) async {
        guard isHealthKitAvailable else { return }
        do {
            try await HealthKitService.shared.requestAuthorization()
            healthData = await HealthKitService.shared.loadHealthData(for: dateString, forceRefresh: forceRefresh)
        } catch {
            logger.warning("🔄 [loadHealthData] ⚠️ failed: \(error.localizedDescription)")
        }
    }
    
    private func loadCalendarEvents(forceRefresh: Bool = false) async {
        do {
            try await CalendarService.shared.requestAuthorization()
            isCalendarAuthorized = await CalendarService.shared.isAuthorized
            guard isCalendarAuthorized else { return }
            calendarEvents = await CalendarService.shared.loadEvents(for: dateString, forceRefresh: forceRefresh)
        } catch {
            logger.warning("🔄 [loadCalendarEvents] ⚠️ failed: \(error.localizedDescription)")
        }
    }
    
    func refreshTimeline() async {
        loadGeneration &+= 1
        let myGeneration = loadGeneration
        logger.info("🔄 [refreshTimeline] START: date=\(self.dateString) gen=\(myGeneration)")
        
        // 并行刷新时间线、健康数据和日历事件
        async let healthRefresh: Void = loadHealthData(forceRefresh: true)
        async let calendarRefresh: Void = loadCalendarEvents(forceRefresh: true)
        
        do {
            if let refreshed = try await TimelineService.shared.refreshTimeline(for: dateString) {
                guard myGeneration == loadGeneration else {
                    logger.info("🔄 [refreshTimeline] STALE gen=\(myGeneration), discarding")
                    _ = await (healthRefresh, calendarRefresh)
                    return
                }
                timeline = refreshed
                isOffline = false
                logger.info("🔄 [refreshTimeline] ✅ refreshed: segments=\(refreshed.segments.count)")
            } else {
                logger.warning("🔄 [refreshTimeline] ⚠️ refresh returned nil")
            }
        } catch {
            logger.warning("🔄 [refreshTimeline] ❌ failed: \(error.localizedDescription)")
        }
        
        _ = await (healthRefresh, calendarRefresh)
    }
    
    // MARK: - AI Split
    
    func loadAISplit(force: Bool = false) async {
        aiSplitError = nil
        let targetDate = dateString
        
        // 有缓存且非强制刷新时不显示 loading（fetchAISplit 会直接返回缓存）
        let hasCachedData = !force && TimelineService.shared.getCachedAISplit(for: targetDate) != nil
        if !hasCachedData {
            isLoadingAISplit = true
        }
        
        let response = await TimelineService.shared.fetchAISplit(for: targetDate, force: force)
        
        guard dateString == targetDate else {
            isLoadingAISplit = false
            return
        }
        
        isLoadingAISplit = false
        if let response, !response.segments.isEmpty {
            aiSplitSegments = response.segments
            showAISplit = true
        } else if !hasCachedData {
            aiSplitError = "AI 分段失败，请确认当天有 SRT 数据"
        }
    }
    
    // MARK: - Navigation
    
    func goToPreviousDay() {
        guard let newDate = Calendar.current.date(byAdding: .day, value: -1, to: currentDate) else { return }
        currentDate = newDate
        // loadTimeline 由 HomeView.onChange(currentDate) 统一触发，避免双请求
    }
    
    func goToNextDay() {
        guard let newDate = Calendar.current.date(byAdding: .day, value: 1, to: currentDate) else { return }
        currentDate = newDate
    }
    
    func goToDate(_ date: Date) {
        currentDate = date
        speechDensityBuckets = []
        aiSplitSegments = []
    }
    
    // MARK: - Range Data (for calendar markers)
    
    func loadMonthRange(for date: Date) async {
        let calendar = Calendar.current
        guard let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: date)),
              let monthEnd = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: monthStart) else { return }
        
        let startStr = Self.dateFormatter.string(from: monthStart)
        let endStr = Self.dateFormatter.string(from: monthEnd)
        
        do {
            let summaries = try await TimelineService.shared.getTimelineRange(from: startStr, to: endStr)
            for summary in summaries {
                rangeSummaries[summary.date] = summary
            }
        } catch {
            logger.warning("Failed to load month range: \(error.localizedDescription)")
        }
    }
    
    func hasRecording(on date: Date) -> Bool {
        let key = Self.dateFormatter.string(from: date)
        guard let summary = rangeSummaries[key] else { return false }
        return summary.segmentCount > 0
    }
    
    // MARK: - Rebuild
    
    func rebuildTimeline() async {
        logger.info("🔨 [rebuildTimeline] START: date=\(self.dateString)")
        do {
            try await TimelineService.shared.rebuildTimeline(for: dateString)
            logger.info("🔨 [rebuildTimeline] ✅ rebuild started, waiting 2s then refreshing...")
            
            // Wait a bit for rebuild to complete, then refresh
            try await Task.sleep(nanoseconds: 2_000_000_000) // 2 seconds
            await refreshTimeline()
        } catch {
            logger.error("🔨 [rebuildTimeline] ❌ failed: \(error.localizedDescription)")
        }
    }
}

// MARK: - Cross-Midnight Segment

struct CrossMidnightSegment: Identifiable {
    let id: String
    let endDate: Date
    let durationMs: Int
    let status: SegmentStatus
}
