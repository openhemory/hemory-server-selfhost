//
//  SettingsView.swift
//  Hemory
//
//  设置视图 - P0 核心功能
//

import SwiftUI
import HealthKit

struct SettingsView: View {
    @Binding var isPresented: Bool
    @EnvironmentObject var appState: AppState
    var safeAreaTop: CGFloat = 0
    var syncStatus: SyncStatus = .synced
    var conflictCount: Int = 0
    
    @State private var showRecordingCardSettings = false
    @State private var showRecordingScheduleSettings = false
    @State private var showWatchLogs = false
    @State private var showIPhoneLogs = false
    @State private var showMCPServerShare = false
    @State private var showSignOutConfirm = false
    @State private var healthKitAvailable = HKHealthStore.isHealthDataAvailable()
    @State private var defaultWakeHour: Int = {
        if let stored = UserDefaults.standard.object(forKey: "timeline.defaultWakeHour") as? Int {
            return stored
        }
        return 7
    }()
    
    enum SyncStatus {
        case synced, syncing, conflict, error
        
        var icon: String {
            switch self {
            case .synced: return "checkmark.circle.fill"
            case .syncing: return "arrow.triangle.2.circlepath"
            case .conflict: return "exclamationmark.triangle.fill"
            case .error: return "xmark.circle.fill"
            }
        }
        
        var color: Color {
            switch self {
            case .synced: return .hemoryGreen
            case .syncing: return .hemoryBlue
            case .conflict: return .hemoryYellow
            case .error: return .hemoryRed
            }
        }
        
        var text: String {
            switch self {
            case .synced: return "已同步"
            case .syncing: return "同步中..."
            case .conflict: return "有冲突"
            case .error: return "同步失败"
            }
        }
    }
    
    var body: some View {
        NavigationStack {
        ZStack {
            Color.hemoryBackground.ignoresSafeArea()
            
            VStack(spacing: 0) {
                // Header
                headerView
                
                ScrollView(showsIndicators: false) {
                    VStack(spacing: HemorySpacing.lg) {
                        accountSection
                        deviceSection
                        scheduleSection
                        dataSection
                        if healthKitAvailable {
                            healthSection
                        }
                        calendarSection
                        otherSection
                    }
                    .padding(.horizontal, HemorySpacing.md)
                    .padding(.bottom, HemorySpacing.xxl)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .transition(.move(edge: .trailing))
        .toolbar(.hidden, for: .navigationBar)
        }
    }
    
    // MARK: - Header
    private var headerView: some View {
        HStack {
            Button { isPresented = false } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
            }
            Spacer()
            Text("设置")
                .font(HemoryFont.headline(18))
                .foregroundColor(.white)
            Spacer()
            Color.clear.frame(width: 40, height: 40)
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.top, safeAreaTop + HemorySpacing.md)
        .padding(.bottom, HemorySpacing.md)
    }
    
    // MARK: - Account Section
    private var accountSection: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.sm) {
            Text("账号")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray500)
                .padding(.horizontal, 4)
            
            CardView(padding: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: 16) {
                        ZStack {
                            Circle()
                                .fill(LinearGradient.hemoryPrimaryGradient)
                                .frame(width: 56, height: 56)
                            Image(systemName: ConnectionMode.current == .selfhost ? "server.rack" : "person.crop.circle.fill")
                                .font(.system(size: 22))
                                .foregroundColor(.white)
                        }
                        
                        VStack(alignment: .leading, spacing: 4) {
                            Text(appState.currentUser?.name ?? accountDisplayName)
                                .font(HemoryFont.headline(16))
                                .foregroundColor(.white)
                            
                            HStack(spacing: 6) {
                                Text(ConnectionMode.current == .selfhost ? "自托管" : "iCloud")
                                    .font(.system(size: 11, weight: .medium))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(ConnectionMode.current == .selfhost ? Color.orange.opacity(0.2) : Color.hemoryBlue.opacity(0.2))
                                    .foregroundColor(ConnectionMode.current == .selfhost ? .orange : .hemoryBlue)
                                    .cornerRadius(4)
                                
                                Text(accountIdText)
                                    .font(HemoryFont.caption())
                                    .foregroundColor(.hemoryGray500)
                                    .lineLimit(1)
                            }
                        }
                        
                        Spacer()
                    }
                    .padding(HemorySpacing.md)
                    
                    Divider().background(Color.hemoryGray800).padding(.horizontal, HemorySpacing.md)
                    
                    Button {
                        showSignOutConfirm = true
                    } label: {
                        HStack {
                            Image(systemName: "rectangle.portrait.and.arrow.right")
                                .font(.system(size: 16))
                                .foregroundColor(.hemoryRed)
                            Text("退出登录")
                                .font(HemoryFont.body())
                                .foregroundColor(.hemoryRed)
                            Spacer()
                        }
                        .padding(HemorySpacing.md)
                        .contentShape(Rectangle())
                    }
                }
            }
        }
        .alert("退出登录", isPresented: $showSignOutConfirm) {
            Button("退出", role: .destructive) {
                Task {
                    await appState.signOut()
                    isPresented = false
                }
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("退出后可使用其他账号登录，本地数据不会被删除。")
        }
    }
    
    private var accountDisplayName: String {
        if let userId = appState.currentUser?.appleUserId {
            return String(userId.prefix(12)) + "..."
        }
        return "未知用户"
    }
    
    private var accountIdText: String {
        if let userId = appState.currentUser?.appleUserId {
            return String(userId.prefix(8))
        }
        return ""
    }
    
    // MARK: - Device Section
    private var deviceSection: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.sm) {
            Text("设备")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray500)
                .padding(.horizontal, 4)
            
            CardView(padding: 0) {
                VStack(spacing: 0) {
                    Button {
                        showRecordingCardSettings = true
                    } label: {
                        SettingsRow(
                            icon: "mic.fill",
                            iconColor: .hemoryBlue,
                            title: "录音卡",
                            subtitle: "已连接 · 电量 85% 🧪"
                        )
                    }
                    
                    Divider().background(Color.hemoryGray800).padding(.horizontal, HemorySpacing.md)
                    
                    Button {
                        showIPhoneLogs = true
                    } label: {
                        SettingsRow(
                            icon: "iphone",
                            iconColor: .hemoryGreen,
                            title: "iPhone 日志",
                            subtitle: iPhoneLogSubtitle
                        )
                    }
                    
                    Divider().background(Color.hemoryGray800).padding(.horizontal, HemorySpacing.md)
                    
                    Button {
                        showWatchLogs = true
                    } label: {
                        SettingsRow(
                            icon: "doc.text.magnifyingglass",
                            iconColor: .hemoryPurple,
                            title: "Watch 日志",
                            subtitle: watchLogSubtitle
                        )
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showRecordingCardSettings) {
            RecordingCardSettingsView(isPresented: $showRecordingCardSettings, safeAreaTop: safeAreaTop)
        }
        .sheet(isPresented: $showWatchLogs) {
            NavigationStack {
                WatchLogListView()
            }
        }
        .sheet(isPresented: $showIPhoneLogs) {
            NavigationStack {
                iPhoneLogListView()
            }
        }
    }
    
    private var watchLogSubtitle: String {
        let fm = FileManager.default
        let logsDir = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("watch-logs", isDirectory: true)
        guard let files = try? fm.contentsOfDirectory(at: logsDir, includingPropertiesForKeys: nil)
            .filter({ $0.pathExtension == "log" }) else {
            return "暂无日志"
        }
        return files.isEmpty ? "暂无日志" : "\(files.count) 份日志"
    }
    
    private var iPhoneLogSubtitle: String {
        let files = iPhoneLogger.shared.logFileURLs()
        return files.isEmpty ? "暂无日志" : "\(files.count) 份日志"
    }
    
    // MARK: - Schedule Section
    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.sm) {
            Text("录音调度")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray500)
                .padding(.horizontal, 4)
            
            CardView(padding: 0) {
                NavigationLink(destination: RecordingScheduleSettingsView()) {
                    SettingsRow(
                        icon: "clock.badge.checkmark",
                        iconColor: .hemoryGreen,
                        title: "录音调度",
                        subtitle: scheduleSubtitle
                    )
                }
            }
        }
    }
    
    private var scheduleSubtitle: String {
        guard let schedule = RecordingSchedule.load(), schedule.enabled else {
            return "未启用"
        }
        return schedule.summaryText
    }
    
    // MARK: - Data Section (P0 重点)
    private var dataSection: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.sm) {
            Text("数据")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray500)
                .padding(.horizontal, 4)
            
            CardView(padding: 0) {
                VStack(spacing: 0) {
                    // iCloud 同步 🧪
                    SettingsRow(
                        icon: "icloud.fill",
                        iconColor: .hemoryBlue,
                        title: "iCloud 同步 🧪",
                        subtitle: nil,
                        trailing: {
                            AnyView(
                                HStack(spacing: 8) {
                                    Image(systemName: syncStatus.icon)
                                        .foregroundColor(syncStatus.color)
                                    Text(syncStatus.text)
                                        .font(HemoryFont.small())
                                        .foregroundColor(syncStatus.color)
                                    if conflictCount > 0 {
                                        Text("\(conflictCount)")
                                            .font(HemoryFont.small())
                                            .foregroundColor(.hemoryYellow)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 2)
                                            .background(Color.hemoryYellow.opacity(0.2))
                                            .cornerRadius(HemoryRadius.full)
                                    }
                                }
                            )
                        }
                    )
                    
                    Divider().background(Color.hemoryGray800).padding(.horizontal, HemorySpacing.md)
                    
                    // 备份
                    SettingsRow(
                        icon: "externaldrive.fill",
                        iconColor: .hemoryGreen,
                        title: "备份",
                        subtitle: "上次备份: 3天前 🧪"
                    )
                    
                    Divider().background(Color.hemoryGray800).padding(.horizontal, HemorySpacing.md)
                    
                    // MCP
                    Button {
                        showMCPServerShare = true
                    } label: {
                        SettingsRow(
                            icon: "server.rack",
                            iconColor: .hemoryPurple,
                            title: "MCP",
                            subtitle: "AI 数据访问"
                        )
                    }
                }
            }
        }
        .sheet(isPresented: $showMCPServerShare) {
            MCPServerShareView()
        }
    }
    
    // MARK: - Health Section
    private var healthSection: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.sm) {
            Text("健康")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray500)
                .padding(.horizontal, 4)
            
            CardView(padding: 0) {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    SettingsRow(
                        icon: "heart.fill",
                        iconColor: .hemoryRed,
                        title: "健康数据",
                        subtitle: "叠加心率、步数、睡眠"
                    )
                }
            }
        }
    }
    
    // MARK: - Calendar Section
    private var calendarSection: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.sm) {
            Text("日历")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray500)
                .padding(.horizontal, 4)
            
            CardView(padding: 0) {
                VStack(spacing: 0) {
                    NavigationLink(destination: CalendarSourcePickerView()) {
                        SettingsRow(
                            icon: "calendar",
                            iconColor: .orange,
                            title: "日历源管理",
                            subtitle: calendarSubtitle
                        )
                    }
                    
                    Divider().padding(.leading, 44)
                    
                    HStack {
                        Image(systemName: "sunrise.fill")
                            .font(.system(size: 16))
                            .foregroundColor(.yellow)
                            .frame(width: 28, height: 28)
                        
                        Text("默认起床时间")
                            .font(HemoryFont.body())
                            .foregroundColor(.white)
                        
                        Spacer()
                        
                        Picker("", selection: $defaultWakeHour) {
                            ForEach(0...23, id: \.self) { hour in
                                Text(String(format: "%02d:00", hour)).tag(hour)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(.hemoryGray400)
                    }
                    .padding(.horizontal, HemorySpacing.md)
                    .padding(.vertical, 12)
                }
            }
            .onChange(of: defaultWakeHour) { _, newValue in
                Task { await UserConfigService.shared.setDefaultWakeHour(newValue) }
            }
        }
    }
    
    private var calendarSubtitle: String {
        let count = UserDefaults.standard.stringArray(forKey: "calendar.selectedIDs")?.count ?? 0
        return count > 0 ? "已选 \(count) 个日历" : "选择要叠加的日历"
    }
    
    // MARK: - Other Section
    private var otherSection: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.sm) {
            Text("其他")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray500)
                .padding(.horizontal, 4)
            
            CardView(padding: 0) {
                VStack(spacing: 0) {
                    SettingsRow(
                        icon: "bell.fill",
                        iconColor: .pink,
                        title: "通知 🧪",
                        subtitle: nil
                    )
                    
                    Divider().background(Color.hemoryGray800).padding(.horizontal, HemorySpacing.md)
                    
                    SettingsRow(
                        icon: "questionmark.circle.fill",
                        iconColor: .cyan,
                        title: "反馈 🧪",
                        subtitle: nil
                    )
                    
                    Divider().background(Color.hemoryGray800).padding(.horizontal, HemorySpacing.md)
                    
                    SettingsRow(
                        icon: "info.circle.fill",
                        iconColor: .hemoryGray500,
                        title: "关于",
                        subtitle: "v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0") (Build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"))"
                    )
                }
            }
        }
    }
}

// MARK: - Settings Row
struct SettingsRow<Trailing: View>: View {
    let icon: String
    let iconColor: Color
    let title: String
    var subtitle: String?
    var trailing: (() -> Trailing)?
    
    init(icon: String, iconColor: Color, title: String, subtitle: String? = nil, trailing: (() -> Trailing)? = nil) {
        self.icon = icon
        self.iconColor = iconColor
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }
    
    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(iconColor.opacity(0.2))
                    .frame(width: 40, height: 40)
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundColor(iconColor)
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(HemoryFont.body())
                    .foregroundColor(.white)
                if let subtitle = subtitle {
                    Text(subtitle)
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                }
            }
            
            Spacer()
            
            if let trailing = trailing {
                trailing()
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14))
                    .foregroundColor(.hemoryGray600)
            }
        }
        .padding(HemorySpacing.md)
        .contentShape(Rectangle())
    }
}

// Extension for SettingsRow without trailing
extension SettingsRow where Trailing == EmptyView {
    init(icon: String, iconColor: Color, title: String, subtitle: String? = nil) {
        self.icon = icon
        self.iconColor = iconColor
        self.title = title
        self.subtitle = subtitle
        self.trailing = nil
    }
}

#Preview {
    SettingsView(isPresented: .constant(true))
        .environmentObject(AppState())
}
