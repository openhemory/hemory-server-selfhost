//
//  AuraSettingsView.swift
//  Hemory Watch App
//
//  v4.0 Settings view with new theme
//

import SwiftUI

struct AuraSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var authState: WatchAuthState

    // Auto resume setting
    @AppStorage("autoResumeAfterInterruption") private var autoResume = true
    
    // Wi-Fi only upload setting
    @AppStorage("wifiOnlyUpload") private var wifiOnlyUpload = false
    
    // Navigation state
    @State private var showLogViewer = false
    @State private var showADTSGateTest = false
    @State private var showScheduleDetail = false
    @State private var showSignOutConfirm = false

    var body: some View {
        ZStack {
            // Background
            AuraTheme.backgroundGradient
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Header with close button
                HStack {
                    AuraCornerButton(icon: "chevron.down", color: AuraTheme.lavender) {
                        dismiss()
                    }

                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.top, -30)
                .padding(.bottom, 6)

                // Scrollable settings items
                ScrollView {
                    VStack(spacing: 8) {
                        // Auto Resume Toggle
                        AuraSettingsToggle(
                            label: "Auto Resume",
                            sublabel: "Auto-detect mic and resume after interruption",
                            isOn: $autoResume
                        )
                        
                        // Wi-Fi Only Upload Toggle
                        AuraSettingsToggle(
                            label: "Wi-Fi Only",
                            sublabel: "Pause uploads on cellular or hotspot",
                            isOn: $wifiOnlyUpload
                        )
                        
                        // Schedule status (read-only, tappable)
                        AuraSettingsButton(
                            label: "Schedule",
                            sublabel: scheduleDisplayText,
                            icon: "clock"
                        ) {
                            showScheduleDetail = true
                        }
                        
                        // Logs button
                        AuraSettingsButton(
                            label: "Diagnostics",
                            sublabel: "发送日志到 iPhone",
                            icon: "doc.text"
                        ) {
                            showLogViewer = true
                        }
                        
                        // ADTS G0 Gate Test (开发调试用)
                        #if DEBUG
                        AuraSettingsButton(
                            label: "ADTS G0 验证",
                            sublabel: "验证 ADTS 录音可行性",
                            icon: "waveform.badge.magnifyingglass"
                        ) {
                            showADTSGateTest = true
                        }
                        #endif

                        // Sign Out
                        if authState.isAppleLoggedIn || authState.hasValidToken {
                            Button {
                                showSignOutConfirm = true
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("退出登录")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundColor(.red.opacity(0.85))
                                        
                                        if let user = authState.currentUser {
                                            Text(String(user.appleUserId.prefix(8)))
                                                .font(.system(size: 9))
                                                .foregroundColor(.white.opacity(0.4))
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "rectangle.portrait.and.arrow.right")
                                        .font(.system(size: 12))
                                        .foregroundColor(.red.opacity(0.6))
                                }
                                .padding(10)
                                .background(Color.white.opacity(0.03))
                                .cornerRadius(10)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(Color.red.opacity(0.15), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        AuraSettingsItem(
                            label: "Version",
                            value: appVersion
                        )
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }
        }
        .toolbar(.hidden)
        .fullScreenCover(isPresented: $showLogViewer) {
            LogViewerView()
        }
        .fullScreenCover(isPresented: $showADTSGateTest) {
            ADTSGateTestView()
        }
        .fullScreenCover(isPresented: $showScheduleDetail) {
            ScheduleDetailView()
        }
        .alert("退出登录", isPresented: $showSignOutConfirm) {
            Button("退出", role: .destructive) {
                Task {
                    await authState.signOut()
                    dismiss()
                }
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("退出后需重新登录才能同步录音。")
        }
    }
    
    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
    
    private var scheduleDisplayText: String {
        guard let schedule = RecordingSchedule.load(), schedule.enabled else {
            return "Off — Edit on iPhone"
        }
        return "\(schedule.summaryText)\nEdit on iPhone"
    }
}

// MARK: - Settings Toggle Item
struct AuraSettingsToggle: View {
    let label: String
    let sublabel: String
    @Binding var isOn: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(AuraTheme.amber.opacity(0.85))

                Text(sublabel)
                    .font(.system(size: 9))
                    .foregroundColor(.white.opacity(0.4))
                    .lineLimit(2)
            }

            Spacer()

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .tint(AuraTheme.softGreen)
        }
        .padding(10)
        .background(Color.white.opacity(0.03))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(AuraTheme.lavender.opacity(0.15), lineWidth: 1)
        )
    }
}

// MARK: - Settings Item
struct AuraSettingsItem: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(AuraTheme.amber.opacity(0.85))

            Text(value)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.white.opacity(0.03))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(AuraTheme.lavender.opacity(0.15), lineWidth: 1)
        )
    }
}

// MARK: - Settings Button
struct AuraSettingsButton: View {
    let label: String
    let sublabel: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(AuraTheme.amber.opacity(0.85))

                    Text(sublabel)
                        .font(.system(size: 9))
                        .foregroundColor(.white.opacity(0.4))
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundColor(AuraTheme.lavender.opacity(0.6))
            }
            .padding(10)
            .background(Color.white.opacity(0.03))
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(AuraTheme.lavender.opacity(0.15), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    AuraSettingsView()
        .environmentObject(WatchAuthState())
}
