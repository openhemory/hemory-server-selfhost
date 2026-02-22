//
//  TimelineView.swift
//  Hemory
//
//  每日时间线视图 - 24 小时时间轴展示录音覆盖时段
//

import SwiftUI

struct TimelineView: View {
    var safeAreaTop: CGFloat = 0
    var bottomPadding: CGFloat = 120
    @StateObject private var viewModel = TimelineViewModel()
    @State private var showDatePicker = false
    @Environment(\.scenePhase) private var scenePhase
    
    var body: some View {
        VStack(spacing: 0) {
            headerView
            summaryBar
            
            if viewModel.isLoading && viewModel.segments.isEmpty {
                loadingView
            } else if viewModel.isEmpty {
                emptyStateView
            } else {
                timelineScrollView
            }
        }
        .background(Color.hemoryBackground)
        .task {
            await viewModel.loadTimeline()
            await viewModel.loadMonthRange(for: viewModel.currentDate)
        }
        .sheet(isPresented: $showDatePicker) {
            datePickerSheet
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Task { await viewModel.refreshTimeline() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .watchUploadCompleted)) { _ in
            Task { await viewModel.refreshTimeline() }
        }
        .gesture(
            DragGesture(minimumDistance: 50)
                .onEnded { value in
                    if value.translation.width > 50 {
                        viewModel.goToPreviousDay()
                    } else if value.translation.width < -50 {
                        viewModel.goToNextDay()
                    }
                }
        )
    }
}

// MARK: - Header

private extension TimelineView {
    var headerView: some View {
        HStack {
            Button { viewModel.goToPreviousDay() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
            }
            
            Spacer()
            
            Button { showDatePicker = true } label: {
                VStack(spacing: 2) {
                    Text(viewModel.displayDate)
                        .font(HemoryFont.headline(18))
                        .foregroundColor(.white)
                    if viewModel.isOffline {
                        Text("离线模式")
                            .font(HemoryFont.small())
                            .foregroundColor(.hemoryYellow)
                    }
                }
            }
            
            Spacer()
            
            Button { viewModel.goToNextDay() } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
            }
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.top, safeAreaTop + HemorySpacing.sm)
        .padding(.bottom, HemorySpacing.sm)
    }
}

// MARK: - Summary Bar

private extension TimelineView {
    var summaryBar: some View {
        HStack(spacing: HemorySpacing.lg) {
            summaryItem(icon: "waveform", value: "\(viewModel.sessionCount)", label: "会话")
            summaryItem(icon: "clock", value: formattedDuration, label: "时长")
            summaryItem(icon: "person.2", value: "\(viewModel.uniqueSpeakerCount)", label: "说话人")
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.vertical, HemorySpacing.sm)
        .background(Color.hemoryCard.opacity(0.5))
    }
    
    var formattedDuration: String {
        let totalMinutes = viewModel.totalDurationMs / 60000
        if totalMinutes < 60 {
            return "\(totalMinutes)分"
        }
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        return mins > 0 ? "\(hours)时\(mins)分" : "\(hours)时"
    }
    
    func summaryItem(icon: String, value: String, label: String) -> some View {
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
}

// MARK: - 24h Timeline

private extension TimelineView {
    var timelineScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                ZStack(alignment: .topLeading) {
                    // Hour grid lines
                    hourGrid
                    
                    // Segment blocks
                    ForEach(viewModel.segments) { segment in
                        segmentBlock(segment)
                    }
                    
                    // Current time indicator (only for today)
                    if Calendar.current.isDateInToday(viewModel.currentDate) {
                        currentTimeIndicator
                    }
                }
                .frame(height: 24 * hourHeight)
                .padding(.bottom, bottomPadding)
            }
            .onAppear {
                // Scroll to first segment or current hour
                if let first = viewModel.segments.first {
                    let hour = Calendar.current.component(.hour, from: first.startDate)
                    proxy.scrollTo(max(0, hour - 1), anchor: .top)
                } else if Calendar.current.isDateInToday(viewModel.currentDate) {
                    let currentHour = Calendar.current.component(.hour, from: Date())
                    proxy.scrollTo(max(0, currentHour - 1), anchor: .top)
                }
            }
        }
    }
    
    var hourHeight: CGFloat { 60 }
    var timeColumnWidth: CGFloat { 44 }
    var segmentLeading: CGFloat { 52 }
    
    var hourGrid: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                HStack(alignment: .top, spacing: 0) {
                    Text(String(format: "%02d:00", hour))
                        .font(HemoryFont.small(10))
                        .foregroundColor(.hemoryGray500)
                        .frame(width: timeColumnWidth, alignment: .trailing)
                        .padding(.trailing, HemorySpacing.xs)
                    
                    Rectangle()
                        .fill(Color.hemoryGray800.opacity(0.5))
                        .frame(height: 0.5)
                        .frame(maxWidth: .infinity)
                }
                .frame(height: hourHeight)
                .id(hour)
            }
        }
    }
    
    func segmentBlock(_ segment: TimelineSegment) -> some View {
        let startHour = Calendar.current.component(.hour, from: segment.startDate)
        let startMinute = Calendar.current.component(.minute, from: segment.startDate)
        let startMinutes = startHour * 60 + startMinute
        
        let durationMinutes = max(segment.durationMs / 60000, 2) // min 2 min visual height
        let yOffset = CGFloat(startMinutes) / 60.0 * hourHeight
        let height = max(CGFloat(durationMinutes) / 60.0 * hourHeight, 8)
        
        return RoundedRectangle(cornerRadius: 4)
            .fill(segmentFillColor(segment))
            .frame(height: height)
            .padding(.leading, segmentLeading)
            .padding(.trailing, HemorySpacing.md)
            .offset(y: yOffset)
            .allowsHitTesting(false)
    }
    
    var currentTimeIndicator: some View {
        let now = Date()
        let hour = Calendar.current.component(.hour, from: now)
        let minute = Calendar.current.component(.minute, from: now)
        let yOffset = CGFloat(hour * 60 + minute) / 60.0 * hourHeight
        
        return HStack(spacing: 0) {
            Circle()
                .fill(Color.hemoryRed)
                .frame(width: 8, height: 8)
                .padding(.leading, timeColumnWidth - 4)
            
            Rectangle()
                .fill(Color.hemoryRed)
                .frame(height: 1)
                .frame(maxWidth: .infinity)
        }
        .offset(y: yOffset - 4)
    }
    
    // MARK: - Segment Fill Color
    
    func segmentFillColor(_ segment: TimelineSegment) -> Color {
        switch segment.status {
        case .uploaded: return .hemoryBlue.opacity(0.12)
        case .processed: return .hemoryBlue.opacity(0.2)
        case .failed: return .hemoryRed.opacity(0.12)
        }
    }
}

// MARK: - Empty & Loading States

private extension TimelineView {
    var loadingView: some View {
        VStack(spacing: HemorySpacing.md) {
            Spacer()
            ProgressView()
                .tint(.hemoryBlue)
            Text("加载时间线...")
                .font(HemoryFont.body())
                .foregroundColor(.hemoryGray400)
            Spacer()
        }
    }
    
    var emptyStateView: some View {
        VStack(spacing: HemorySpacing.md) {
            Spacer()
            Image(systemName: "waveform.slash")
                .font(.system(size: 48))
                .foregroundColor(.hemoryGray600)
            Text("今天还没有录音")
                .font(HemoryFont.headline())
                .foregroundColor(.hemoryGray400)
            Text("戴上 Watch 开始录音吧")
                .font(HemoryFont.body())
                .foregroundColor(.hemoryGray500)
            Spacer()
        }
    }
}

// MARK: - Date Picker Sheet

private extension TimelineView {
    var datePickerSheet: some View {
        NavigationView {
            VStack {
                DatePicker(
                    "选择日期",
                    selection: Binding(
                        get: { viewModel.currentDate },
                        set: { date in
                            viewModel.goToDate(date)
                            showDatePicker = false
                        }
                    ),
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                .tint(.hemoryBlue)
                .padding()
                
                Spacer()
            }
            .background(Color.hemoryBackground)
            .navigationTitle("选择日期")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showDatePicker = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("今天") {
                        viewModel.goToDate(Date())
                        showDatePicker = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .preferredColorScheme(.dark)
    }
}
