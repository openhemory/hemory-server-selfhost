//
//  AuraSettingsView.swift
//  Hemory Watch App
//
//  v4.0 Settings view with new theme
//

import SwiftUI

struct AuraSettingsView: View {
    @Environment(\.dismiss) private var dismiss

    // Auto resume setting
    @AppStorage("autoResumeAfterInterruption") private var autoResume = true
    
    // Auto resume when mic becomes available
    @AppStorage("autoResumeOnMicAvailable") private var autoResumeOnMic = true
    
    // Navigation state
    @State private var showLogViewer = false
    @State private var showADTSGateTest = false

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
                            sublabel: "Continue recording after interruption",
                            isOn: $autoResume
                        )
                        
                        // Auto Resume on Mic Available Toggle
                        AuraSettingsToggle(
                            label: "Auto Resume on Mic",
                            sublabel: "Resume when mic becomes available",
                            isOn: $autoResumeOnMic
                        )

                        AuraSettingsItem(
                            label: "Quality",
                            value: "Voice Enhanced"
                        )

                        AuraSettingsItem(
                            label: "Auto Sync",
                            value: "Enabled"
                        )

                        AuraSettingsItem(
                            label: "Storage",
                            value: "Cloud + Local"
                        )
                        
                        // Logs button
                        AuraSettingsButton(
                            label: "View Logs",
                            sublabel: logsSublabel,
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

                        AuraSettingsItem(
                            label: "Version",
                            value: "4.0 (Breathing Aura)"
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
    }
    
    private var logsSublabel: String {
        let stats = LogManager.shared.getLogStats(for: Date())
        if stats.total == 0 {
            return "No logs today"
        } else if stats.errors > 0 {
            return "\(stats.total) entries, \(stats.errors) errors"
        } else {
            return "\(stats.total) entries today"
        }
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
}
