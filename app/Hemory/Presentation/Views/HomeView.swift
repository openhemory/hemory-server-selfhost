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
    static let startHour: Int = 8
    static let endHour: Int = 23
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
    var onOpenCalendar: () -> Void = {}
    
    @State private var conversations: [ConversationItem] = ConversationItem.mockData
    @State private var scheduledEvents: [ConversationItem] = []
    @State private var selectedConversation: ConversationItem?
    @State private var showScheduleModal = false
    @State private var selectedHour: Int = 9
    @State private var showInsightModal = false
    
    private var currentHour: Int { Calendar.current.component(.hour, from: Date()) }
    private var currentMinute: Int { Calendar.current.component(.minute, from: Date()) }
    
    private var todayEvents: [ConversationItem] {
        (conversations + scheduledEvents).sorted { timeToMinutes($0.time) < timeToMinutes($1.time) }
    }
    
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
                
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        if isRecording {
                            recordingCard
                                .padding(.horizontal, HemorySpacing.md)
                                .padding(.bottom, HemorySpacing.md)
                        }
                        
                        // Timeline Layout
                        TimelineView(
                            events: todayEvents,
                            currentHour: currentHour,
                            currentMinute: currentMinute,
                            onHourClick: { hour in
                                selectedHour = hour
                                showScheduleModal = true
                            },
                            onEventClick: { event in
                                selectedConversation = event
                            }
                        )
                    }
                    .padding(.bottom, bottomPadding)
                }
            }
            
            if showScheduleModal {
                ScheduleModal(
                    isPresented: $showScheduleModal,
                    selectedHour: selectedHour,
                    onConfirm: { title, autoRecord in
                        let newEvent = ConversationItem(
                            title: title,
                            time: String(format: "%02d:00", selectedHour),
                            duration: "1h",
                            participants: [],
                            summary: "",
                            category: "预约",
                            hotspots: 0,
                            isScheduled: true,
                            autoRecord: autoRecord
                        )
                        scheduledEvents.append(newEvent)
                    }
                )
            }
            
            if showInsightModal {
                InsightModal(isPresented: $showInsightModal, events: todayEvents)
            }
        }
        .fullScreenCover(item: $selectedConversation) { conversation in
            DetailView(conversation: conversation, safeAreaTop: safeAreaTop)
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
                HStack(spacing: 6) {
                    Circle().fill(Color.hemoryBlue).frame(width: 6, height: 6)
                    Text("今天").font(HemoryFont.caption()).foregroundColor(.hemoryBlue)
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
                    onOpenCalendar()
                }
                
                Button {
                    withAnimation { isRecording.toggle() }
                } label: {
                    Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                        .font(.system(size: 18))
                        .foregroundColor(.white)
                        .frame(width: 40, height: 40)
                        .background(isRecording ? Color.hemoryRed : Color.hemoryBlue)
                        .clipShape(Circle())
                        .shadow(color: isRecording ? .hemoryRed.opacity(0.5) : .hemoryBlue.opacity(0.3), radius: 8)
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
                    Circle().fill(Color.hemoryRed).frame(width: 8, height: 8)
                    Text("录音中").font(HemoryFont.caption()).foregroundColor(.hemoryRed)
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
    
    private func timeToMinutes(_ timeStr: String) -> Int {
        let parts = timeStr.split(separator: ":")
        guard parts.count >= 2,
              let h = Int(parts[0]),
              let m = Int(parts[1]) else { return 0 }
        return h * 60 + m
    }
}

// MARK: - Timeline View
struct TimelineView: View {
    let events: [ConversationItem]
    let currentHour: Int
    let currentMinute: Int
    var onHourClick: (Int) -> Void = { _ in }
    var onEventClick: (ConversationItem) -> Void = { _ in }
    
    var body: some View {
        VStack(spacing: 0) {
            ForEach(TimelineConfig.startHour...TimelineConfig.endHour, id: \.self) { hour in
                let eventsInHour = events.filter { eventStartsInHour($0, hour: hour) }
                let isPast = hour < currentHour
                
                ZStack(alignment: .top) {
                    // Hour Row
                    HourRow(
                        hour: hour,
                        isPast: isPast,
                        isCurrentHour: hour == currentHour,
                        currentMinute: currentMinute,
                        onTap: { onHourClick(hour) }
                    )
                    
                    // Events in this hour
                    if !eventsInHour.isEmpty {
                        VStack(spacing: 8) {
                            ForEach(eventsInHour) { event in
                                TimelineEventCard(event: event) {
                                    onEventClick(event)
                                }
                            }
                        }
                        .padding(.leading, 60)
                        .padding(.trailing, HemorySpacing.md)
                        .padding(.top, 20)
                    }
                }
            }
            
            // End time marker
            HStack {
                Text(String(format: "%02d:00", TimelineConfig.endHour))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundColor(.hemoryGray600)
                    .frame(width: 50, alignment: .leading)
                
                Rectangle()
                    .fill(Color.hemoryGray800.opacity(0.6))
                    .frame(height: 1)
            }
            .padding(.horizontal, HemorySpacing.md)
            .padding(.top, 8)
        }
    }
    
    private func eventStartsInHour(_ event: ConversationItem, hour: Int) -> Bool {
        let parts = event.time.split(separator: ":")
        guard let eventHour = Int(parts.first ?? "") else { return false }
        return eventHour == hour
    }
}

// MARK: - Hour Row
struct HourRow: View {
    let hour: Int
    let isPast: Bool
    let isCurrentHour: Bool
    let currentMinute: Int
    var onTap: () -> Void = {}
    
    @State private var isHovered = false
    
    var body: some View {
        Button(action: { if !isPast { onTap() } }) {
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
                        
                        // Current time indicator
                        if isCurrentHour {
                            CurrentTimeIndicator(minute: currentMinute)
                        }
                        
                        // Add button on hover (for non-past hours)
                        if !isPast {
                            HStack {
                                Spacer()
                                Image(systemName: "plus")
                                    .font(.system(size: 12))
                                    .foregroundColor(.hemoryBlue)
                                    .padding(6)
                                    .background(Color.hemoryCard)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(Color.hemoryBlue.opacity(0.3), lineWidth: 1))
                                    .opacity(isHovered ? 1 : 0)
                                Spacer()
                            }
                        }
                    }
                }
                .padding(.horizontal, HemorySpacing.md)
                
                Spacer()
            }
            .frame(height: TimelineConfig.hourHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .opacity(isPast ? 0.4 : 1)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.2)) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Current Time Indicator
struct CurrentTimeIndicator: View {
    let minute: Int
    
    private var topOffset: CGFloat {
        CGFloat(minute) * TimelineConfig.pixelsPerMinute
    }
    
    var body: some View {
        HStack(spacing: 0) {
            // Time badge
            Text(String(format: "%02d:%02d", Calendar.current.component(.hour, from: Date()), minute))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.hemoryRed)
                .cornerRadius(4)
            
            // Red line
            Rectangle()
                .fill(Color.hemoryRed)
                .frame(height: 1)
                .shadow(color: .hemoryRed.opacity(0.5), radius: 4)
            
            // Dot
            Circle()
                .fill(Color.hemoryRed)
                .frame(width: 6, height: 6)
        }
        .offset(y: topOffset)
    }
}

// MARK: - Timeline Event Card
struct TimelineEventCard: View {
    let event: ConversationItem
    var onTap: () -> Void = {}
    
    var body: some View {
        Button(action: onTap) {
            if event.isScheduled {
                scheduledCardContent
            } else {
                normalCardContent
            }
        }
        .buttonStyle(PlainButtonStyle())
    }
    
    // MARK: - Scheduled Card
    private var scheduledCardContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 4) {
                    Image(systemName: "bell.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.hemoryBlue)
                    Text("预约")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.hemoryBlue)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.hemoryBlue.opacity(0.15))
                .cornerRadius(HemoryRadius.sm)
                
                Text(event.time)
                    .font(HemoryFont.small())
                    .foregroundColor(.hemoryGray500)
                
                Spacer()
            }
            
            Text(event.title)
                .font(HemoryFont.headline(16))
                .foregroundColor(.white)
            
            if event.autoRecord {
                HStack(spacing: 4) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 10))
                    Text("设备自动录音已开启")
                        .font(HemoryFont.small())
                }
                .foregroundColor(.hemoryRed.opacity(0.8))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.hemoryRed.opacity(0.1))
                .cornerRadius(HemoryRadius.sm)
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                        .font(.system(size: 10))
                    Text("会议开始前 5 分钟提醒")
                        .font(HemoryFont.small())
                }
                .foregroundColor(.hemoryGray500)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.hemoryGray800)
                .cornerRadius(HemoryRadius.sm)
            }
        }
        .padding(HemorySpacing.md)
        .background(Color.hemoryGray800.opacity(0.4))
        .cornerRadius(HemoryRadius.lg)
        .overlay(
            RoundedRectangle(cornerRadius: HemoryRadius.lg)
                .stroke(style: StrokeStyle(lineWidth: 1, dash: [5]))
                .foregroundColor(.hemoryGray600.opacity(0.5))
        )
    }
    
    // MARK: - Normal Card
    private var normalCardContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        categoryBadge
                        Text(event.time)
                            .font(HemoryFont.small())
                            .foregroundColor(.hemoryGray500)
                    }
                    Text(event.title)
                        .font(HemoryFont.headline(16))
                        .foregroundColor(.white)
                }
                Spacer()
                Text(event.duration)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(.hemoryGray400)
            }
            
            // Energy Rhythm Visualizer
            if !event.energy.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 10))
                        Text("\(event.hotspots) 个高能时刻")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundColor(.hemoryRed)
                    
                    RhythmVisualizer(data: event.energy, hotspotCount: event.hotspots)
                }
            }
            
            // Speaker Distribution
            if !event.participants.isEmpty {
                SpeakerDistributionView(speakers: event.speakerData)
            }
            
            // Summary (for long meetings)
            if !event.summary.isEmpty && event.coreTakeaways.count > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(event.coreTakeaways.prefix(3), id: \.self) { point in
                        HStack(alignment: .top, spacing: 8) {
                            Circle()
                                .fill(Color.hemoryBlue)
                                .frame(width: 4, height: 4)
                                .padding(.top, 6)
                            Text(point)
                                .font(HemoryFont.small())
                                .foregroundColor(.hemoryGray300)
                        }
                    }
                }
                .padding(.top, 8)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.2))
                .cornerRadius(HemoryRadius.md)
            }
        }
        .padding(HemorySpacing.md)
        .background(Color.hemoryGray800.opacity(0.6))
        .cornerRadius(HemoryRadius.lg)
        .overlay(
            RoundedRectangle(cornerRadius: HemoryRadius.lg)
                .stroke(Color.hemoryGray700.opacity(0.5), lineWidth: 1)
        )
    }
    
    private var categoryBadge: some View {
        Text(event.category)
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(categoryColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(categoryColor.opacity(0.15))
            .cornerRadius(HemoryRadius.sm)
    }
    
    private var categoryColor: Color {
        switch event.category {
        case "会议", "Review": return .hemoryBlue
        case "闲聊": return .indigo
        case "灵感", "Idea": return .hemoryYellow
        case "Brainstorm": return .hemoryPurple
        default: return .hemoryGray400
        }
    }
}

// MARK: - Rhythm Visualizer (Energy Waveform)
struct RhythmVisualizer: View {
    let data: [Int]
    var hotspotCount: Int = 0
    
    private var hotspotIndices: [Int] {
        guard hotspotCount > 0, !data.isEmpty else { return [] }
        let indexed = data.enumerated().map { ($0.offset, $0.element) }
        let sorted = indexed.sorted { $0.1 > $1.1 }
        return sorted.prefix(hotspotCount).map { $0.0 }
    }
    
    var body: some View {
        GeometryReader { geo in
            let barWidth = max(2, (geo.size.width - CGFloat(data.count - 1) * 2) / CGFloat(data.count))
            let maxVal = CGFloat(data.max() ?? 1)
            
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(data.enumerated()), id: \.offset) { index, value in
                    let height = maxVal > 0 ? (CGFloat(value) / maxVal) * geo.size.height : 0
                    let isHotspot = hotspotIndices.contains(index)
                    
                    RoundedRectangle(cornerRadius: 1)
                        .fill(isHotspot ? Color.hemoryRed : Color.hemoryGray700.opacity(0.5))
                        .frame(width: barWidth, height: max(2, height))
                        .shadow(color: isHotspot ? .hemoryRed.opacity(0.6) : .clear, radius: 4)
                }
            }
        }
        .frame(height: 40)
    }
}

// MARK: - Speaker Distribution View
struct SpeakerDistributionView: View {
    let speakers: [SpeakerData]
    
    var body: some View {
        HStack(spacing: 8) {
            // Avatars
            HStack(spacing: -8) {
                ForEach(speakers.prefix(4)) { speaker in
                    Circle()
                        .fill(speaker.color)
                        .frame(width: 24, height: 24)
                        .overlay(
                            Text(String(speaker.name.prefix(1)))
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.white)
                        )
                        .overlay(Circle().stroke(Color.hemoryCard, lineWidth: 2))
                }
            }
            
            // Distribution bar
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(speakers) { speaker in
                        Rectangle()
                            .fill(speaker.color)
                            .frame(width: geo.size.width * CGFloat(speaker.percent) / 100)
                    }
                }
                .cornerRadius(2)
            }
            .frame(height: 6)
            .background(Color.hemoryGray800)
            .cornerRadius(2)
        }
    }
}

// MARK: - Speaker Data Model
struct SpeakerData: Identifiable {
    let id = UUID()
    let name: String
    let color: Color
    let percent: Int
}

// MARK: - AI Insight Modal
struct InsightModal: View {
    @Binding var isPresented: Bool
    let events: [ConversationItem]
    
    @State private var isLoading = true
    @State private var insight = ""
    
    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { isPresented = false }
            
            VStack(spacing: HemorySpacing.md) {
                // Header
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
                
                // Content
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
                
                // Button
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
            let completedCount = events.filter { !$0.isScheduled }.count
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

// MARK: - Schedule Modal (预约弹窗)
struct ScheduleModal: View {
    @Binding var isPresented: Bool
    var selectedHour: Int = 9
    var onConfirm: (String, Bool) -> Void = { _, _ in }
    
    @State private var title: String = ""
    @State private var isAutoRecord: Bool = false
    
    private var startTime: String { String(format: "%02d:00", selectedHour) }
    private var endTime: String { String(format: "%02d:00", selectedHour + 1) }
    
    private var dateString: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日"
        return formatter.string(from: Date())
    }
    
    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { isPresented = false }
            
            VStack(spacing: HemorySpacing.lg) {
                // Header
                HStack {
                    HStack(spacing: 8) {
                        Image(systemName: "bell.fill").foregroundColor(.hemoryBlue)
                        Text("新建录音预约").font(HemoryFont.headline()).foregroundColor(.white)
                    }
                    Spacer()
                    Button { isPresented = false } label: {
                        Image(systemName: "xmark").foregroundColor(.hemoryGray500)
                    }
                }
                
                // Date
                HStack(spacing: 6) {
                    Image(systemName: "clock").font(.system(size: 12))
                    Text(dateString).font(HemoryFont.caption())
                }
                .foregroundColor(.hemoryGray400)
                
                // Title Input
                TextField("输入想法，例如：'和设计聊聊配色'...", text: $title)
                    .font(HemoryFont.body())
                    .foregroundColor(.white)
                    .padding()
                    .background(Color.hemoryGray800)
                    .cornerRadius(HemoryRadius.md)
                
                // Time Setting
                VStack(alignment: .leading, spacing: 8) {
                    Text("时间设定").font(HemoryFont.small()).foregroundColor(.hemoryGray500)
                    HStack(spacing: 12) {
                        timeBox(time: startTime)
                        Text("-").foregroundColor(.hemoryGray600)
                        timeBox(time: endTime)
                    }
                }
                
                // Repeat Setting
                HStack {
                    Text("重复预约").font(HemoryFont.body()).foregroundColor(.hemoryGray300)
                    Spacer()
                    HStack(spacing: 4) {
                        Text("永不").font(HemoryFont.small()).foregroundColor(.hemoryGray500)
                        Image(systemName: "chevron.right").font(.system(size: 10)).foregroundColor(.hemoryGray500)
                    }
                }
                .padding(.vertical, HemorySpacing.sm)
                
                // Auto Record Toggle
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("设备自动录音").font(HemoryFont.body()).foregroundColor(.white)
                        Text("查看支持的设备").font(HemoryFont.small()).foregroundColor(.hemoryBlue)
                    }
                    Spacer()
                    Toggle("", isOn: $isAutoRecord).labelsHidden().tint(.white)
                }
                .padding(.vertical, HemorySpacing.sm)
                
                // Buttons
                HStack(spacing: 12) {
                    Button { isPresented = false } label: {
                        Text("取消")
                            .font(HemoryFont.body())
                            .foregroundColor(.hemoryGray300)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Color.hemoryGray800)
                            .cornerRadius(HemoryRadius.md)
                    }
                    
                    Button {
                        let finalTitle = title.isEmpty ? "新会议预约" : title
                        onConfirm(finalTitle, isAutoRecord)
                        isPresented = false
                    } label: {
                        Text("确认预约")
                            .font(HemoryFont.body())
                            .fontWeight(.semibold)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Color.hemoryBlue)
                            .cornerRadius(HemoryRadius.md)
                            .shadow(color: .hemoryBlue.opacity(0.4), radius: 12)
                    }
                }
            }
            .padding(HemorySpacing.lg)
            .background(Color(hex: "151520"))
            .cornerRadius(HemoryRadius.xl)
            .padding(.horizontal, HemorySpacing.lg)
        }
    }
    
    private func timeBox(time: String) -> some View {
        HStack {
            Text(time).font(.system(size: 16, design: .monospaced)).foregroundColor(.white)
            Spacer()
            Image(systemName: "clock").font(.system(size: 12)).foregroundColor(.hemoryGray500)
        }
        .padding()
        .background(Color.hemoryGray800)
        .cornerRadius(HemoryRadius.md)
    }
}

// MARK: - Conversation Item Model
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

#Preview {
    HomeView(
        showSidebar: .constant(false),
        isRecording: .constant(false),
        globalStatus: .constant(.idle),
        globalProgress: .constant(0),
        conflictCount: .constant(0)
    )
}
