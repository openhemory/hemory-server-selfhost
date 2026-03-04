//
//  HealthLayerToggleView.swift
//  Hemory
//
//  健康数据图层开关 — 心率/步数/睡眠独立控制
//

import SwiftUI

struct HealthLayerToggleView: View {
    @Binding var showHeartRate: Bool
    @Binding var showStepCount: Bool
    @Binding var showSleep: Bool
    var showCalendar: Binding<Bool>? = nil
    var showSpeechDensity: Binding<Bool>? = nil
    var showSegments: Binding<Bool>? = nil
    var showAISplit: Binding<Bool>? = nil
    
    var body: some View {
        HStack(spacing: 12) {
            if let showSegments {
                toggleButton(icon: "waveform", label: "录音", color: .hemoryYellow, isOn: showSegments)
            }
            toggleButton(icon: "heart.fill", label: "心率", color: .hemoryRed, isOn: $showHeartRate)
            toggleButton(icon: "figure.walk", label: "步数", color: .green, isOn: $showStepCount)
            toggleButton(icon: "moon.fill", label: "睡眠", color: .purple, isOn: $showSleep)
            if let showCalendar {
                toggleButton(icon: "calendar", label: "日程", color: .hemoryBlue, isOn: showCalendar)
            }
            if let showSpeechDensity {
                toggleButton(icon: "text.bubble.fill", label: "语密", color: .orange, isOn: showSpeechDensity)
            }
            if let showAISplit {
                toggleButton(icon: "scissors", label: "AI分段", color: .green, isOn: showAISplit)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
    
    private func toggleButton(icon: String, label: String, color: Color, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                Text(label)
                    .font(.system(size: 11))
            }
            .foregroundColor(isOn.wrappedValue ? color : .gray.opacity(0.5))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isOn.wrappedValue ? color.opacity(0.15) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label)叠加\(isOn.wrappedValue ? "已开启" : "已关闭")")
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }
}
