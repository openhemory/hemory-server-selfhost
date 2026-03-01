//
//  HomeView.swift
//  Hemory
//
//  首页视图 - 时间轴布局
//

import SwiftUI

// MARK: - Constants
private enum TimelineConfig {
    static let pixelsPerMinute: CGFloat = 0.8
    static let hourHeight: CGFloat = 60 * pixelsPerMinute // 48px per hour
    static let defaultStartHour: Int = 8
    static let defaultEndHour: Int = 23
}

struct HomeView: View {
    @Binding var showSidebar: Bool
    @Binding var isRecording: Bool
    @Binding var globalStatus: MainView.GlobalStatus
    @Binding var globalProgress: Double
    @Binding var conflictCount: Int
    var safeAreaTop: CGFloat = 0
    var bottomPadding: CGFloat = 120
    var onOpenSettings: () -> Void = {}
    
    @StateObject private var timelineViewModel = TimelineViewModel()
    @State private var showInsightModal = false
    @State private var showDatePicker = false
    @State private var pullOffset: CGFloat = 0
    @State private var isRefreshing = false
    @State private var readyToRefresh = false
    @State private var isDragging = false
    @State private var hasScrolledToWakeHour = false
    @State private var scrollProxy: ScrollViewProxy?
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var recordingVM = iPhoneRecordingViewModel.shared
    
    // MARK: - Timeline Tap Interaction State
    @State private var showTimelineActionMenu = false
    @State private var showCalendarEventAlert = false
    @State private var tappedCalendarEventTitle = ""
    @State private var tappedStartTime: Date = Date()
    @State private var showAudioImportSheet = false
    @State private var showSubtitleImportSheet = false
    @State private var pendingFileURL: URL?
    @State private var autoImportMessage: String?
    
    // MARK: - Indicator Drag State
    @State private var indicatorPinnedY: CGFloat? = nil
    @State private var isDraggingIndicator = false
    @State private var dragBaseY: CGFloat = 0
    
    private var currentHour: Int { Calendar.current.component(.hour, from: Date()) }
    private var currentMinute: Int { Calendar.current.component(.minute, from: Date()) }
    
    var body: some View {
        ZStack {
            backgroundDecorations
            
            VStack(spacing: 0) {
                headerView
                
                if globalStatus != .idle {
                    GlobalStatusBar(
                        status: globalStatus,
                        progress: globalProgress,
                        conflictCount: conflictCount,
                        onAction: { if globalStatus == .conflict { onOpenSettings() } },
                        onDismiss: { globalStatus = .idle }
                    )
                    .padding(.horizontal, HemorySpacing.md)
                }
                
                // 录音状态卡片 — 从顶部按钮下方展开
                if recordingVM.isSessionActive || recordingVM.showInterruptionWarning {
                    RecordingCardView(viewModel: recordingVM)
                        .padding(.horizontal, HemorySpacing.md)
                        .padding(.vertical, HemorySpacing.xs)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .animation(.easeInOut(duration: 0.25), value: recordingVM.isSessionActive)
                }
                
                // 日历选择器已移至 overlay 层，避免被遮罩拦截点击
                
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        // UIScrollView 偏移量观察器
                        ScrollOffsetObserver(pullOffset: $pullOffset, isDragging: $isDragging)
                            .frame(height: 0)
                        
                        // 离线提示 banner
                        if timelineViewModel.isOffline {
                            offlineBanner
                        }
                        
                        // 日期摘要栏
                        dateSummaryBar
                            .padding(.horizontal, HemorySpacing.md)
                            .padding(.bottom, HemorySpacing.sm)
                        
                        // 健康数据图层开关
                        if timelineViewModel.isHealthKitAvailable || timelineViewModel.isCalendarAuthorized {
                            HealthLayerToggleView(
                                showHeartRate: $timelineViewModel.showHeartRate,
                                showStepCount: $timelineViewModel.showStepCount,
                                showSleep: $timelineViewModel.showSleep,
                                showCalendar: $timelineViewModel.showCalendar
                            )
                            .padding(.bottom, HemorySpacing.sm)
                        }
                        
                        // 时间线视图
                        if timelineViewModel.isLoading && timelineViewModel.segments.isEmpty {
                            loadingView
                        } else {
                            realTimelineView
                        }
                    }
                    .padding(.bottom, bottomPadding)
                }
                .onChange(of: pullOffset) { _, newValue in
                    if newValue > PullToRefreshHeader.threshold {
                        readyToRefresh = true
                    }
                }
                .onChange(of: isDragging) { _, dragging in
                    if !dragging && readyToRefresh && !isRefreshing {
                        readyToRefresh = false
                        isRefreshing = true
                        Task {
                            await timelineViewModel.refreshTimeline()
                            isRefreshing = false
                        }
                    }
                    if !dragging {
                        readyToRefresh = false
                    }
                }
                .overlay(alignment: .top) {
                    PullToRefreshHeader(pullOffset: pullOffset, isRefreshing: isRefreshing)
                }
                .task {
                    await timelineViewModel.loadTimeline()
                    if !hasScrolledToWakeHour, let proxy = scrollProxy {
                        hasScrolledToWakeHour = true
                        scrollToWakeHour(proxy: proxy, source: "task(loadTimeline完成)")
                    }
                }
                .onChange(of: timelineViewModel.currentDate) { _, _ in
                    hasScrolledToWakeHour = false
                    indicatorPinnedY = nil
                    Task {
                        await timelineViewModel.loadTimeline()
                        if !hasScrolledToWakeHour, let proxy = scrollProxy {
                            hasScrolledToWakeHour = true
                            scrollToWakeHour(proxy: proxy, source: "onChange(日期切换)")
                        }
                    }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        Task { await timelineViewModel.loadTimeline() }
                    }
                }
                .onChange(of: recordingVM.isSessionActive) { _, newValue in
                    withAnimation { isRecording = newValue }
                }
                .onChange(of: appState.pendingImportAction) { _, action in
                    guard let action = action else { return }
                    appState.pendingImportAction = nil
                    consumeImportAction(action)
                }
                .onAppear {
                    if let action = appState.pendingImportAction {
                        appState.pendingImportAction = nil
                        consumeImportAction(action)
                    }
                }
            }
            
            if showInsightModal {
                InsightModal(isPresented: $showInsightModal, segments: timelineViewModel.segments)
            }
        }
        .overlay {
            if showDatePicker {
                ZStack {
                    Color.black.opacity(0.3)
                        .ignoresSafeArea()
                        .onTapGesture { withAnimation(.easeInOut(duration: 0.25)) { showDatePicker = false } }
                    
                    VStack {
                        datePickerCard
                            .padding(.horizontal, HemorySpacing.md)
                            .padding(.top, safeAreaTop + 60)
                        Spacer()
                    }
                }
                .transition(.opacity)
                .zIndex(99)
            }
        }
        .sheet(isPresented: $showAudioImportSheet, onDismiss: { pendingFileURL = nil }) {
            AudioImportView(
                isPresented: $showAudioImportSheet,
                initialStartTime: tappedStartTime,
                initialFileURL: pendingFileURL
            ) {
                Task { await timelineViewModel.refreshTimeline() }
            }
            .presentationDetents([.large])
        }
        .sheet(isPresented: $showSubtitleImportSheet, onDismiss: { pendingFileURL = nil }) {
            SubtitleImportView(
                isPresented: $showSubtitleImportSheet,
                initialStartTime: tappedStartTime,
                initialFileURL: pendingFileURL
            )
            .presentationDetents([.large])
        }
        .overlay(alignment: .top) {
            if let message = autoImportMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Text(message)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    Capsule()
                        .fill(Color.hemoryGray800.opacity(0.95))
                )
                .padding(.top, safeAreaTop + 60)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(200)
            }
        }
    }
    
    // MARK: - Background
    private var backgroundDecorations: some View {
        GeometryReader { geo in
            ZStack {
                Color.hemoryBackground
                Circle()
                    .fill(Color.hemoryBlue.opacity(0.1))
                    .frame(width: geo.size.width * 0.6)
                    .blur(radius: 100)
                    .offset(x: geo.size.width * 0.25, y: -geo.size.height * 0.1)
                Circle()
                    .fill(Color.hemoryPurple.opacity(0.1))
                    .frame(width: geo.size.width * 0.7)
                    .blur(radius: 120)
                    .offset(x: -geo.size.width * 0.25, y: geo.size.height * 0.2)
            }
        }
        .ignoresSafeArea()
    }
    
    // MARK: - Header
    private var headerView: some View {
        HStack {
            GlassButton(icon: "line.3.horizontal") {
                showSidebar = true
            }
            
            Spacer()
            
            HStack(spacing: 8) {
                Button {
                    showDatePicker = true
                } label: {
                    HStack(spacing: 6) {
                        Circle().fill(Color.hemoryBlue).frame(width: 6, height: 6)
                        Text(timelineViewModel.displayDate)
                            .font(HemoryFont.caption())
                            .foregroundColor(.hemoryBlue)
                    }
                }
                
                // AI Insight Button
                Button {
                    showInsightModal = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10))
                        Text("AI 洞察")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundColor(.hemoryPurple)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        LinearGradient(
                            colors: [Color.indigo.opacity(0.2), Color.purple.opacity(0.2)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .cornerRadius(20)
                    .overlay(
                        RoundedRectangle(cornerRadius: 20)
                            .stroke(Color.indigo.opacity(0.3), lineWidth: 1)
                    )
                }
            }
            
            Spacer()
            
            HStack(spacing: 12) {
                GlassButton(icon: "calendar") {
                    showDatePicker = true
                }
                
                if recordingVM.isSessionActive {
                    // 录音中：纯状态指示，不可点击
                    Image(systemName: "mic.fill")
                        .font(.system(size: 18))
                        .foregroundColor(.white)
                        .frame(width: 40, height: 40)
                        .background(Color.hemoryBlue)
                        .clipShape(Circle())
                        .shadow(color: .hemoryBlue.opacity(0.5), radius: 8)
                        .opacity(recordingVM.isPaused ? 0.6 : 1.0)
                        .modifier(PulseModifier(animate: recordingVM.isRecording && !recordingVM.isPaused))
                } else {
                    Button {
                        recordingVM.startRecording()
                        withAnimation { isRecording = true }
                    } label: {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 18))
                            .foregroundColor(.white)
                            .frame(width: 40, height: 40)
                            .background(Color.hemoryBlue)
                            .clipShape(Circle())
                            .shadow(color: .hemoryBlue.opacity(0.3), radius: 8)
                    }
                }
            }
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.top, safeAreaTop + HemorySpacing.md)
        .padding(.bottom, HemorySpacing.md)
    }
    
    // MARK: - Recording Card
    private var recordingCard: some View {
        CardView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Circle().fill(Color.hemoryBlue).frame(width: 8, height: 8)
                    Text("录音中").font(HemoryFont.caption()).foregroundColor(.hemoryBlue)
                    Spacer()
                    Text("00:32").font(.system(size: 14, design: .monospaced)).foregroundColor(.white)
                }
                
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        ForEach(0..<Int(geo.size.width / 5), id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.hemoryBlue.opacity(0.6))
                                .frame(width: 3, height: CGFloat.random(in: 10...40))
                        }
                    }
                }
                .frame(height: 50)
            }
        }
    }
    
    // MARK: - Offline Banner
    private var offlineBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 11))
            Text("离线模式 · 显示缓存数据")
                .font(.system(size: 11))
        }
        .foregroundColor(.hemoryYellow)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.hemoryYellow.opacity(0.08))
    }
    
    // MARK: - Date Summary Bar
    private var dateSummaryBar: some View {
        VStack(spacing: HemorySpacing.xs) {
            HStack(spacing: HemorySpacing.lg) {
                summaryItem(icon: "waveform", value: "\(timelineViewModel.sessionCount)", label: "会话")
                summaryItem(icon: "clock", value: formattedDuration, label: "时长")
                summaryItem(icon: "chart.bar.fill", value: "已覆盖\(timelineViewModel.coveragePercentage)%", label: "")
            }
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.vertical, HemorySpacing.sm)
        .background(Color.hemoryCard.opacity(0.5))
        .cornerRadius(HemoryRadius.md)
    }
    
    private var formattedDuration: String {
        let totalMinutes = timelineViewModel.totalDurationMs / 60000
        if totalMinutes < 60 {
            return "\(totalMinutes)分"
        }
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        return mins > 0 ? "\(hours)时\(mins)分" : "\(hours)时"
    }
    
    private func summaryItem(icon: String, value: String, label: String) -> some View {
        HStack(spacing: HemorySpacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundColor(.hemoryBlue)
            Text(value)
                .font(HemoryFont.headline(14))
                .foregroundColor(.white)
            Text(label)
                .font(HemoryFont.caption())
                .foregroundColor(.hemoryGray400)
        }
    }
    
    // MARK: - Real Timeline View
    private var realTimelineView: some View {
        return ScrollViewReader { proxy in
            ZStack(alignment: .topLeading) {
                // Hour grid layer — 固定 24 小时
                VStack(spacing: 0) {
                    ForEach(0..<24, id: \.self) { hour in
                        let isToday = Calendar.current.isDateInToday(timelineViewModel.currentDate)
                        let isPast = isToday ? hour < currentHour : true
                        
                        HourRow(
                            hour: hour,
                            isPast: isPast,
                            isCurrentHour: isToday && hour == currentHour,
                            currentMinute: currentMinute,
                            onTap: {}
                        )
                    }
                }
                
                // Sleep overlay (transparent red blocks)
                ForEach(timelineViewModel.sleepDisplaySamples) { sample in
                    if !sample.isFallback && !timelineViewModel.showSleep {
                        EmptyView()
                    } else {
                        sleepBlock(sample, rangeStart: 0)
                    }
                }
                
                // Segment color blocks layer (background overlay)
                ForEach(timelineViewModel.segments) { segment in
                    segmentColorBlock(segment, rangeStart: 0)
                }
                
                // 前一天跨夜录音块（从 00:00 开始）
                ForEach(timelineViewModel.crossMidnightSegments) { xmid in
                    crossMidnightBlock(xmid)
                }
                
                // Heart rate overlay
                if timelineViewModel.showHeartRate && !timelineViewModel.healthData.heartRates.isEmpty {
                    HeartRateOverlayView(samples: timelineViewModel.healthData.heartRates, hourHeight: TimelineConfig.hourHeight, leadingOffset: 60)
                }
                
                // Step count overlay
                if timelineViewModel.showStepCount && !timelineViewModel.healthData.stepCounts.isEmpty {
                    StepCountOverlayView(samples: timelineViewModel.healthData.stepCounts, hourHeight: TimelineConfig.hourHeight, leadingOffset: 60)
                }
                
                // Calendar overlay (above segments, below current time indicator)
                if timelineViewModel.showCalendar && !timelineViewModel.calendarEvents.isEmpty {
                    CalendarOverlayView(events: timelineViewModel.calendarEvents, hourHeight: TimelineConfig.hourHeight, leadingOffset: 60)
                }
                
                // Tap interaction overlay (captures taps, moves indicator then acts)
                Color.clear
                    .frame(height: 24 * TimelineConfig.hourHeight)
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        let y = location.y
                        let clampedY = max(0, min(24 * TimelineConfig.hourHeight - 1, y))
                        withAnimation(.easeOut(duration: 0.2)) {
                            indicatorPinnedY = clampedY
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                            handleTimelineTap(at: clampedY)
                        }
                    }
                
                // Current time indicator (topmost layer, draggable)
                let isToday = Calendar.current.isDateInToday(timelineViewModel.currentDate)
                let currentTimeY: CGFloat = isToday
                    ? CGFloat(currentHour) * TimelineConfig.hourHeight + CGFloat(currentMinute) * TimelineConfig.pixelsPerMinute
                    : 10 * TimelineConfig.hourHeight // 非当天默认 10:00
                let indicatorY = indicatorPinnedY ?? currentTimeY
                let totalMinutes = max(0, min(24 * 60 - 1, Int(indicatorY / TimelineConfig.pixelsPerMinute)))
                let displayHour = totalMinutes / 60
                let displayMinute = totalMinutes % 60
                
                CurrentTimeIndicator(hour: displayHour, minute: displayMinute, isDragging: isDraggingIndicator)
                    .frame(height: 44)
                    .contentShape(Rectangle())
                    .offset(y: indicatorY - 22)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 4, coordinateSpace: .local)
                            .onChanged { value in
                                if !isDraggingIndicator {
                                    isDraggingIndicator = true
                                    dragBaseY = indicatorPinnedY ?? currentTimeY
                                }
                                indicatorPinnedY = max(0, min(24 * TimelineConfig.hourHeight - 1, dragBaseY + value.translation.height))
                            }
                            .onEnded { _ in
                                isDraggingIndicator = false
                                if let y = indicatorPinnedY {
                                    let minutes = minutesFromY(y)
                                    tappedStartTime = roundToHalfHour(minutes)
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                        showTimelineActionMenu = true
                                    }
                                }
                            }
                    )
                    .zIndex(10)
                
                // Inline action menu (positioned near indicator)
                if showTimelineActionMenu {
                    let menuAbove = indicatorY > 12 * TimelineConfig.hourHeight
                    let menuY = menuAbove ? indicatorY - 8 : indicatorY + 8
                    
                    // Dismiss backdrop
                    Color.clear
                        .frame(height: 24 * TimelineConfig.hourHeight)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.easeOut(duration: 0.2)) {
                                showTimelineActionMenu = false
                            }
                        }
                        .zIndex(15)
                    
                    TimelineActionMenu(
                        onImportAudio: {
                            withAnimation(.easeOut(duration: 0.15)) { showTimelineActionMenu = false }
                            showAudioImportSheet = true
                        },
                        onImportSubtitle: {
                            withAnimation(.easeOut(duration: 0.15)) { showTimelineActionMenu = false }
                            showSubtitleImportSheet = true
                        },
                        onDismiss: {
                            withAnimation(.easeOut(duration: 0.2)) { showTimelineActionMenu = false }
                        }
                    )
                    .offset(y: menuY)
                    .transition(.scale(scale: 0.85, anchor: menuAbove ? .bottom : .top).combined(with: .opacity))
                    .zIndex(20)
                }
            }
            .onAppear {
                scrollProxy = proxy
            }
        }
        .alert("日程详情", isPresented: $showCalendarEventAlert) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("\(tappedCalendarEventTitle)\n\n日程详情 - 即将支持")
        }
        .alert("录音太短", isPresented: $recordingVM.showTooShortHint) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("录音时长不足 10 秒，已自动丢弃")
        }
    }
    
    /// 消费导入动作（onChange 和 onAppear 共用）
    private func consumeImportAction(_ action: ImportAction) {
        let now = Date()
        let cal = Calendar.current
        let minute = cal.component(.minute, from: now)
        let roundedMinute = minute < 30 ? 0 : 30
        var components = cal.dateComponents([.year, .month, .day, .hour], from: now)
        components.minute = roundedMinute
        let defaultStart = cal.date(from: components) ?? now
        
        switch action {
        case .audio(let fileURL):
            if let fileURL = fileURL {
                autoImportFile(fileURL)
            } else {
                tappedStartTime = defaultStart
                pendingFileURL = nil
                showAudioImportSheet = true
            }
        case .subtitle(let fileURL):
            tappedStartTime = defaultStart
            pendingFileURL = fileURL
            showSubtitleImportSheet = true
        }
    }
    
    /// 外部分享文件自动导入：quickImport + 后台转码，无需手动操作
    private func autoImportFile(_ fileURL: URL) {
        let accessGranted = fileURL.startAccessingSecurityScopedResource()
        print("[HomeView] 自动导入: \(fileURL.lastPathComponent), securityAccess=\(accessGranted)")
        
        let startTime = Date()
        
        Task {
            do {
                let metadata = try await AudioImportProcessor.shared.quickImport(
                    sourceURL: fileURL,
                    startTime: startTime
                )
                
                withAnimation(.easeInOut(duration: 0.3)) {
                    autoImportMessage = "已导入: \(fileURL.lastPathComponent)"
                }
                
                Task {
                    try? await AudioImportProcessor.shared.processTranscode(
                        sessionId: metadata.sessionId
                    ) { _ in }
                    await timelineViewModel.refreshTimeline()
                }
                
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                withAnimation(.easeInOut(duration: 0.3)) {
                    autoImportMessage = nil
                }
            } catch {
                print("[HomeView] 自动导入失败: \(error.localizedDescription)")
                tappedStartTime = startTime
                pendingFileURL = fileURL
                showAudioImportSheet = true
                return
            }
            
            fileURL.stopAccessingSecurityScopedResource()
        }
    }
    
    /// 命中检测结果
    private enum TapHitResult {
        case conversation(TimelineSegment)
        case crossMidnight(CrossMidnightSegment)
        case calendarEvent(CalendarEvent)
        case emptyTime(Date)
    }
    
    /// y 坐标换算为当天的分钟数
    private func minutesFromY(_ y: CGFloat) -> Int {
        let minutes = Int(y / TimelineConfig.pixelsPerMinute)
        return max(0, min(minutes, 24 * 60 - 1))
    }
    
    /// 将分钟数取整到最近的整点或半点
    private func roundToHalfHour(_ totalMinutes: Int) -> Date {
        let hour = totalMinutes / 60
        let minute = totalMinutes % 60
        let roundedMinute = minute < 30 ? 0 : 30
        var components = Calendar.current.dateComponents([.year, .month, .day], from: timelineViewModel.currentDate)
        components.hour = hour
        components.minute = roundedMinute
        components.second = 0
        return Calendar.current.date(from: components) ?? timelineViewModel.currentDate
    }
    
    /// 检测点击位置命中了什么
    private func hitTest(minutes: Int) -> TapHitResult {
        let cal = Calendar.current
        
        // 优先级 1: 对话块（convId 不为空的 segment）
        for segment in timelineViewModel.segments {
            guard segment.convId != nil else { continue }
            let startMin = cal.component(.hour, from: segment.startDate) * 60 + cal.component(.minute, from: segment.startDate)
            let endMin = cal.component(.hour, from: segment.endDate) * 60 + cal.component(.minute, from: segment.endDate)
            let effectiveEnd = max(endMin, startMin + 1)
            if minutes >= startMin && minutes < effectiveEnd {
                return .conversation(segment)
            }
        }
        
        // 优先级 2: 跨午夜录音块（从 00:00 开始到 endDate）
        for xmid in timelineViewModel.crossMidnightSegments {
            let endMin = cal.component(.hour, from: xmid.endDate) * 60 + cal.component(.minute, from: xmid.endDate)
            if minutes >= 0 && minutes < max(endMin, 1) {
                return .crossMidnight(xmid)
            }
        }
        
        // 优先级 3: 日程块
        for event in timelineViewModel.calendarEvents {
            let startMin = cal.component(.hour, from: event.startDate) * 60 + cal.component(.minute, from: event.startDate)
            let endMin = cal.component(.hour, from: event.endDate) * 60 + cal.component(.minute, from: event.endDate)
            let effectiveEnd = event.isAllDay ? 24 * 60 : max(endMin, startMin + 1)
            if minutes >= startMin && minutes < effectiveEnd {
                return .calendarEvent(event)
            }
        }
        
        // 优先级 3: 空白时间区域
        return .emptyTime(roundToHalfHour(minutes))
    }
    
    /// 处理时间线点击（indicator 已移动到位）
    private func handleTimelineTap(at y: CGFloat) {
        let minutes = minutesFromY(y)
        let result = hitTest(minutes: minutes)
        
        switch result {
        case .conversation:
            break
        case .crossMidnight:
            break
        case .calendarEvent(let event):
            tappedCalendarEventTitle = event.title
            showCalendarEventAlert = true
        case .emptyTime(let startTime):
            tappedStartTime = startTime
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                showTimelineActionMenu = true
            }
        }
    }
    
    private func scrollToWakeHour(proxy: ScrollViewProxy, source: String) {
        let wakeTimeStr: String
        if let wt = timelineViewModel.healthData.wakeTime {
            let h = Calendar.current.component(.hour, from: wt)
            let m = Calendar.current.component(.minute, from: wt)
            wakeTimeStr = String(format: "%02d:%02d", h, m)
        } else {
            wakeTimeStr = "nil"
        }
        let defaultHour = timelineViewModel.defaultWakeHour
        let udRaw = UserDefaults.standard.object(forKey: "timeline.defaultWakeHour")
        let targetHour = timelineViewModel.wakeUpHour
        let scrollTo = max(0, targetHour)
        
        print("========== [HomeView] 滚动调试 (\(source)) ==========")
        print("  healthData.wakeTime = \(wakeTimeStr)")
        print("  UserDefaults[timeline.defaultWakeHour] = \(String(describing: udRaw))")
        print("  defaultWakeHour = \(defaultHour)")
        print("  wakeUpHour (computed) = \(targetHour)")
        print("  scrollTo id = \(scrollTo) (即 \(String(format: "%02d:00", scrollTo)) 行)")
        print("  sleepSamples count = \(timelineViewModel.healthData.sleepSamples.count)")
        print("  sleepDisplaySamples count = \(timelineViewModel.sleepDisplaySamples.count)")
        print("  currentDate = \(timelineViewModel.dateString)")
        print("==========================================")
        
        proxy.scrollTo(scrollTo, anchor: .top)
    }
    
    /// 睡眠红色透明块（实际数据为实心，回退数据为虚线）
    /// 跨天睡眠块截断到当天 23:59:59
    private func sleepBlock(_ sample: SleepSample, rangeStart: Int) -> some View {
        let startHour = Calendar.current.component(.hour, from: sample.startDate)
        let startMinute = Calendar.current.component(.minute, from: sample.startDate)
        let minutesFromRangeStart = (startHour - rangeStart) * 60 + startMinute
        let yOffset = CGFloat(minutesFromRangeStart) * TimelineConfig.pixelsPerMinute
        
        // 截断到当天 23:59:59
        let maxMinutesInDay = (24 - rangeStart) * 60 - minutesFromRangeStart
        let rawDurationMinutes = Int(sample.endDate.timeIntervalSince(sample.startDate) / 60)
        let durationMinutes = min(rawDurationMinutes, maxMinutesInDay)
        let height = max(CGFloat(durationMinutes) * TimelineConfig.pixelsPerMinute, 4)
        
        return Group {
            if sample.isFallback {
                // 小点块：无睡眠数据时的占位显示
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(Color.hemoryRed.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    .background(Color.hemoryRed.opacity(0.03))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .frame(height: height)
                    .padding(.leading, 60)
                    .padding(.trailing, HemorySpacing.md)
                    .offset(y: yOffset)
            } else {
                // 实心块：有实际睡眠数据
                Rectangle()
                    .fill(Color.hemoryRed.opacity(0.15))
                    .frame(height: height)
                    .padding(.leading, 60)
                    .padding(.trailing, HemorySpacing.md)
                    .offset(y: yOffset)
            }
        }
        .allowsHitTesting(false)
    }
    
    /// 纯色块，严格按 startTime ~ endTime 对齐时间线
    /// 跨天录音块截断到当天 23:59:59
    private func segmentColorBlock(_ segment: TimelineSegment, rangeStart: Int) -> some View {
        let cal = Calendar.current
        let startHour = cal.component(.hour, from: segment.startDate)
        let startMinute = cal.component(.minute, from: segment.startDate)
        let startSecond = cal.component(.second, from: segment.startDate)
        let startTotalMinutes = CGFloat((startHour - rangeStart) * 60 + startMinute) + CGFloat(startSecond) / 60.0
        let yOffset = startTotalMinutes * TimelineConfig.pixelsPerMinute
        
        let endHour = cal.component(.hour, from: segment.endDate)
        let endMinute = cal.component(.minute, from: segment.endDate)
        let endSecond = cal.component(.second, from: segment.endDate)
        let endTotalMinutes = CGFloat((endHour - rangeStart) * 60 + endMinute) + CGFloat(endSecond) / 60.0
        
        // 截断到当天 23:59:59
        let maxMinutes = CGFloat((24 - rangeStart) * 60)
        let clampedEnd = min(endTotalMinutes, maxMinutes)
        let rawHeight = (clampedEnd - startTotalMinutes) * TimelineConfig.pixelsPerMinute
        let height = max(rawHeight, 6)
        
        let fillColor: Color = {
            switch segment.status {
            case .uploaded: return .hemoryBlue.opacity(0.12)
            case .processed: return .hemoryBlue.opacity(0.2)
            case .failed: return .hemoryRed.opacity(0.12)
            }
        }()
        
        return RoundedRectangle(cornerRadius: 4)
            .fill(fillColor)
            .frame(height: height)
            .padding(.leading, 60)
            .padding(.trailing, HemorySpacing.md)
            .offset(y: yOffset)
            .allowsHitTesting(false)
    }
    
    /// 前一天跨夜录音块：从 00:00 开始，截断到 endDate
    private func crossMidnightBlock(_ xmid: CrossMidnightSegment) -> some View {
        let cal = Calendar.current
        let endHour = cal.component(.hour, from: xmid.endDate)
        let endMinute = cal.component(.minute, from: xmid.endDate)
        let endSecond = cal.component(.second, from: xmid.endDate)
        let endTotalMinutes = CGFloat(endHour * 60 + endMinute) + CGFloat(endSecond) / 60.0
        let clampedMinutes = min(endTotalMinutes, CGFloat(24 * 60))
        let height = max(clampedMinutes * TimelineConfig.pixelsPerMinute, 6)
        
        let fillColor: Color = {
            switch xmid.status {
            case .uploaded: return .hemoryBlue.opacity(0.12)
            case .processed: return .hemoryBlue.opacity(0.2)
            case .failed: return .hemoryRed.opacity(0.12)
            }
        }()
        
        return RoundedRectangle(cornerRadius: 4)
            .fill(fillColor)
            .frame(height: height)
            .padding(.leading, 60)
            .padding(.trailing, HemorySpacing.md)
            .offset(y: 0) // 从 00:00 开始
            .allowsHitTesting(false)
    }
    
    private func calculateTimeRange() -> (start: Int, end: Int) {
        let isToday = Calendar.current.isDateInToday(timelineViewModel.currentDate)
        
        guard !timelineViewModel.segments.isEmpty else {
            if isToday {
                let start = max(0, min(TimelineConfig.defaultStartHour, currentHour - 1))
                let end = max(TimelineConfig.defaultEndHour, currentHour + 1)
                return (start, min(23, end))
            }
            return (TimelineConfig.defaultStartHour, TimelineConfig.defaultEndHour)
        }
        
        let hours = timelineViewModel.segments.map { segment -> Int in
            Calendar.current.component(.hour, from: segment.startDate)
        }
        
        guard let minHour = hours.min(), let maxHour = hours.max() else {
            return (TimelineConfig.defaultStartHour, TimelineConfig.defaultEndHour)
        }
        
        // 扩展范围：前后各留 1 小时空白
        var start = max(0, minHour - 1)
        var end = min(23, maxHour + 1)
        
        // 今天确保包含当前小时
        if isToday {
            start = min(start, max(0, currentHour - 1))
            end = max(end, min(23, currentHour + 1))
        }
        
        return (start, end)
    }
    
    // MARK: - Loading & Empty States
    private var loadingView: some View {
        VStack(spacing: HemorySpacing.md) {
            Spacer()
            ProgressView()
                .tint(.hemoryBlue)
            Text("加载时间线...")
                .font(HemoryFont.body())
                .foregroundColor(.hemoryGray400)
            Spacer()
        }
        .frame(height: 300)
    }
    
    private var emptyStateView: some View {
        VStack(spacing: HemorySpacing.md) {
            Spacer()
            Image(systemName: "waveform.slash")
                .font(.system(size: 48))
                .foregroundColor(.hemoryGray600)
            Text("这天还没有录音")
                .font(HemoryFont.headline())
                .foregroundColor(.hemoryGray400)
            Text("戴上 Watch 开始录音吧")
                .font(HemoryFont.body())
                .foregroundColor(.hemoryGray500)
            Spacer()
        }
        .frame(height: 300)
    }
    
    // MARK: - Date Picker Card (从顶部展开，与录音卡片同风格)
    private var datePickerCard: some View {
        VStack(spacing: 0) {
            HStack {
                Button("取消") { withAnimation(.easeInOut(duration: 0.25)) { showDatePicker = false } }
                    .font(HemoryFont.body())
                    .foregroundColor(.hemoryBlue)
                Spacer()
                Text("选择日期")
                    .font(HemoryFont.headline())
                    .foregroundColor(.white)
                Spacer()
                Button("今天") {
                    timelineViewModel.goToDate(Date())
                    withAnimation(.easeInOut(duration: 0.25)) { showDatePicker = false }
                }
                .font(HemoryFont.body())
                .foregroundColor(.hemoryBlue)
            }
            .padding(.horizontal, HemorySpacing.md)
            .padding(.top, 12)
            .padding(.bottom, 4)
            
            DatePicker(
                "选择日期",
                selection: Binding(
                    get: { timelineViewModel.currentDate },
                    set: { date in
                        timelineViewModel.goToDate(date)
                    }
                ),
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .tint(.hemoryBlue)
            .padding(.horizontal, HemorySpacing.sm)
            .padding(.bottom, HemorySpacing.sm)
        }
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.hemoryCard.opacity(0.95))
        )
    }
}

// MARK: - Hour Row
struct HourRow: View {
    let hour: Int
    let isPast: Bool
    let isCurrentHour: Bool
    let currentMinute: Int
    var onTap: () -> Void = {}
    
    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                Text(String(format: "%02d:00", hour))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundColor(isPast ? .hemoryGray700 : .hemoryGray600)
                    .frame(width: 50, alignment: .leading)
                
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Color.hemoryGray800.opacity(isPast ? 0.3 : 0.6))
                        .frame(height: 1)
                }
            }
            .padding(.horizontal, HemorySpacing.md)
            
            Spacer()
        }
        .frame(height: TimelineConfig.hourHeight)
        .opacity(isPast ? 0.4 : 1)
        .id(hour)
    }
}

// MARK: - Current Time Indicator
struct CurrentTimeIndicator: View {
    let hour: Int
    let minute: Int
    var isDragging: Bool = false
    
    var body: some View {
        HStack(spacing: 0) {
            Text(String(format: "%02d:%02d", hour, minute))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.hemoryRed)
                .cornerRadius(4)
                .scaleEffect(isDragging ? 1.15 : 1.0)
            
            Rectangle()
                .fill(Color.hemoryRed)
                .frame(height: isDragging ? 2 : 1)
                .shadow(color: .hemoryRed.opacity(0.5), radius: isDragging ? 6 : 4)
            
            Circle()
                .fill(Color.hemoryRed)
                .frame(width: 6, height: 6)
        }
        .animation(.easeInOut(duration: 0.15), value: isDragging)
    }
}



// MARK: - Timeline Action Menu
struct TimelineActionMenu: View {
    let onImportAudio: () -> Void
    let onImportSubtitle: () -> Void
    let onDismiss: () -> Void
    
    var body: some View {
        VStack(spacing: 0) {
            menuRow(icon: "waveform.badge.plus", label: "导入录音", action: onImportAudio)
            
            Divider()
                .background(Color.hemoryGray700.opacity(0.4))
            
            menuRow(icon: "text.badge.plus", label: "导入对话字幕", action: onImportSubtitle)
        }
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .frame(width: 200)
        .padding(.leading, 60)
    }
    
    private func menuRow(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .foregroundColor(.hemoryBlue)
                    .frame(width: 24)
                Text(label)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - AI Insight Modal
struct InsightModal: View {
    @Binding var isPresented: Bool
    let segments: [TimelineSegment]
    
    @State private var isLoading = true
    @State private var insight = ""
    
    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { isPresented = false }
            
            VStack(spacing: HemorySpacing.md) {
                HStack {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .foregroundColor(.hemoryBlue)
                        Text("AI 每日洞察")
                            .font(HemoryFont.headline())
                            .foregroundColor(.white)
                    }
                    Spacer()
                    Button { isPresented = false } label: {
                        Image(systemName: "xmark")
                            .foregroundColor(.hemoryGray500)
                    }
                }
                
                if isLoading {
                    VStack(spacing: 12) {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: .hemoryBlue))
                        Text("AI 正在分析你的时间流...")
                            .font(HemoryFont.caption())
                            .foregroundColor(.hemoryGray500)
                    }
                    .frame(height: 100)
                } else {
                    Text(insight)
                        .font(HemoryFont.body())
                        .foregroundColor(.hemoryGray300)
                        .multilineTextAlignment(.leading)
                }
                
                Button {
                    isPresented = false
                } label: {
                    Text("知道了")
                        .font(HemoryFont.body())
                        .foregroundColor(.hemoryBlue)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(Color.hemoryBlue.opacity(0.2))
                        .cornerRadius(HemoryRadius.md)
                }
            }
            .padding(HemorySpacing.lg)
            .background(Color(hex: "1A1A26"))
            .cornerRadius(HemoryRadius.xl)
            .padding(.horizontal, HemorySpacing.lg)
        }
        .onAppear {
            generateInsight()
        }
    }
    
    private func generateInsight() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            let completedCount = segments.filter { $0.status == .processed }.count
            let hour = Calendar.current.component(.hour, from: Date())
            let minute = Calendar.current.component(.minute, from: Date())
            
            var healthTip = "保持专注，你做得很棒！"
            if hour >= 14 && hour < 16 {
                healthTip = "下午茶时间到了，起来活动一下吧！"
            } else if hour >= 12 && hour < 14 {
                healthTip = "午餐时间，记得好好吃饭哦！"
            }
            
            insight = """
            📊 今日繁忙程度：中等
            
            接下来最重要的事项：
            \(completedCount > 0 ? "你今天已经完成了 \(completedCount) 个录音会话，继续保持！" : "今天还没有录音记录，开始你的第一个会话吧！")
            
            健康建议：
            现在是 \(hour):\(String(format: "%02d", minute))，\(healthTip)
            """
            
            isLoading = false
        }
    }
}

// MARK: - Conversation Item Model (used by DetailView)
struct ConversationItem: Identifiable {
    let id = UUID()
    let title: String
    let time: String
    let duration: String
    let participants: [String]
    let summary: String
    let category: String
    let hotspots: Int
    var isScheduled: Bool = false
    var autoRecord: Bool = false
    var energy: [Int] = []
    var coreTakeaways: [String] = []
    
    var speakerData: [SpeakerData] {
        let colors: [Color] = [.blue, .purple, .orange, .green, .pink]
        let count = participants.count
        guard count > 0 else { return [] }
        let basePercent = 100 / count
        return participants.enumerated().map { index, name in
            SpeakerData(
                name: name,
                color: colors[index % colors.count],
                percent: index == 0 ? basePercent + (100 % count) : basePercent
            )
        }
    }
    
    static let mockData: [ConversationItem] = [
        ConversationItem(
            title: "产品需求评审会 - V2.0",
            time: "10:30",
            duration: "45:20",
            participants: ["Alex", "Sarah", "Lily"],
            summary: "讨论了V2.0版本的核心功能，确定了导入流程的优化方案",
            category: "Review",
            hotspots: 4,
            energy: [10, 25, 40, 35, 80, 95, 60, 40, 20, 15, 30, 50, 75, 85, 55, 30],
            coreTakeaways: ["确定了无感化导入方案", "使用 Dynamic Island 风格提示", "灰度发布到 10% 用户"]
        ),
        ConversationItem(
            title: "午餐闲聊：AI的未来",
            time: "12:30",
            duration: "20:15",
            participants: ["Alex", "Me"],
            summary: "聊了聊AI发展趋势和对工作的影响",
            category: "闲聊",
            hotspots: 0,
            energy: [10, 20, 30, 20, 10, 20, 30, 40, 30, 20]
        ),
        ConversationItem(
            title: "硬件堆叠架构初审",
            time: "16:00",
            duration: "1h 05m",
            participants: ["Mike", "Dave", "Sarah"],
            summary: "确定了散热板面积需扩大15%",
            category: "Review",
            hotspots: 2,
            energy: [20, 30, 50, 40, 60, 50, 40, 30, 20, 40, 60, 80, 60, 40, 20, 10],
            coreTakeaways: ["散热板面积需扩大 15%", "天线位置需避开金属中框", "电池堆叠方案需在下周二前完成"]
        )
    ]
}

struct SpeakerData: Identifiable {
    let id = UUID()
    let name: String
    let color: Color
    let percent: Int
}

#Preview {
    HomeView(
        showSidebar: .constant(false),
        isRecording: .constant(false),
        globalStatus: .constant(.idle),
        globalProgress: .constant(0),
        conflictCount: .constant(0)
    )
}
