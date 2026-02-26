//
//  RecordingScheduleService.swift
//  Hemory Watch App
//
//  录音调度核心服务 — 三层触发机制 + 自动开始/停止逻辑
//

import Foundation
import UserNotifications
import WatchKit

class RecordingScheduleService: ObservableObject {
    static let shared = RecordingScheduleService()
    
    @Published private(set) var schedule: RecordingSchedule?
    
    /// 手动停止标记：用户在调度时段内手动停止后，不再自动开始
    var manualStopSlotId: String?
    
    /// 前台定时器上次触发 start 的 slotId，用于检测离开时段后触发 stop
    private var activeSlotId: String?
    
    private var foregroundTimer: Timer?
    private var scheduleObserver: NSObjectProtocol?
    
    /// 当前前台会话是否已触发过 start，避免同一次前台期间重复触发
    private var hasFiredStartThisSession = false
    
    static let notificationCategory = "RECORDING_SCHEDULE"
    static let startCategory = "RECORDING_SCHEDULE_START"
    static let stopCategory = "RECORDING_SCHEDULE_STOP"
    
    private init() {
        setupObservers()
    }
    
    // MARK: - Setup
    
    private func setupObservers() {
        scheduleObserver = NotificationCenter.default.addObserver(
            forName: .recordingScheduleUpdated,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reloadAndReschedule()
        }
    }
    
    deinit {
        if let observer = scheduleObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    
    // MARK: - Scene Lifecycle (统一入口)
    
    /// App 进入前台时调用 — 加载规则、注册通知、启动定时器、触发调度检查
    func handleSceneActive() {
        hasFiredStartThisSession = false
        
        loadSchedule()
        
        guard let schedule = schedule, schedule.enabled else {
            LogManager.shared.info(.app, "RecordingScheduleService: schedule disabled or nil, skip")
            return
        }
        
        scheduleNotifications()
        scheduleBackgroundRefresh()
        startForegroundTimer()
        
        // 立即检查是否在活跃时段，触发一次 start
        let result = schedule.isInActiveSlot()
        if result.active {
            let slotId = currentSlotId(slotIndex: result.slotIndex ?? 0)
            activeSlotId = slotId
            handleScheduleTrigger(action: "start", slotIndex: result.slotIndex ?? 0)
        }
    }
    
    /// App 离开前台时调用 — 停止定时器、注册后台刷新
    func handleSceneInactive() {
        hasFiredStartThisSession = false
        stopForegroundTimer()
        scheduleBackgroundRefresh()
    }
    
    // MARK: - Load & Reload
    
    func loadSchedule() {
        schedule = RecordingSchedule.load()
        LogManager.shared.info(.app, "RecordingScheduleService: loaded schedule, enabled=\(schedule?.enabled ?? false)")
    }
    
    private func reloadAndReschedule() {
        loadSchedule()
        
        guard let schedule = schedule, schedule.enabled else {
            cancelAllNotifications()
            stopForegroundTimer()
            LogManager.shared.info(.app, "RecordingScheduleService: schedule disabled, cleared notifications")
            return
        }
        
        // 首次启用时检查通知权限
        checkAndRequestNotificationPermission()
        
        // 规则变更，重置防重标记
        hasFiredStartThisSession = false
        
        scheduleNotifications()
        scheduleBackgroundRefresh()
        startForegroundTimer()
        
        // 规则变更后立即检查当前时段
        let result = schedule.isInActiveSlot()
        if result.active {
            activeSlotId = currentSlotId(slotIndex: result.slotIndex ?? 0)
            handleScheduleTrigger(action: "start", slotIndex: result.slotIndex ?? 0)
        }
        
        LogManager.shared.info(.app, "RecordingScheduleService: reloaded and rescheduled")
    }
    
    // MARK: - Notification Permission
    
    private func checkAndRequestNotificationPermission() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            if settings.authorizationStatus == .notDetermined {
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
                    LogManager.shared.info(.app, "RecordingScheduleService: notification permission \(granted ? "granted" : "denied")")
                }
            }
        }
    }
    
    // MARK: - Layer 1: Local Notifications
    
    func scheduleNotifications() {
        guard let schedule = schedule, schedule.enabled else { return }
        
        let center = UNUserNotificationCenter.current()
        
        // 清除旧的调度通知
        center.getPendingNotificationRequests { requests in
            let scheduleIDs = requests
                .filter { $0.content.categoryIdentifier == Self.startCategory || $0.content.categoryIdentifier == Self.stopCategory }
                .map { $0.identifier }
            center.removePendingNotificationRequests(withIdentifiers: scheduleIDs)
            
            // 注册未来 7 天的通知
            self.registerNotifications(for: schedule)
        }
    }
    
    private func registerNotifications(for schedule: RecordingSchedule) {
        let center = UNUserNotificationCenter.current()
        let calendar = Calendar.current
        let today = Date()
        
        for dayOffset in 0..<7 {
            guard let date = calendar.date(byAdding: .day, value: dayOffset, to: today) else { continue }
            
            // 检查这天是否应该生效
            guard schedule.shouldActivateToday(at: date) else { continue }
            
            let slots: [(TimeSlot, Int)] = {
                var result = [(schedule.timeSlot1, 0)]
                if let slot2 = schedule.timeSlot2 {
                    result.append((slot2, 1))
                }
                return result
            }()
            
            for (slot, slotIndex) in slots {
                // 开始通知
                registerSingleNotification(
                    center: center,
                    date: date,
                    hour: slot.startHour,
                    minute: slot.startMinute,
                    action: "start",
                    slotIndex: slotIndex,
                    dayOffset: dayOffset
                )
                
                // 结束通知
                registerSingleNotification(
                    center: center,
                    date: date,
                    hour: slot.endHour,
                    minute: slot.endMinute,
                    action: "stop",
                    slotIndex: slotIndex,
                    dayOffset: dayOffset
                )
            }
        }
        
        LogManager.shared.info(.app, "RecordingScheduleService: registered notifications for 7 days")
    }
    
    private func registerSingleNotification(
        center: UNUserNotificationCenter,
        date: Date,
        hour: Int,
        minute: Int,
        action: String,
        slotIndex: Int,
        dayOffset: Int
    ) {
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.hour = hour
        components.minute = minute
        components.second = 0
        
        // 跳过已过去的时间
        if let triggerDate = calendar.date(from: components), triggerDate <= Date() {
            return
        }
        
        let content = UNMutableNotificationContent()
        content.categoryIdentifier = action == "start" ? Self.startCategory : Self.stopCategory
        content.userInfo = [
            "action": action,
            "slotIndex": slotIndex
        ]
        
        if action == "start" {
            content.title = "🎙 Time to Record"
            content.body = "Let's get started"
            content.sound = .default
        } else {
            content.title = "🎙 Time to Stop"
            content.body = "That's a wrap"
            content.sound = .default
        }
        
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let identifier = "schedule_\(action)_slot\(slotIndex)_day\(dayOffset)"
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        
        center.add(request) { error in
            if let error = error {
                LogManager.shared.error(.app, "RecordingScheduleService: failed to add notification \(identifier): \(error.localizedDescription)")
            }
        }
    }
    
    private func cancelAllNotifications() {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            let scheduleIDs = requests
                .filter { $0.content.categoryIdentifier == Self.startCategory || $0.content.categoryIdentifier == Self.stopCategory }
                .map { $0.identifier }
            center.removePendingNotificationRequests(withIdentifiers: scheduleIDs)
        }
    }
    
    // MARK: - Layer 2: Background App Refresh
    
    func scheduleBackgroundRefresh() {
        guard let schedule = schedule, schedule.enabled else { return }
        guard let next = schedule.nextTriggerDate() else { return }
        
        // 直接在触发时间调度，用 max 保证不会调度到过去（至少 30 秒后）
        let refreshDate = max(next.date, Date().addingTimeInterval(30))
        
        WKApplication.shared().scheduleBackgroundRefresh(
            withPreferredDate: refreshDate,
            userInfo: ["type": "recordingSchedule"] as NSDictionary
        ) { error in
            if let error = error {
                LogManager.shared.error(.app, "RecordingScheduleService: background refresh schedule failed: \(error.localizedDescription)")
            } else {
                LogManager.shared.info(.app, "RecordingScheduleService: background refresh scheduled for \(refreshDate)")
            }
        }
    }
    
    /// 后台刷新入口 — 由 WKApplicationRefreshBackgroundTask 回调触发
    func handleBackgroundRefresh() {
        loadSchedule()
        guard let schedule = schedule, schedule.enabled else { return }
        
        let result = schedule.isInActiveSlot()
        if result.active {
            handleScheduleTrigger(action: "start", slotIndex: result.slotIndex ?? 0)
        } else if schedule.shouldActivateToday() {
            // 生效日的非活跃时段 — 触发 stop 确保录音不会超时段运行
            // 非生效日（如 weekdays 模式的周末）不触发 stop，避免中断手动录音
            handleScheduleTrigger(action: "stop", slotIndex: 0)
        }
        
        // 重新注册通知和下一次后台刷新
        scheduleNotifications()
        scheduleBackgroundRefresh()
    }
    
    // MARK: - Layer 3: Foreground Timer
    
    func startForegroundTimer() {
        stopForegroundTimer()
        
        guard let schedule = schedule, schedule.enabled else { return }
        
        foregroundTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.checkSchedule()
        }
        // 不在这里立即 checkSchedule()，由 handleSceneActive() 统一触发
    }
    
    func stopForegroundTimer() {
        foregroundTimer?.invalidate()
        foregroundTimer = nil
    }
    
    private func checkSchedule() {
        guard let schedule = schedule, schedule.enabled else { return }
        
        let result = schedule.isInActiveSlot()
        if result.active {
            let slotId = currentSlotId(slotIndex: result.slotIndex ?? 0)
            activeSlotId = slotId
            handleScheduleTrigger(action: "start", slotIndex: result.slotIndex ?? 0)
        } else if let prevSlotId = activeSlotId {
            // 已离开活跃时段，触发 stop
            activeSlotId = nil
            LogManager.shared.info(.app, "RecordingScheduleService: left active slot \(prevSlotId), triggering stop")
            handleScheduleTrigger(action: "stop", slotIndex: 0)
        }
    }
    
    // MARK: - Trigger Handler
    
    func handleScheduleTrigger(action: String, slotIndex: Int = 0) {
        guard let schedule = schedule, schedule.enabled else { return }
        
        if action == "start" {
            guard schedule.shouldActivateToday() else { return }
            guard schedule.isInActiveSlot().active else { return }
            
            // 检查手动停止标记
            let slotId = currentSlotId(slotIndex: slotIndex)
            if manualStopSlotId == slotId {
                LogManager.shared.debug(.app, "RecordingScheduleService: skipping auto-start, manual stop for \(slotId)")
                return
            }
            
            // 同一次前台会话内不重复触发 start
            if hasFiredStartThisSession {
                LogManager.shared.debug(.app, "RecordingScheduleService: skipping start, already fired this session")
                return
            }
            hasFiredStartThisSession = true
            
            LogManager.shared.info(.app, "RecordingScheduleService: triggering scheduled start for slot \(slotIndex)")
            NotificationCenter.default.post(name: .scheduledRecordingStart, object: nil)
            
        } else if action == "stop" {
            // 清除手动停止标记和 start 防重标记，允许下一个时段触发
            manualStopSlotId = nil
            hasFiredStartThisSession = false
            
            LogManager.shared.info(.app, "RecordingScheduleService: triggering scheduled stop for slot \(slotIndex)")
            NotificationCenter.default.post(name: .scheduledRecordingStop, object: nil)
        }
    }
    
    // MARK: - Manual Stop Tracking
    
    func markManualStop() {
        guard let schedule = schedule else { return }
        let result = schedule.isInActiveSlot()
        if result.active, let slotIndex = result.slotIndex {
            manualStopSlotId = currentSlotId(slotIndex: slotIndex)
            LogManager.shared.info(.app, "RecordingScheduleService: marked manual stop for \(manualStopSlotId ?? "")")
        }
    }
    
    private func currentSlotId(slotIndex: Int) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return "slot\(slotIndex)_\(formatter.string(from: Date()))"
    }
}

// MARK: - Notifications

extension Notification.Name {
    static let scheduledRecordingStart = Notification.Name("scheduledRecordingStart")
    static let scheduledRecordingStop = Notification.Name("scheduledRecordingStop")
}
