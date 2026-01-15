//
//  CalendarView.swift
//  Hemory
//
//  日程视图 - 周视图条
//

import SwiftUI

struct CalendarView: View {
    var safeAreaTop: CGFloat = 0
    var bottomPadding: CGFloat = 120
    @State private var selectedDate = Date()
    @State private var events: [CalendarEvent] = CalendarEvent.mockData
    
    var body: some View {
        VStack(spacing: 0) {
            // Header
            headerView
            
            // Week Strip
            weekStripView
            
            // Day Events
            ScrollView(showsIndicators: false) {
                VStack(spacing: HemorySpacing.md) {
                    dayEventsView
                }
                .padding(.horizontal, HemorySpacing.md)
                .padding(.bottom, bottomPadding)
            }
        }
        .background(Color.hemoryBackground)
    }
    
    // MARK: - Header
    private var headerView: some View {
        HStack {
            Text("日程")
                .font(HemoryFont.title(24))
                .foregroundColor(.white)
            Spacer()
            GlassButton(icon: "calendar.badge.plus") {
                // TODO: Add event
            }
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.top, safeAreaTop + HemorySpacing.md)
        .padding(.bottom, HemorySpacing.md)
    }
    
    // MARK: - Week Strip
    private var weekStripView: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: HemorySpacing.md) {
                    ForEach(weekDays, id: \.date) { day in
                        WeekDayItem(
                            day: day,
                            isSelected: Calendar.current.isDate(day.date, inSameDayAs: selectedDate),
                            hasEvents: hasEvents(on: day.date)
                        )
                        .id(day.date)
                        .onTapGesture {
                            withAnimation { selectedDate = day.date }
                        }
                    }
                }
                .padding(.horizontal, HemorySpacing.md)
            }
        }
        .padding(.vertical, HemorySpacing.md)
        .background(Color.hemoryCard.opacity(0.3))
    }
    
    // MARK: - Day Events
    private var dayEventsView: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.md) {
            Text(dateHeader)
                .font(HemoryFont.headline())
                .foregroundColor(.white)
            
            let dayEvents = events.filter { Calendar.current.isDate($0.date, inSameDayAs: selectedDate) }
            
            if dayEvents.isEmpty {
                emptyDayView
            } else {
                ForEach(dayEvents) { event in
                    EventCard(event: event)
                }
            }
        }
    }
    
    // MARK: - Empty Day
    private var emptyDayView: some View {
        VStack(spacing: HemorySpacing.md) {
            Image(systemName: "calendar")
                .font(.system(size: 40))
                .foregroundColor(.hemoryGray500)
            Text("暂无安排")
                .font(HemoryFont.body())
                .foregroundColor(.hemoryGray500)
            
            Button {
                // TODO: Schedule recording
            } label: {
                HStack {
                    Image(systemName: "alarm")
                    Text("预约自动录音")
                }
                .font(HemoryFont.caption())
                .foregroundColor(.hemoryBlue)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.hemoryBlue.opacity(0.15))
                .cornerRadius(HemoryRadius.md)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, HemorySpacing.xxl)
    }
    
    // MARK: - Helpers
    private var weekDays: [WeekDay] {
        let calendar = Calendar.current
        let today = Date()
        return (-7...7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            let weekday = calendar.component(.weekday, from: date)
            let dayNum = calendar.component(.day, from: date)
            let weekdaySymbols = ["日", "一", "二", "三", "四", "五", "六"]
            return WeekDay(date: date, weekday: weekdaySymbols[weekday - 1], dayNumber: dayNum)
        }
    }
    
    private var dateHeader: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter.string(from: selectedDate)
    }
    
    private func hasEvents(on date: Date) -> Bool {
        events.contains { Calendar.current.isDate($0.date, inSameDayAs: date) }
    }
}

// MARK: - Week Day Model
struct WeekDay {
    let date: Date
    let weekday: String
    let dayNumber: Int
}

// MARK: - Week Day Item
struct WeekDayItem: View {
    let day: WeekDay
    let isSelected: Bool
    let hasEvents: Bool
    
    private var isToday: Bool {
        Calendar.current.isDateInToday(day.date)
    }
    
    var body: some View {
        VStack(spacing: 8) {
            Text(isToday ? "今天" : day.weekday)
                .font(HemoryFont.small())
                .foregroundColor(isSelected ? .hemoryBlue : .hemoryGray500)
            
            Text("\(day.dayNumber)")
                .font(HemoryFont.headline(16))
                .foregroundColor(isSelected ? .white : .hemoryGray400)
            
            // Event indicator
            Circle()
                .fill(hasEvents ? Color.hemoryBlue : Color.clear)
                .frame(width: 6, height: 6)
        }
        .frame(width: 50, height: 80)
        .background(isSelected ? Color.hemoryBlue.opacity(0.2) : Color.clear)
        .cornerRadius(HemoryRadius.md)
    }
}

// MARK: - Calendar Event Model
struct CalendarEvent: Identifiable {
    let id = UUID()
    let title: String
    let date: Date
    let timeRange: String
    let recordingStatus: RecordingStatus
    
    enum RecordingStatus { case pending, recorded, none }
    
    static let mockData: [CalendarEvent] = [
        CalendarEvent(title: "团队周会", date: Date(), timeRange: "09:30 - 10:30", recordingStatus: .recorded),
        CalendarEvent(title: "设计评审", date: Date(), timeRange: "15:00 - 16:00", recordingStatus: .pending),
        CalendarEvent(title: "客户对齐", date: Calendar.current.date(byAdding: .day, value: 1, to: Date())!, timeRange: "11:00 - 12:00", recordingStatus: .none)
    ]
}

// MARK: - Event Card
struct EventCard: View {
    let event: CalendarEvent
    
    var body: some View {
        CardView {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text(event.title)
                        .font(HemoryFont.headline(16))
                        .foregroundColor(.white)
                    Text(event.timeRange)
                        .font(HemoryFont.caption())
                        .foregroundColor(.hemoryGray400)
                }
                Spacer()
                statusBadge
            }
        }
    }
    
    @ViewBuilder
    private var statusBadge: some View {
        switch event.recordingStatus {
        case .recorded:
            StatusBadge(status: .success)
        case .pending:
            StatusBadge(status: .recording)
        case .none:
            Button {
                // TODO: Set auto record
            } label: {
                Image(systemName: "mic.badge.plus")
                    .foregroundColor(.hemoryGray500)
            }
        }
    }
}

#Preview {
    CalendarView()
}

// MARK: - Calendar Full Screen View
struct CalendarFullScreenView: View {
    @Binding var isPresented: Bool
    var safeAreaTop: CGFloat = 0
    @State private var selectedDate = Date()
    @State private var events: [CalendarEvent] = CalendarEvent.mockData
    
    var body: some View {
        ZStack {
            Color.hemoryBackground.ignoresSafeArea()
            
            VStack(spacing: 0) {
                // Header
                HStack {
                    Button { isPresented = false } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 18))
                            .foregroundColor(.white)
                            .frame(width: 40, height: 40)
                    }
                    Spacer()
                    Text("日程")
                        .font(HemoryFont.headline(18))
                        .foregroundColor(.white)
                    Spacer()
                    GlassButton(icon: "calendar.badge.plus") {
                        // TODO: Add event
                    }
                }
                .padding(.horizontal, HemorySpacing.md)
                .padding(.top, safeAreaTop + HemorySpacing.md)
                .padding(.bottom, HemorySpacing.md)
                
                // Week Strip
                weekStripView
                
                // Day Events
                ScrollView(showsIndicators: false) {
                    VStack(spacing: HemorySpacing.md) {
                        dayEventsView
                    }
                    .padding(.horizontal, HemorySpacing.md)
                    .padding(.bottom, HemorySpacing.xxl)
                }
            }
        }
        .transition(.move(edge: .trailing))
    }
    
    private var weekStripView: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: HemorySpacing.md) {
                ForEach(weekDays, id: \.date) { day in
                    WeekDayItem(
                        day: day,
                        isSelected: Calendar.current.isDate(day.date, inSameDayAs: selectedDate),
                        hasEvents: hasEvents(on: day.date)
                    )
                    .onTapGesture {
                        withAnimation { selectedDate = day.date }
                    }
                }
            }
            .padding(.horizontal, HemorySpacing.md)
        }
        .padding(.vertical, HemorySpacing.md)
        .background(Color.hemoryCard.opacity(0.3))
    }
    
    private var dayEventsView: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.md) {
            Text(dateHeader)
                .font(HemoryFont.headline())
                .foregroundColor(.white)
            
            let dayEvents = events.filter { Calendar.current.isDate($0.date, inSameDayAs: selectedDate) }
            
            if dayEvents.isEmpty {
                emptyDayView
            } else {
                ForEach(dayEvents) { event in
                    EventCard(event: event)
                }
            }
        }
    }
    
    private var emptyDayView: some View {
        VStack(spacing: HemorySpacing.md) {
            Image(systemName: "calendar")
                .font(.system(size: 40))
                .foregroundColor(.hemoryGray500)
            Text("暂无安排")
                .font(HemoryFont.body())
                .foregroundColor(.hemoryGray500)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, HemorySpacing.xxl)
    }
    
    private var weekDays: [WeekDay] {
        let calendar = Calendar.current
        let today = Date()
        return (-7...7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            let weekday = calendar.component(.weekday, from: date)
            let dayNum = calendar.component(.day, from: date)
            let weekdaySymbols = ["日", "一", "二", "三", "四", "五", "六"]
            return WeekDay(date: date, weekday: weekdaySymbols[weekday - 1], dayNumber: dayNum)
        }
    }
    
    private var dateHeader: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter.string(from: selectedDate)
    }
    
    private func hasEvents(on date: Date) -> Bool {
        events.contains { Calendar.current.isDate($0.date, inSameDayAs: date) }
    }
}
