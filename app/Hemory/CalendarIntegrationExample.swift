//
//  CalendarIntegrationExample.swift
//  Hemory
//
//  日历集成示例 - 展示如何在应用中使用日历功能
//

import SwiftUI
import EventKit

/// 日历集成示例视图
struct CalendarIntegrationExample: View {
    @StateObject private var calendarManager = CalendarManager.shared
    @State private var showingCalendarView = false
    
    var body: some View {
        VStack(spacing: 20) {
            // 标题
            Text("日历集成")
                .font(.largeTitle)
                .fontWeight(.bold)
            
            // 权限状态
            statusCard
            
            // 快速操作
            quickActionsCard
            
            // 打开完整日历管理
            Button(action: {
                showingCalendarView = true
            }) {
                Label("打开日历管理", systemImage: "calendar")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.blue)
                    .cornerRadius(10)
            }
            .padding(.horizontal)
            
            Spacer()
        }
        .padding()
        .sheet(isPresented: $showingCalendarView) {
            CalendarSourceView()
        }
    }
    
    // MARK: - Status Card
    
    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: statusIcon)
                    .foregroundColor(statusColor)
                Text("权限状态")
                    .font(.headline)
            }
            
            Text(statusText)
                .font(.body)
                .foregroundColor(.secondary)
            
            if !calendarManager.hasAccess && calendarManager.authorizationStatus != .notDetermined {
                Button("打开设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.systemGray6))
        .cornerRadius(10)
        .padding(.horizontal)
    }
    
    private var statusIcon: String {
        switch calendarManager.authorizationStatus {
        case .notDetermined:
            return "questionmark.circle"
        case .authorized, .fullAccess:
            return "checkmark.circle.fill"
        case .denied, .restricted:
            return "xmark.circle.fill"
        case .writeOnly:
            return "pencil.circle.fill"
        @unknown default:
            return "questionmark.circle"
        }
    }
    
    private var statusColor: Color {
        switch calendarManager.authorizationStatus {
        case .notDetermined:
            return .orange
        case .authorized, .fullAccess:
            return .green
        case .denied, .restricted:
            return .red
        case .writeOnly:
            return .blue
        @unknown default:
            return .gray
        }
    }
    
    private var statusText: String {
        switch calendarManager.authorizationStatus {
        case .notDetermined:
            return "尚未请求日历访问权限"
        case .authorized:
            return "已授权访问日历"
        case .fullAccess:
            return "已授权完全访问日历"
        case .denied:
            return "日历访问被拒绝"
        case .restricted:
            return "日历访问受限"
        case .writeOnly:
            return "仅有写入权限"
        @unknown default:
            return "未知状态"
        }
    }
    
    // MARK: - Quick Actions Card
    
    private var quickActionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("快速操作")
                .font(.headline)
            
            VStack(spacing: 8) {
                QuickActionButton(
                    title: "获取今天的事件",
                    icon: "calendar.badge.clock",
                    action: fetchTodayEvents
                )
                
                QuickActionButton(
                    title: "获取本周事件",
                    icon: "calendar",
                    action: fetchWeekEvents
                )
                
                QuickActionButton(
                    title: "获取前后30天事件",
                    icon: "calendar.badge.plus",
                    action: fetch30DaysEvents
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.systemGray6))
        .cornerRadius(10)
        .padding(.horizontal)
    }
    
    // MARK: - Actions
    
    private func fetchTodayEvents() {
        Task {
            do {
                if !calendarManager.hasAccess {
                    try await calendarManager.requestAccess()
                }
                try await calendarManager.fetchCalendars()
                let events = try await calendarManager.fetchTodayEvents()
                print("✅ 今天有 \(events.count) 个事件")
                
                // 显示事件列表
                for event in events {
                    print("  - \(event.title ?? "无标题"): \(event.startDate) - \(event.endDate)")
                }
            } catch {
                print("❌ 获取今天事件失败: \(error)")
            }
        }
    }
    
    private func fetchWeekEvents() {
        Task {
            do {
                if !calendarManager.hasAccess {
                    try await calendarManager.requestAccess()
                }
                try await calendarManager.fetchCalendars()
                
                let calendar = Calendar.current
                let now = Date()
                guard let startOfWeek = calendar.date(from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)),
                      let endOfWeek = calendar.date(byAdding: .day, value: 7, to: startOfWeek) else {
                    return
                }
                
                let events = try await calendarManager.fetchEvents(from: startOfWeek, to: endOfWeek)
                print("✅ 本周有 \(events.count) 个事件")
            } catch {
                print("❌ 获取本周事件失败: \(error)")
            }
        }
    }
    
    private func fetch30DaysEvents() {
        Task {
            do {
                if !calendarManager.hasAccess {
                    try await calendarManager.requestAccess()
                }
                try await calendarManager.fetchCalendars()
                try await calendarManager.fetchEvents(daysRange: 30)
                print("✅ 前后30天有 \(calendarManager.events.count) 个事件")
                
                // 显示统计信息
                let stats = calendarManager.getStatistics(for: calendarManager.events)
                print("📊 统计信息:")
                print("  - 总事件数: \(stats.totalEvents)")
                print("  - 全天事件: \(stats.allDayEvents)")
                print("  - 有位置信息: \(stats.eventsWithLocation)")
                print("  - 重复事件: \(stats.recurringEvents)")
            } catch {
                print("❌ 获取事件失败: \(error)")
            }
        }
    }
}

// MARK: - Quick Action Button

struct QuickActionButton: View {
    let title: String
    let icon: String
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack {
                Image(systemName: icon)
                    .frame(width: 24)
                Text(title)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding()
            .background(Color(.systemBackground))
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Preview

#Preview {
    CalendarIntegrationExample()
}
