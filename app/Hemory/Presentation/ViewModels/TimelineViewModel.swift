//
//  TimelineViewModel.swift
//  Hemory
//
//  时间线视图模型
//

import Foundation
import os.log

@MainActor
class TimelineViewModel: ObservableObject {
    @Published var currentDate: Date = Date()
    @Published var timeline: DailyTimeline?
    @Published var isLoading = false
    @Published var isOffline = false
    @Published var rangeSummaries: [String: TimelineRangeSummary] = [:]
    
    private var isLoadingInProgress = false
    private var loadGeneration: UInt64 = 0
    
    private let logger = Logger(subsystem: "app.hemory", category: "TimelineVM")
    
    // MARK: - Computed Properties
    
    var dateString: String {
        Self.dateFormatter.string(from: currentDate)
    }
    
    var segments: [TimelineSegment] {
        timeline?.segments ?? []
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
        
        // Phase 1: 立即从本地缓存渲染，避免白屏等待
        let cached = TimelineService.shared.getCachedTimeline(for: dateString)
        if let cached {
            timeline = cached
            isOffline = true
            logger.info("🔄 [loadTimeline] 📦 cache-first render: segments=\(cached.segments.count)")
        } else {
            isLoading = true
        }
        
        // Phase 2: 异步从服务端刷新，叠加最新数据
        do {
            let result = try await TimelineService.shared.refreshTimeline(for: dateString)
            guard myGeneration == loadGeneration else {
                logger.info("🔄 [loadTimeline] STALE gen=\(myGeneration), discarding")
                return
            }
            if let result {
                timeline = result
            }
            isOffline = false
            isLoading = false
            logger.info("🔄 [loadTimeline] ✅ server refresh: segments=\(self.segments.count)")
        } catch {
            guard myGeneration == loadGeneration else {
                logger.info("🔄 [loadTimeline] STALE gen=\(myGeneration), discarding error path")
                return
            }
            logger.warning("🔄 [loadTimeline] ⚠️ server failed: \(error.localizedDescription)")
            // 缓存已在 Phase 1 加载，保持当前状态
            isOffline = timeline != nil
            isLoading = false
            if timeline != nil {
                logger.info("🔄 [loadTimeline] 📦 keeping cache (offline mode)")
            } else {
                logger.warning("🔄 [loadTimeline] ❌ no data available")
            }
        }
    }
    
    func refreshTimeline() async {
        let myGeneration = loadGeneration
        logger.info("🔄 [refreshTimeline] START: date=\(self.dateString) gen=\(myGeneration)")
        do {
            if let refreshed = try await TimelineService.shared.refreshTimeline(for: dateString) {
                guard myGeneration == loadGeneration else {
                    logger.info("🔄 [refreshTimeline] STALE gen=\(myGeneration), discarding")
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
    }
    
    func goToPreviousDay() {
        guard let newDate = Calendar.current.date(byAdding: .day, value: -1, to: currentDate) else { return }
        currentDate = newDate
        Task { await loadTimeline() }
    }
    
    func goToNextDay() {
        guard let newDate = Calendar.current.date(byAdding: .day, value: 1, to: currentDate) else { return }
        currentDate = newDate
        Task { await loadTimeline() }
    }
    
    func goToDate(_ date: Date) {
        currentDate = date
        Task { await loadTimeline() }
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
