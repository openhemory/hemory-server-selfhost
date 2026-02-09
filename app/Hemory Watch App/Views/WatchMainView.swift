//
//  WatchMainView.swift
//  Hemory Watch App
//
//  Main navigation view with Breathing Aura interface (v4.0)
//  Supports auto-record from Complication deep link and App Intents (Action Button)
//

import SwiftUI

struct WatchMainView: View {
    @EnvironmentObject var viewModel: RecordingViewModel
    @EnvironmentObject var authState: WatchAuthState
    @State private var currentPage: PageType = .main
    @State private var showSettings = false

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
                        // onSwipeUp callback — Tier 2 认证检查
                        if authState.requireAppleLogin(prompt: "登录以查看您的录音") {
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                                currentPage = .fileList
                            }
                        }
                    }
                    .transition(.move(edge: .bottom))
                }

                // Page 2: File List (Memories)
                if currentPage == .fileList {
                    MemoriesListView(
                        viewModel: viewModel,
                        selectedRecordingIndex: .constant(nil),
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
            .onAppear {
                // 预热音频会话，减少首次录音延迟
                viewModel.warmUpAudioSession()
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
            .onChange(of: authState.isAppleLoggedIn) { _, isLoggedIn in
                // 登录成功后，如果当前在主页，自动导航到录音列表
                if isLoggedIn && currentPage == .main {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                        currentPage = .fileList
                    }
                }
            }
        }
    }

    /// Handle auto-record request from Complication or App Intent
    private func handleAutoRecord() {
        print("🎙️ [WatchMainView] handleAutoRecord called")
        print("   viewModel.isRecording: \(viewModel.isRecording)")
        print("   viewModel.pendingRecordingID: \(viewModel.currentRecordingID?.uuidString ?? "nil")")
        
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
                print("🎙️ [WatchMainView] Starting recording after delay...")
                self.viewModel.startRecording()
                print("🎙️ [WatchMainView] startRecording() called, isRecording: \(self.viewModel.isRecording)")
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
        .environmentObject(RecordingViewModel())
        .environmentObject(WatchAuthState())
}
