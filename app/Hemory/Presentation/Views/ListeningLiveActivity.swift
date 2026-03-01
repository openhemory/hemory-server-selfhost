//
//  ListeningLiveActivity.swift
//  Hemory
//
//  灵动岛 Live Activity UI — 「倾听中」
//  Aura 呼吸光圈 + Hemory Logo + 柔和时长
//

import SwiftUI
import WidgetKit

struct ListeningLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ListeningAttributes.self) { context in
            // 锁屏 Banner
            LockScreenBannerView(context: context)
        } dynamicIsland: { context in
            DynamicIsland {
                // Expanded: 完整展开
                DynamicIslandExpandedRegion(.leading) {
                    IslandLogoView(isPaused: context.state.isPaused)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    IslandTimerView(
                        elapsedSeconds: context.state.elapsedSeconds,
                        segmentIndex: context.state.segmentIndex
                    )
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.isPaused ? "已暂停" : "倾听中...")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(context.state.isPaused
                            ? Color(red: 0.83, green: 0.65, blue: 0.45)
                            : .white.opacity(0.7))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    IslandWaveformView(isPaused: context.state.isPaused)
                        .frame(height: 24)
                        .padding(.horizontal, 16)
                }
            } compactLeading: {
                // Compact Leading: Hemory Aura 图标
                IslandCompactLogoView(isPaused: context.state.isPaused)
            } compactTrailing: {
                // Compact Trailing: 时长
                Text(formatTime(context.state.elapsedSeconds))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundColor(context.state.isPaused
                        ? Color(red: 0.83, green: 0.65, blue: 0.45)
                        : .white.opacity(0.8))
            } minimal: {
                // Minimal: 呼吸光圈小图标
                IslandMinimalView(isPaused: context.state.isPaused)
            }
        }
    }
}

private func formatTime(_ seconds: Int) -> String {
    let h = seconds / 3600
    let m = (seconds % 3600) / 60
    let s = seconds % 60
    if h > 0 {
        return String(format: "%d:%02d:%02d", h, m, s)
    }
    return String(format: "%d:%02d", m, s)
}

// MARK: - Lock Screen Banner

private struct LockScreenBannerView: View {
    let context: ActivityViewContext<ListeningAttributes>
    
    private let auraBlue = Color(red: 0.2, green: 0.5, blue: 1.0)
    private let deepBg = Color(red: 0.08, green: 0.08, blue: 0.16)
    
    var body: some View {
        HStack(spacing: 16) {
            // Logo with aura glow
            ZStack {
                Circle()
                    .fill(auraBlue.opacity(0.15))
                    .frame(width: 44, height: 44)
                
                HemoryLogoShape()
                    .stroke(
                        context.state.isPaused
                            ? Color(red: 0.83, green: 0.65, blue: 0.45)
                            : auraBlue,
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                    )
                    .frame(width: 28, height: 28)
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text(context.state.isPaused ? "已暂停" : "倾听中...")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.white)
                
                if context.state.segmentIndex > 0 {
                    Text("第 \(context.state.segmentIndex + 1) 段")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.5))
                }
            }
            
            Spacer()
            
            // Timer
            Text(formatTime(context.state.elapsedSeconds))
                .font(.system(size: 22, weight: .light, design: .monospaced))
                .foregroundColor(context.state.isPaused
                    ? Color(red: 0.83, green: 0.65, blue: 0.45)
                    : .white.opacity(0.9))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(deepBg)
    }
}

// MARK: - Island Components

private struct IslandLogoView: View {
    let isPaused: Bool
    
    private let auraBlue = Color(red: 0.2, green: 0.5, blue: 1.0)
    private let amber = Color(red: 0.83, green: 0.65, blue: 0.45)
    
    var body: some View {
        ZStack {
            Circle()
                .fill((isPaused ? amber : auraBlue).opacity(0.2))
                .frame(width: 36, height: 36)
            
            HemoryLogoShape()
                .stroke(
                    isPaused ? amber : auraBlue,
                    style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
                )
                .frame(width: 22, height: 22)
        }
    }
}

private struct IslandTimerView: View {
    let elapsedSeconds: Int
    let segmentIndex: Int
    
    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(formatTime(elapsedSeconds))
                .font(.system(size: 16, weight: .medium, design: .monospaced))
                .foregroundColor(.white)
            
            if segmentIndex > 0 {
                Text("段 \(segmentIndex + 1)")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.4))
            }
        }
    }
}

private struct IslandCompactLogoView: View {
    let isPaused: Bool
    
    private let auraBlue = Color(red: 0.2, green: 0.5, blue: 1.0)
    private let amber = Color(red: 0.83, green: 0.65, blue: 0.45)
    
    var body: some View {
        HemoryLogoShape()
            .stroke(
                isPaused ? amber : auraBlue,
                style: StrokeStyle(lineWidth: 1.0, lineCap: .round, lineJoin: .round)
            )
            .frame(width: 16, height: 16)
            .padding(.leading, 4)
    }
}

private struct IslandMinimalView: View {
    let isPaused: Bool
    
    private let auraBlue = Color(red: 0.2, green: 0.5, blue: 1.0)
    private let amber = Color(red: 0.83, green: 0.65, blue: 0.45)
    
    var body: some View {
        ZStack {
            // Subtle glow ring
            Circle()
                .strokeBorder(
                    (isPaused ? amber : auraBlue).opacity(0.4),
                    lineWidth: 1.5
                )
                .frame(width: 18, height: 18)
            
            // Center dot — breathing pulse
            Circle()
                .fill(isPaused ? amber : auraBlue)
                .frame(width: 6, height: 6)
        }
    }
}

// MARK: - Waveform (Expanded Bottom)

private struct IslandWaveformView: View {
    let isPaused: Bool
    
    private let auraBlue = Color(red: 0.2, green: 0.5, blue: 1.0)
    private let amber = Color(red: 0.83, green: 0.65, blue: 0.45)
    private let barCount = 20
    
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<barCount, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(
                        (isPaused ? amber : auraBlue)
                            .opacity(barOpacity(index: i))
                    )
                    .frame(width: 3, height: barHeight(index: i))
            }
        }
    }
    
    private func barHeight(index: Int) -> CGFloat {
        if isPaused {
            return 3
        }
        // Static sine-wave pattern (Live Activity can't animate freely)
        let phase = Double(index) / Double(barCount) * .pi * 2
        let height = 4 + 16 * abs(sin(phase * 1.5 + 0.5))
        return CGFloat(height)
    }
    
    private func barOpacity(index: Int) -> Double {
        if isPaused { return 0.3 }
        let center = Double(barCount) / 2.0
        let distance = abs(Double(index) - center) / center
        return 0.4 + 0.6 * (1 - distance)
    }
}
