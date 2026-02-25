//
//  ScheduleStopOverlayView.swift
//  Hemory Watch App
//
//  调度停止倒计时覆盖层 — 10 秒倒计时 + 继续/停止按钮
//

import SwiftUI
import WatchKit

struct ScheduleStopOverlayView: View {
    @EnvironmentObject var viewModel: RecordingViewModel
    
    @State private var remainingSeconds: Int = 10
    @State private var timer: Timer?
    
    var body: some View {
        ZStack {
            // 半透明背景
            Color.black.opacity(0.85)
                .edgesIgnoringSafeArea(.all)
            
            VStack(spacing: 16) {
                // 倒计时环形进度
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.15), lineWidth: 4)
                        .frame(width: 60, height: 60)
                    
                    Circle()
                        .trim(from: 0, to: CGFloat(remainingSeconds) / 10.0)
                        .stroke(AuraTheme.amber, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .frame(width: 60, height: 60)
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 1), value: remainingSeconds)
                    
                    Text("\(remainingSeconds)")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                }
                
                Text("Time's up — stopping soon")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white.opacity(0.8))
                
                // 大按钮：继续录音
                Button {
                    continueRecording()
                } label: {
                    Text("Keep Going")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(AuraTheme.softGreen)
                        .cornerRadius(12)
                }
                .buttonStyle(.plain)
                
                // 小按钮：停止
                Button {
                    stopNow()
                } label: {
                    Text("That's a wrap")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
        }
        .onAppear { startCountdown() }
        .onDisappear { cancelCountdown() }
    }
    
    private func startCountdown() {
        remainingSeconds = 10
        WKInterfaceDevice.current().play(.notification)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            if remainingSeconds > 0 {
                remainingSeconds -= 1
                let haptic: WKHapticType = remainingSeconds <= 0 ? .stop
                    : remainingSeconds <= 3 ? .directionDown
                    : .directionUp
                WKInterfaceDevice.current().play(haptic)
            }
            if remainingSeconds == 0 {
                stopNow()
            }
        }
    }
    
    private func cancelCountdown() {
        timer?.invalidate()
        timer = nil
    }
    
    private func continueRecording() {
        cancelCountdown()
        viewModel.showScheduleStopOverlay = false
    }
    
    private func stopNow() {
        cancelCountdown()
        viewModel.showScheduleStopOverlay = false
        viewModel.stopRecording()
    }
}
