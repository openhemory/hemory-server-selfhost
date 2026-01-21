//
//  WatchMainView.swift
//  Hemory Watch App
//
//  Main navigation view with Breathing Aura interface (v4.0)
//  Supports auto-record from Complication deep link and App Intents (Action Button)
//

import SwiftUI

struct WatchMainView: View {
    @StateObject private var viewModel = RecordingViewModel()
    @State private var currentPage: PageType = .main
    @State private var selectedRecordingIndex: Int?
    @State private var showSettings = false
    @State private var showDetail = false

    // Deep link support: auto-start recording
    @Binding var shouldAutoRecord: Bool

    // App Intent notification support
    @State private var intentTriggered = false

    init(shouldAutoRecord: Binding<Bool> = .constant(false)) {
        _shouldAutoRecord = shouldAutoRecord
    }

    enum PageType {
        case main       // Breathing Aura (was: recording)
        case fileList   // Memories list
        case settings
        case detail
    }

    var body: some View {
        NavigationStack {
            ZStack {
                // Default background: black (matches stopped state)
                // Each page (BreathingAuraView, MemoriesListView) controls its own background
                Color.black
                    .edgesIgnoringSafeArea(.all)

                // Page 1: Breathing Aura (Main)
                if currentPage == .main {
                    BreathingAuraView(viewModel: viewModel) {
                        // onSwipeUp callback
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                            currentPage = .fileList
                        }
                    }
                    .transition(.move(edge: .bottom))
                }

                // Page 2: File List (Memories)
                if currentPage == .fileList {
                    MemoriesListView(
                        viewModel: viewModel,
                        selectedRecordingIndex: $selectedRecordingIndex,
                        showSettings: $showSettings,
                        onBack: {
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                                currentPage = .main
                            }
                        }
                    )
                    .transition(.move(edge: .top))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .edgesIgnoringSafeArea(.all)
            .onChange(of: selectedRecordingIndex) { _, newIndex in
                if newIndex != nil {
                    showDetail = true
                }
            }
            .onChange(of: shouldAutoRecord) { _, shouldRecord in
                if shouldRecord {
                    handleAutoRecord()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .startRecordingFromIntent)) { _ in
                handleAutoRecord()
            }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("stopRecordingFromIntent"))) { _ in
                handleStopRecording()
            }
            .sheet(isPresented: $showSettings) {
                AuraSettingsView()
            }
            .sheet(isPresented: $showDetail) {
                if let index = selectedRecordingIndex,
                   index < viewModel.recordings.count {
                    let recording = viewModel.recordings[index]
                    AuraPlaybackDetailView(
                        recording: recording,
                        recordingURL: viewModel.getRecordingURL(for: recording),
                        onDelete: {
                            viewModel.deleteRecording(at: index)
                            showDetail = false
                            selectedRecordingIndex = nil
                        },
                        onSync: {
                            viewModel.syncRecording(at: index)
                        },
                        isSyncing: viewModel.isSyncing(recording),
                        syncProgress: viewModel.syncProgress
                    )
                    .onDisappear {
                        selectedRecordingIndex = nil
                    }
                }
            }
        }
    }

    /// Handle auto-record request from Complication or App Intent
    private func handleAutoRecord() {
        // Reset flag
        shouldAutoRecord = false

        // Navigate to main page if not already there
        if currentPage != .main {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                currentPage = .main
            }
        }

        // Start recording if not already recording
        if !viewModel.isRecording {
            // Small delay to ensure UI is ready
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                viewModel.startRecording()
                print("🎙️ Auto-started recording from Complication/Intent")
            }
        } else {
            print("ℹ️ Already recording, skipping auto-record")
        }
    }

    /// Handle stop recording request from App Intent
    private func handleStopRecording() {
        if viewModel.isRecording {
            viewModel.stopRecording()
            print("🛑 Stopped recording from Intent")
        }
    }
}

#Preview {
    WatchMainView()
}
