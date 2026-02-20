//
//  BatteryIndicatorView.swift
//  Hemory Watch App
//
//  电池容量指示器 - 按小时刻度显示剩余可录音时长
//

import SwiftUI
import WatchKit

// MARK: - Battery Indicator View
struct BatteryIndicatorView: View {
    let screenSize: CGFloat

    @State private var batteryLevel: Float = -1  // -1 = unknown

    /// 显示的方块数（0-3），根据电量百分比
    private var filledBlocks: Int {
        guard batteryLevel >= 0 else { return 0 }
        if batteryLevel > 0.66 {
            return 3  // >66%: 3个方块
        } else if batteryLevel > 0.33 {
            return 2  // 33-66%: 2个方块
        } else if batteryLevel > 0.10 {
            return 1  // 10-33%: 1个方块
        } else {
            return 0  // <10%: 0个方块（全空）
        }
    }

    /// 颜色：>66% 绿色，33-66% 黄色，<33% 红色，unknown 时灰色
    private var blockColor: Color {
        guard batteryLevel >= 0 else {
            return Color.gray
        }
        if batteryLevel > 0.66 {
            return AuraTheme.softGreen
        } else if batteryLevel > 0.33 {
            return AuraTheme.amber
        } else {
            return Color(red: 1.0, green: 0.3, blue: 0.3)
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1)
                    .fill(index < filledBlocks ? blockColor : blockColor.opacity(0.2))
                    .frame(width: 5, height: 5)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: filledBlocks)
        .animation(.easeInOut(duration: 0.3), value: blockColor)
        .onAppear {
            WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
            batteryLevel = WKInterfaceDevice.current().batteryLevel
        }
        .onDisappear {
            WKInterfaceDevice.current().isBatteryMonitoringEnabled = false
        }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in
            batteryLevel = WKInterfaceDevice.current().batteryLevel
        }
    }
}

// MARK: - Preview
#Preview {
    ZStack {
        Color.black.edgesIgnoringSafeArea(.all)
        VStack(spacing: 20) {
            BatteryIndicatorView(screenSize: 180)
        }
    }
}
