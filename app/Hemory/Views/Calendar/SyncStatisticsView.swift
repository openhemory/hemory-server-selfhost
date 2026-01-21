//
//  SyncStatisticsView.swift
//  Hemory
//
//  同步统计视图 - 显示本地同步数据的统计信息
//

import SwiftUI

struct SyncStatisticsView: View {
    @StateObject private var syncManager = CalendarSyncManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showClearConfirmation = false
    @State private var localEvents: [LocalCalendarEvent] = []
    
    var body: some View {
        NavigationView {
            List {
                // 统计信息部分
                Section {
                    SyncStatRow(
                        icon: "calendar",
                        title: "已同步日历",
                        value: "\(stats.calendarsCount) 个",
                        color: .blue
                    )
                    
                    SyncStatRow(
                        icon: "calendar.badge.clock",
                        title: "已同步事件",
                        value: "\(stats.eventsCount) 个",
                        color: .green
                    )
                    
                    SyncStatRow(
                        icon: "internaldrive",
                        title: "数据库大小",
                        value: stats.databaseSizeFormatted,
                        color: .orange
                    )
                    
                    if let lastSync = stats.lastSyncDate {
                        HStack {
                            Label("上次同步", systemImage: "clock")
                                .foregroundColor(.purple)
                            Spacer()
                            Text(lastSync, style: .relative)
                                .foregroundColor(.secondary)
                            Text("前")
                                .foregroundColor(.secondary)
                        }
                    }
                } header: {
                    Text("同步统计")
                }
                
                // 最近事件部分
                if !localEvents.isEmpty {
                    Section {
                        ForEach(localEvents.prefix(10)) { event in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(event.title)
                                    .font(.headline)
                                
                                HStack {
                                    Image(systemName: "calendar")
                                        .font(.caption)
                                    Text(event.calendarTitle)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    
                                    Spacer()
                                    
                                    Text(event.startDate, style: .date)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                
                                if let location = event.location {
                                    HStack {
                                        Image(systemName: "location")
                                            .font(.caption)
                                        Text(location)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    } header: {
                        Text("最近事件 (最多显示10个)")
                    }
                }
                
                // 操作部分
                Section {
                    Button(role: .destructive, action: { showClearConfirmation = true }) {
                        Label("清除所有数据", systemImage: "trash")
                    }
                    .disabled(stats.eventsCount == 0)
                } header: {
                    Text("数据管理")
                } footer: {
                    Text("清除后需要重新同步才能查看本地数据")
                }
            }
            .navigationTitle("同步统计")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
            .alert("清除数据", isPresented: $showClearConfirmation) {
                Button("取消", role: .cancel) { }
                Button("清除", role: .destructive) {
                    clearData()
                }
            } message: {
                Text("确定要清除所有本地同步数据吗？此操作不可恢复。")
            }
            .onAppear {
                loadRecentEvents()
            }
        }
    }
    
    private var stats: SyncStatistics {
        syncManager.getSyncStatistics()
    }
    
    private func loadRecentEvents() {
        let startDate = Date().addingTimeInterval(-30 * 24 * 3600)
        let endDate = Date().addingTimeInterval(30 * 24 * 3600)
        localEvents = syncManager.fetchLocalEvents(from: startDate, to: endDate)
    }
    
    private func clearData() {
        do {
            try syncManager.clearAllData()
            localEvents = []
        } catch {
            print("清除数据失败: \(error)")
        }
    }
}

// MARK: - Sync Stat Row

struct SyncStatRow: View {
    let icon: String
    let title: String
    let value: String
    let color: Color
    
    var body: some View {
        HStack {
            Label(title, systemImage: icon)
                .foregroundColor(color)
            Spacer()
            Text(value)
                .foregroundColor(.secondary)
                .fontWeight(.medium)
        }
    }
}

// MARK: - Preview

#Preview {
    SyncStatisticsView()
}
