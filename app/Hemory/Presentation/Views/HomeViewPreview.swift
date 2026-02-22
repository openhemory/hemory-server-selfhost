//
//  HomeViewPreview.swift
//  Hemory
//
//  HomeView 预览 - 展示真实时间线数据驱动的 UI
//

import SwiftUI

#Preview("HomeView - 有录音数据") {
    HomeViewPreviewWrapper(mockScenario: .withRecordings)
}

#Preview("HomeView - 空状态") {
    HomeViewPreviewWrapper(mockScenario: .empty)
}

#Preview("HomeView - 加载中") {
    HomeViewPreviewWrapper(mockScenario: .loading)
}

// MARK: - Preview Wrapper

struct HomeViewPreviewWrapper: View {
    enum MockScenario {
        case withRecordings
        case empty
        case loading
    }
    
    let mockScenario: MockScenario
    @StateObject private var mockViewModel = MockTimelineViewModel()
    
    var body: some View {
        GeometryReader { geometry in
            HomeView(
                showSidebar: .constant(false),
                isRecording: .constant(false),
                globalStatus: .constant(.idle),
                globalProgress: .constant(0),
                conflictCount: .constant(0),
                safeAreaTop: geometry.safeAreaInsets.top,
                bottomPadding: 120
            )
            .onAppear {
                setupMockData()
            }
        }
        .preferredColorScheme(.dark)
    }
    
    private func setupMockData() {
        switch mockScenario {
        case .withRecordings:
            mockViewModel.setupWithRecordings()
        case .empty:
            mockViewModel.setupEmpty()
        case .loading:
            mockViewModel.setupLoading()
        }
    }
}

// MARK: - Mock Timeline ViewModel

@MainActor
class MockTimelineViewModel: ObservableObject {
    @Published var currentDate: Date = Date()
    @Published var timeline: DailyTimeline?
    @Published var isLoading = false
    @Published var isOffline = false
    
    /// Helper to create a UTC date for mock data
    private func makeUTCTimeString(hour: Int, minute: Int) -> String {
        String(format: "2026-02-22T%02d:%02d:00Z", hour, minute)
    }
    
    func setupWithRecordings() {
        isLoading = false
        timeline = DailyTimeline(
            date: "2026-02-22",
            version: 1,
            updatedAt: Date(),
            segments: [
                TimelineSegment(
                    baseName: "20260222_093000",
                    startTime: makeUTCTimeString(hour: 1, minute: 30),
                    endTime: makeUTCTimeString(hour: 2, minute: 15),
                    durationMs: 2700000, // 45 分钟
                    segmentCount: 3,
                    convId: "conv_20260222_093000",
                    status: .processed,
                    effectiveDurationMs: 2400000,
                    silenceRatio: 0.11,
                    speakerCount: 3,
                    speakers: ["Alice", "Bob", "Charlie"]
                ),
                TimelineSegment(
                    baseName: "20260222_113000",
                    startTime: makeUTCTimeString(hour: 3, minute: 30),
                    endTime: makeUTCTimeString(hour: 3, minute: 50),
                    durationMs: 1200000, // 20 分钟
                    segmentCount: 2,
                    convId: nil,
                    status: .uploaded,
                    effectiveDurationMs: nil,
                    silenceRatio: nil,
                    speakerCount: nil,
                    speakers: nil
                ),
                TimelineSegment(
                    baseName: "20260222_143000",
                    startTime: makeUTCTimeString(hour: 6, minute: 30),
                    endTime: makeUTCTimeString(hour: 7, minute: 45),
                    durationMs: 4500000, // 75 分钟
                    segmentCount: 5,
                    convId: "conv_20260222_143000",
                    status: .processed,
                    effectiveDurationMs: 4200000,
                    silenceRatio: 0.067,
                    speakerCount: 2,
                    speakers: ["David", "Emma"]
                ),
                TimelineSegment(
                    baseName: "20260222_170000",
                    startTime: makeUTCTimeString(hour: 9, minute: 0),
                    endTime: makeUTCTimeString(hour: 9, minute: 30),
                    durationMs: 1800000, // 30 分钟
                    segmentCount: 2,
                    convId: nil,
                    status: .failed,
                    effectiveDurationMs: nil,
                    silenceRatio: nil,
                    speakerCount: nil,
                    speakers: nil
                )
            ]
        )
    }
    
    func setupEmpty() {
        isLoading = false
        timeline = DailyTimeline(
            date: "2026-02-22",
            version: 1,
            updatedAt: Date(),
            segments: []
        )
    }
    
    func setupLoading() {
        isLoading = true
        timeline = nil
    }
}
