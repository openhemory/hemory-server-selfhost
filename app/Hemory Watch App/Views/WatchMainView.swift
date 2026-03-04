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
                        // onSwipeUp — 直接进入录音列表，登录检查移至刷新按钮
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
                // 延迟预热音频会话，避免与 UI 首帧渲染争抢内存
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                    viewModel.warmUpAudioSession()
                }
                
                // 冷启动 deep link：onOpenURL 可能在 onChange 订阅前触发，
                // 导致 shouldAutoRecord 初始值已为 true 但 onChange 不触发
                if shouldAutoRecord {
                    handleAutoRecord()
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
                    .environmentObject(authState)
            }
            .overlay {
                if authState.hasValidToken, let isBound = authState.vaultBound, !isBound {
                    unboundPromptCard
                }
            }
            .overlay {
                if viewModel.showScheduleStopOverlay {
                    ScheduleStopOverlayView()
                        .environmentObject(viewModel)
                        .transition(.opacity)
                }
            }

        }
    }

    /// Handle auto-record request from Complication or App Intent
    private func handleAutoRecord() {
        LogManager.shared.info(.app, "handleAutoRecord called, isRecording=\(viewModel.isRecording), pendingRecordingID=\(viewModel.currentRecordingID?.uuidString ?? "nil")")
        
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
            // Wait for initialization to complete (orphan recovery)
            waitForInitialization {
                // Small delay to ensure UI is ready
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    LogManager.shared.info(.app, "handleAutoRecord: starting recording after delay...")
                    self.viewModel.startRecording()
                    LogManager.shared.info(.app, "handleAutoRecord: startRecording() called, isRecording=\(self.viewModel.isRecording)")
                }
            }
        } else {
            LogManager.shared.debug(.app, "handleAutoRecord: already recording, skipping")
        }
    }
    
    /// Wait for RecordingViewModel initialization (orphan recovery) to complete
    private func waitForInitialization(completion: @escaping () -> Void) {
        if viewModel.isInitialized {
            completion()
            return
        }
        
        LogManager.shared.debug(.app, "handleAutoRecord: waiting for initialization...")
        
        let maxWaitTime: TimeInterval = 5.0
        let checkInterval: TimeInterval = 0.5
        let startTime = Date()
        
        func checkInitialized() {
            if viewModel.isInitialized {
                LogManager.shared.debug(.app, "handleAutoRecord: initialization complete")
                completion()
            } else if Date().timeIntervalSince(startTime) >= maxWaitTime {
                LogManager.shared.warning(.app, "handleAutoRecord: initialization timeout, starting anyway")
                completion()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + checkInterval) {
                    checkInitialized()
                }
            }
        }
        
        checkInitialized()
    }

    /// Handle stop recording request from App Intent
    private func handleStopRecording() {
        if viewModel.isRecording {
            viewModel.stopRecording()
            LogManager.shared.info(.app, "Stopped recording from Intent")
        }
    }
    
    // MARK: - Unbound Prompt
    
    private var unboundPromptCard: some View {
        VStack(spacing: 8) {
            Spacer()
            VStack(spacing: 6) {
                Image(systemName: "link.badge.plus")
                    .font(.title3)
                    .foregroundColor(.yellow)
                Text("请先在 iPhone 上完成首次设置")
                    .font(.caption)
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
            }
            .padding(12)
            .background(.ultraThinMaterial)
            .cornerRadius(12)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .allowsHitTesting(false)
    }
}

#Preview {
    WatchMainView()
        .environmentObject(RecordingViewModel())
        .environmentObject(WatchAuthState())
}
