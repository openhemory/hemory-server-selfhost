//
//  MainView.swift
//  Hemory
//
//  主视图 - 底部导航 (3 Tab 左对齐) + FAB
//

import SwiftUI

struct MainView: View {
    @EnvironmentObject var appState: AppState
    @State private var selectedTab: Tab = .home
    @State private var showSidebar = false
    @State private var showAskAI = false
    @State private var isRecording = false
    @State private var showSettings = false
    @State private var showCalendar = false
    @State private var showDebugPanel = false
    
    // 全局状态
    @State private var globalStatus: GlobalStatus = .idle
    @State private var globalProgress: Double = 0
    @State private var conflictCount: Int = 0
    
    enum Tab: String, CaseIterable {
        case home, topic, persona
        
        var icon: String {
            switch self {
            case .home: return "house.fill"
            case .topic: return "square.stack.fill"
            case .persona: return "person.2.fill"
            }
        }
    }
    
    enum GlobalStatus {
        case idle, recording, transcribing, syncing, conflict
    }
    
    var body: some View {
        GeometryReader { geometry in
            let safeArea = geometry.safeAreaInsets
            let screenHeight = geometry.size.height
            let bottomNavHeight: CGFloat = 60
            
            ZStack {
                Color.hemoryBackground.ignoresSafeArea()
                
                // Main Content
                ZStack {
                    switch selectedTab {
                    case .home:
                        HomeView(
                            showSidebar: $showSidebar,
                            isRecording: $isRecording,
                            globalStatus: $globalStatus,
                            globalProgress: $globalProgress,
                            conflictCount: $conflictCount,
                            safeAreaTop: safeArea.top,
                            bottomPadding: bottomNavHeight + safeArea.bottom + 20,
                            onOpenSettings: { showSettings = true },
                            onOpenCalendar: { showCalendar = true }
                        )
                    case .topic:
                        TopicView(
                            safeAreaTop: safeArea.top,
                            bottomPadding: bottomNavHeight + safeArea.bottom + 20
                        )
                    case .persona:
                        PersonaView(
                            safeAreaTop: safeArea.top,
                            screenHeight: screenHeight,
                            bottomPadding: bottomNavHeight + safeArea.bottom + 20
                        )
                    }
                }
                
                // Bottom Navigation (左对齐) + FAB (右下角)
                VStack {
                    Spacer()
                    HStack(alignment: .bottom) {
                        bottomTabBar
                        Spacer()
                        askAIFAB
                    }
                    .padding(.horizontal, HemorySpacing.lg)
                    .padding(.bottom, max(safeArea.bottom, HemorySpacing.md))
                }
                
                // Sidebar Overlay
                if showSidebar {
                    SidebarView(
                        isPresented: $showSidebar,
                        onOpenSettings: { showSettings = true }
                    )
                }
                
                // Settings View
                if showSettings {
                    SettingsView(
                        isPresented: $showSettings,
                        safeAreaTop: safeArea.top,
                        syncStatus: conflictCount > 0 ? .conflict : .synced,
                        conflictCount: conflictCount
                    )
                }
                
                // Calendar View
                if showCalendar {
                    CalendarFullScreenView(
                        isPresented: $showCalendar,
                        safeAreaTop: safeArea.top
                    )
                }
                
                // Ask AI Modal
                if showAskAI {
                    AskAIModal(isPresented: $showAskAI, screenHeight: screenHeight)
                }
                
                // Debug Panel (bottom)
                #if DEBUG
                if showDebugPanel {
                    VStack {
                        Spacer()
                        TaskQueueDebugView(isPresented: $showDebugPanel)
                            .padding(.bottom, 80 + safeArea.bottom)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                #endif
            }
            .ignoresSafeArea()
            #if DEBUG
            .onShake {
                withAnimation(.spring(response: 0.3)) {
                    showDebugPanel.toggle()
                }
            }
            #endif
        }
    }
    
    // MARK: - Bottom Tab Bar
    private var bottomTabBar: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { tab in
                Button {
                    withAnimation(.spring(response: 0.3)) {
                        selectedTab = tab
                    }
                } label: {
                    Image(systemName: tab.icon)
                        .font(.system(size: 20))
                        .foregroundColor(selectedTab == tab ? .white : .hemoryGray400)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                        .background(
                            selectedTab == tab
                                ? Color.white.opacity(0.2)
                                : Color.clear
                        )
                        .clipShape(Capsule())
                }
            }
        }
        .padding(4)
        .background(.white.opacity(0.1))
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.2), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
    }
    
    // MARK: - Ask AI FAB
    private var askAIFAB: some View {
        Button {
            showAskAI = true
        } label: {
            Image(systemName: "sparkles")
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 52, height: 52)
                .background(LinearGradient.hemoryPrimaryGradient)
                .clipShape(Circle())
                .shadow(color: .hemoryPurple.opacity(0.4), radius: 12, y: 4)
        }
    }
}

#Preview {
    MainView()
        .environmentObject(AppState())
}
