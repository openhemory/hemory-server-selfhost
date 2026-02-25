//
//  CalendarSourcePickerView.swift
//  Hemory
//
//  日历源选择页 — 列出可用日历，按 source 分组，Toggle 选择
//

import SwiftUI
import EventKit

struct CalendarSourcePickerView: View {
    @State private var calendars: [EKCalendar] = []
    @State private var selectedIDs: Set<String> = []
    @State private var isAuthorized = false
    @State private var isLoading = true
    
    var body: some View {
        List {
            if !isAuthorized {
                unauthorizedSection
            } else if calendars.isEmpty {
                emptySection
            } else {
                ForEach(groupedCalendars, id: \.source) { group in
                    Section(header: Text(group.source)) {
                        ForEach(group.calendars, id: \.calendarIdentifier) { calendar in
                            calendarRow(calendar)
                        }
                    }
                }
            }
        }
        .navigationTitle("日历源管理")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadCalendars() }
    }
    
    // MARK: - Unauthorized
    
    private var unauthorizedSection: some View {
        Section {
            VStack(spacing: 12) {
                Image(systemName: "calendar.badge.exclamationmark")
                    .font(.system(size: 36))
                    .foregroundColor(.hemoryGray500)
                Text("需要日历访问权限")
                    .font(HemoryFont.headline())
                    .foregroundColor(.white)
                Text("授权后可在时间线上叠加显示日程安排")
                    .font(HemoryFont.caption())
                    .foregroundColor(.hemoryGray500)
                    .multilineTextAlignment(.center)
                Button("前往系统设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .font(HemoryFont.body())
                .foregroundColor(.hemoryBlue)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        }
        .listRowBackground(Color.hemoryCard)
    }
    
    private var emptySection: some View {
        Section {
            Text("未找到可用日历")
                .font(HemoryFont.body())
                .foregroundColor(.hemoryGray500)
        }
        .listRowBackground(Color.hemoryCard)
    }
    
    // MARK: - Calendar Row
    
    private func calendarRow(_ calendar: EKCalendar) -> some View {
        let isSelected = selectedIDs.contains(calendar.calendarIdentifier)
        return Toggle(isOn: Binding(
            get: { isSelected },
            set: { newValue in
                if newValue {
                    selectedIDs.insert(calendar.calendarIdentifier)
                } else {
                    selectedIDs.remove(calendar.calendarIdentifier)
                }
                Task { await saveSelection() }
            }
        )) {
            HStack(spacing: 10) {
                Circle()
                    .fill(Color(cgColor: calendar.cgColor))
                    .frame(width: 12, height: 12)
                Text(calendar.title)
                    .font(HemoryFont.body())
                    .foregroundColor(.white)
            }
        }
        .tint(.hemoryBlue)
        .listRowBackground(Color.hemoryCard)
    }
    
    // MARK: - Grouped Data
    
    private struct CalendarGroup {
        let source: String
        let calendars: [EKCalendar]
    }
    
    private var groupedCalendars: [CalendarGroup] {
        let grouped = Dictionary(grouping: calendars) { $0.source.title }
        return grouped.keys.sorted { a, b in
            let aIsICloud = a.lowercased().contains("icloud")
            let bIsICloud = b.lowercased().contains("icloud")
            if aIsICloud != bIsICloud { return aIsICloud }
            return a < b
        }.map { key in
            CalendarGroup(source: key, calendars: grouped[key] ?? [])
        }
    }
    
    // MARK: - Data Loading
    
    private func loadCalendars() async {
        isAuthorized = await CalendarService.shared.isAuthorized
        if !isAuthorized {
            do {
                try await CalendarService.shared.requestAuthorization()
                isAuthorized = await CalendarService.shared.isAuthorized
            } catch {}
        }
        guard isAuthorized else {
            isLoading = false
            return
        }
        calendars = await CalendarService.shared.availableCalendars()
        selectedIDs = await CalendarService.shared.selectedCalendarIDs
        isLoading = false
    }
    
    private func saveSelection() async {
        await CalendarService.shared.setSelectedCalendarIDs(selectedIDs)
    }
}
