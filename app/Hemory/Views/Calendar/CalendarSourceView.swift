//
//  CalendarSourceView.swift
//  Hemory
//
//  日历源管理视图
//

import SwiftUI
import EventKit

struct CalendarSourceView: View {
    @StateObject private var calendarManager = CalendarManager.shared
    @StateObject private var syncManager = CalendarSyncManager.shared
    @State private var selectedCalendars: Set<String> = []
    @State private var showingEventsList = false
    @State private var showingStatistics = false
    @State private var showingAddCalendar = false
    @State private var showingSyncStats = false
    @State private var showSyncSuccess = false
    @State private var showClearConfirmation = false
    @State private var daysRange: Int = 30
    
    var body: some View {
        NavigationView {
            ZStack {
                if calendarManager.authorizationStatus == .notDetermined {
                    requestPermissionView
                } else if !calendarManager.hasAccess {
                    noAccessView
                } else {
                    mainContentView
                }
                
                if calendarManager.isLoading {
                    ProgressView("加载中...")
                        .padding()
                        .background(Color.black.opacity(0.7))
                        .cornerRadius(10)
                }
            }
            .navigationTitle("日历管理")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 16) {
                        // 同步统计按钮
                        Button(action: { showingSyncStats = true }) {
                            Image(systemName: "chart.bar.fill")
                        }
                        
                        // 添加日历按钮
                        Button(action: { showingAddCalendar = true }) {
                            Image(systemName: "plus.circle")
                        }
                    }
                }
            }
            .alert(item: Binding(
                get: { calendarManager.error },
                set: { calendarManager.error = $0 }
            )) { error in
                Alert(
                    title: Text("错误"),
                    message: Text(error.localizedDescription),
                    dismissButton: .default(Text("确定"))
                )
            }
            .sheet(isPresented: $showingAddCalendar) {
                AddCalendarSourceView()
            }
            .sheet(isPresented: $showingSyncStats) {
                SyncStatisticsView()
            }
            .alert("同步成功", isPresented: $showSyncSuccess) {
                Button("确定", role: .cancel) { }
            } message: {
                let stats = syncManager.getSyncStatistics()
                Text("已同步 \(stats.eventsCount) 个事件到本地数据库")
            }
        }
    }
    
    // MARK: - Request Permission View
    
    private var requestPermissionView: some View {
        VStack(spacing: 20) {
            Image(systemName: "calendar.badge.plus")
                .font(.system(size: 60))
                .foregroundColor(.blue)
            
            Text("访问日历")
                .font(.title2)
                .fontWeight(.bold)
            
            Text("Hemory 需要访问您的日历来获取日程信息")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            
            Button(action: {
                Task {
                    do {
                        try await calendarManager.requestAccess()
                        try await calendarManager.fetchCalendars()
                    } catch {
                        calendarManager.error = error as? CalendarError ?? .authorizationFailed(error)
                    }
                }
            }) {
                Text("授权访问")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.blue)
                    .cornerRadius(10)
            }
            .padding(.horizontal)
        }
        .padding()
    }
    
    // MARK: - No Access View
    
    private var noAccessView: some View {
        VStack(spacing: 20) {
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.system(size: 60))
                .foregroundColor(.red)
            
            Text("无法访问日历")
                .font(.title2)
                .fontWeight(.bold)
            
            Text("请在设置中允许 Hemory 访问日历")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            
            Button(action: {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }) {
                Text("打开设置")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.blue)
                    .cornerRadius(10)
            }
            .padding(.horizontal)
        }
        .padding()
    }
    
    // MARK: - Main Content View
    
    private var mainContentView: some View {
        VStack(spacing: 0) {
            // 日期范围选择器
            dateRangePicker
            
            // 日历列表
            if calendarManager.calendars.isEmpty {
                emptyCalendarsView
            } else {
                calendarsList
            }
            
            // 底部操作栏
            bottomActionBar
        }
        .task {
            if calendarManager.calendars.isEmpty {
                do {
                    try await calendarManager.fetchCalendars()
                } catch {
                    calendarManager.error = error as? CalendarError ?? .fetchFailed(error)
                }
            }
        }
    }
    
    // MARK: - Date Range Picker
    
    private var dateRangePicker: some View {
        VStack(spacing: 8) {
            HStack {
                Text("日期范围")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                
                Spacer()
                
                Text("前后 \(daysRange) 天")
                    .font(.subheadline)
                    .fontWeight(.medium)
            }
            
            Slider(value: Binding(
                get: { Double(daysRange) },
                set: { daysRange = Int($0) }
            ), in: 7...90, step: 1)
            .accentColor(.blue)
        }
        .padding()
        .background(Color(.systemGray6))
    }
    
    // MARK: - Empty Calendars View
    
    private var emptyCalendarsView: some View {
        VStack(spacing: 20) {
            Image(systemName: "calendar")
                .font(.system(size: 50))
                .foregroundColor(.secondary)
            
            Text("没有找到日历")
                .font(.headline)
                .foregroundColor(.secondary)
            
            Button("刷新") {
                Task {
                    try? await calendarManager.fetchCalendars()
                }
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    // MARK: - Calendars List
    
    private var calendarsList: some View {
        List {
            Section {
                ForEach(calendarManager.calendars, id: \.calendarIdentifier) { calendar in
                    CalendarRow(
                        calendar: calendar,
                        isSelected: selectedCalendars.contains(calendar.calendarIdentifier)
                    ) {
                        toggleCalendarSelection(calendar)
                    }
                }
            } header: {
                HStack {
                    Text("日历源 (\(calendarManager.calendars.count))")
                    Spacer()
                    Button(selectedCalendars.count == calendarManager.calendars.count ? "取消全选" : "全选") {
                        if selectedCalendars.count == calendarManager.calendars.count {
                            selectedCalendars.removeAll()
                        } else {
                            selectedCalendars = Set(calendarManager.calendars.map { $0.calendarIdentifier })
                        }
                    }
                    .font(.caption)
                }
            }
        }
        .listStyle(.insetGrouped)
    }
    
    // MARK: - Bottom Action Bar
    
    private var bottomActionBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button(action: {
                    Task {
                        await fetchEvents()
                        showingEventsList = true
                    }
                }) {
                    Label("查看事件", systemImage: "list.bullet")
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(10)
                }
                .disabled(selectedCalendars.isEmpty)
                
                Button(action: {
                    Task {
                        await fetchEvents()
                        showingStatistics = true
                    }
                }) {
                    Label("统计", systemImage: "chart.bar")
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.green)
                        .foregroundColor(.white)
                        .cornerRadius(10)
                }
                .disabled(selectedCalendars.isEmpty)
            }
            
            Text("已选择 \(selectedCalendars.count) 个日历")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding()
        .background(Color(.systemBackground))
        .shadow(color: .black.opacity(0.1), radius: 5, y: -2)
        .sheet(isPresented: $showingEventsList) {
            EventsListView(events: calendarManager.events)
        }
        .sheet(isPresented: $showingStatistics) {
            StatisticsView(
                events: calendarManager.events,
                statistics: calendarManager.getStatistics(for: calendarManager.events)
            )
        }
    }
    
    // MARK: - Helper Methods
    
    private func toggleCalendarSelection(_ calendar: EKCalendar) {
        if selectedCalendars.contains(calendar.calendarIdentifier) {
            selectedCalendars.remove(calendar.calendarIdentifier)
        } else {
            selectedCalendars.insert(calendar.calendarIdentifier)
        }
    }
    
    private func fetchEvents() async {
        let selected = calendarManager.calendars.filter { selectedCalendars.contains($0.calendarIdentifier) }
        do {
            try await calendarManager.fetchEvents(for: selected, daysRange: daysRange)
        } catch {
            calendarManager.error = error as? CalendarError ?? .fetchFailed(error)
        }
    }
}

// MARK: - Calendar Row

struct CalendarRow: View {
    let calendar: EKCalendar
    let isSelected: Bool
    let onTap: () -> Void
    
    var body: some View {
        HStack(spacing: 12) {
            // 日历颜色指示器
            Circle()
                .fill(Color(cgColor: calendar.cgColor))
                .frame(width: 12, height: 12)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(calendar.title)
                    .font(.body)
                    .foregroundColor(.primary)
                
                Text(calendar.source.title)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            Spacer()
            
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.blue)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            onTap()
        }
    }
}

// MARK: - Events List View

struct EventsListView: View {
    let events: [EKEvent]
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationView {
            List {
                if events.isEmpty {
                    Text("没有找到事件")
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding()
                } else {
                    ForEach(groupedEvents.keys.sorted(), id: \.self) { date in
                        Section(header: Text(formatDate(date))) {
                            ForEach(groupedEvents[date] ?? [], id: \.eventIdentifier) { event in
                                NavigationLink(destination: EventDetailView(event: event)) {
                                    EventRow(event: event)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("日历事件 (\(events.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
    }
    
    private var groupedEvents: [Date: [EKEvent]] {
        Dictionary(grouping: events) { event in
            Calendar.current.startOfDay(for: event.startDate)
        }
    }
    
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy年MM月dd日 EEEE"
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter.string(from: date)
    }
}

// MARK: - Event Row

struct EventRow: View {
    let event: EKEvent
    
    var body: some View {
        HStack(spacing: 12) {
            // 时间
            VStack(alignment: .leading, spacing: 2) {
                Text(formatTime(event.startDate))
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                if !event.isAllDay {
                    Text(formatTime(event.endDate))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .frame(width: 60, alignment: .leading)
            
            // 日历颜色条
            Rectangle()
                .fill(Color(cgColor: event.calendar.cgColor))
                .frame(width: 3)
            
            // 事件信息
            VStack(alignment: .leading, spacing: 4) {
                Text(event.title)
                    .font(.body)
                    .foregroundColor(.primary)
                
                if let location = event.location, !location.isEmpty {
                    Label(location, systemImage: "location.fill")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            
            Spacer()
            
            if event.isAllDay {
                Text("全天")
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.blue.opacity(0.2))
                    .foregroundColor(.blue)
                    .cornerRadius(4)
            }
        }
        .padding(.vertical, 4)
    }
    
    private func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

// MARK: - Event Detail View

struct EventDetailView: View {
    let event: EKEvent
    
    private var details: EventDetails {
        CalendarManager.shared.getEventDetails(event)
    }
    
    var body: some View {
        List {
            // 基本信息
            Section("基本信息") {
                DetailRow(label: "标题", value: details.title)
                DetailRow(label: "日历", value: details.calendar)
                DetailRow(label: "开始时间", value: formatDateTime(details.startDate))
                DetailRow(label: "结束时间", value: formatDateTime(details.endDate))
                DetailRow(label: "时长", value: details.durationString)
                
                if details.isAllDay {
                    DetailRow(label: "类型", value: "全天事件")
                }
            }
            
            // 位置
            if let location = details.location, !location.isEmpty {
                Section("位置") {
                    Text(location)
                }
            }
            
            // 备注
            if let notes = details.notes, !notes.isEmpty {
                Section("备注") {
                    Text(notes)
                }
            }
            
            // URL
            if let url = details.url {
                Section("链接") {
                    Link(url.absoluteString, destination: url)
                        .foregroundColor(.blue)
                }
            }
            
            // 参与者
            if !details.attendees.isEmpty {
                Section("参与者 (\(details.attendees.count))") {
                    ForEach(details.attendees, id: \.email) { attendee in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(attendee.name)
                                .font(.body)
                            
                            if let email = attendee.email {
                                Text(email)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            
                            HStack {
                                Text(attendee.statusString)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                
                                Text("•")
                                    .foregroundColor(.secondary)
                                
                                Text(attendee.roleString)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            
            // 其他信息
            Section("其他") {
                if details.hasAlarms {
                    Label("有提醒", systemImage: "bell.fill")
                }
                
                if details.hasRecurrenceRules {
                    Label("重复事件", systemImage: "repeat")
                }
            }
        }
        .navigationTitle("事件详情")
        .navigationBarTitleDisplayMode(.inline)
    }
    
    private func formatDateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

struct DetailRow: View {
    let label: String
    let value: String
    
    var body: some View {
        HStack {
            Text(label)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
        }
    }
}

// MARK: - Statistics View

struct StatisticsView: View {
    let events: [EKEvent]
    let statistics: CalendarStatistics
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationView {
            List {
                Section("总览") {
                    StatRow(label: "总事件数", value: "\(statistics.totalEvents)")
                    StatRow(label: "全天事件", value: "\(statistics.allDayEvents)")
                    StatRow(label: "有位置信息", value: "\(statistics.eventsWithLocation)")
                    StatRow(label: "有备注", value: "\(statistics.eventsWithNotes)")
                    StatRow(label: "重复事件", value: "\(statistics.recurringEvents)")
                }
                
                Section("按日历分布") {
                    ForEach(statistics.eventsByCalendar.sorted(by: { $0.value > $1.value }), id: \.key) { calendar, count in
                        HStack {
                            Text(calendar)
                            Spacer()
                            Text("\(count)")
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("统计信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
    }
}

struct StatRow: View {
    let label: String
    let value: String
    
    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .fontWeight(.medium)
        }
    }
}

// MARK: - Preview

#Preview {
    CalendarSourceView()
}
