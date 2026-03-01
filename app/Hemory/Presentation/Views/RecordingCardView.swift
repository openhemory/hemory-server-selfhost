//
//  RecordingCardView.swift
//  Hemory
//
//  实时录音卡片 — 全局置顶、紧凑单行布局、专业波形
//

import SwiftUI
import Combine

struct RecordingCardView: View {
    @ObservedObject var viewModel: iPhoneRecordingViewModel

    private var formattedTime: String {
        let total = viewModel.totalSessionElapsedSeconds
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.showInterruptionWarning {
                interruptionBanner
            }

            if viewModel.showLowBatteryWarning {
                HStack(spacing: 4) {
                    Image(systemName: "battery.25").font(.system(size: 10))
                    Text("电量低").font(.system(size: 10))
                }
                .foregroundColor(.hemoryYellow)
                .padding(.vertical, 3)
            }

            // Main row: indicator + time + waveform + buttons
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(viewModel.isPaused ? Color.hemoryYellow : Color.hemoryBlue)
                        .frame(width: 6, height: 6)
                        .modifier(PulseModifier(animate: viewModel.isRecording && !viewModel.isPaused))

                    Text(formattedTime)
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundColor(.white)

                    if viewModel.currentSegmentIndex > 0 {
                        Text("·\(viewModel.currentSegmentIndex + 1)")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.4))
                    }
                }
                .frame(minWidth: 70, alignment: .leading)

                // Waveform
                LiveWaveformView(analyzer: viewModel.spectrumAnalyzer, isPaused: viewModel.isPaused)
                    .frame(height: 32)

                // Controls
                HStack(spacing: 6) {
                    Button {
                        if viewModel.isPaused {
                            viewModel.resumeRecording()
                        } else {
                            viewModel.pauseRecording()
                        }
                    } label: {
                        Image(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 12))
                            .foregroundColor(.white)
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.12))
                            .clipShape(Circle())
                    }

                    Button {
                        viewModel.stopRecording()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 12))
                            .foregroundColor(.white)
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.15))
                            .clipShape(Circle())
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.hemoryCard.opacity(0.95))
                .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
        )
    }

    private var interruptionBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundColor(.hemoryYellow)
            Text(viewModel.interruptionMessage.isEmpty ? "音频被中断" : viewModel.interruptionMessage)
                .font(.system(size: 11))
                .foregroundColor(.hemoryYellow)
            Spacer()
            Button("恢复") { viewModel.dismissWarningAndResume() }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.hemoryBlue)
            Button("停止") { viewModel.dismissWarningAndStop() }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.5))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.hemoryYellow.opacity(0.08))
    }
}

// MARK: - Pulse Animation

struct PulseModifier: ViewModifier {
    let animate: Bool
    @State private var opacity: Double = 1.0

    func body(content: Content) -> some View {
        content
            .opacity(opacity)
            .onChange(of: animate) { _, newValue in
                if newValue {
                    withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                        opacity = 0.3
                    }
                } else {
                    withAnimation(.none) { opacity = 1.0 }
                }
            }
            .onAppear {
                if animate {
                    withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                        opacity = 0.3
                    }
                }
            }
    }
}

// MARK: - Live Waveform (单线滚动波形 — 轻量版)

struct LiveWaveformView: View {
    let analyzer: SpectrumAnalyzer
    let isPaused: Bool

    @State private var waveform: [Float] = []
    @State private var cancellable: AnyCancellable?

    var body: some View {
        Canvas { context, size in
            guard !waveform.isEmpty else { return }

            let w = size.width
            let h = size.height
            let count = waveform.count
            let step = w / CGFloat(count)
            let baseY = h
            let maxAmp = h - 2
            let alpha = isPaused ? 0.12 : 0.35

            // 填充路径
            var path = Path()
            path.move(to: CGPoint(x: 0, y: baseY))
            for i in 0..<count {
                path.addLine(to: CGPoint(x: CGFloat(i) * step,
                                         y: baseY - CGFloat(waveform[i]) * maxAmp))
            }
            path.addLine(to: CGPoint(x: CGFloat(count - 1) * step, y: baseY))
            path.closeSubpath()

            context.fill(path, with: .color(Color.hemoryBlue.opacity(alpha)))

            // 描边（同一路径去掉底边即可，但更轻量的做法是直接用稍高不透明度重绘顶部线）
            var stroke = Path()
            for i in 0..<count {
                let pt = CGPoint(x: CGFloat(i) * step,
                                 y: baseY - CGFloat(waveform[i]) * maxAmp)
                if i == 0 { stroke.move(to: pt) } else { stroke.addLine(to: pt) }
            }
            context.stroke(stroke, with: .color(Color.hemoryBlue.opacity(isPaused ? 0.2 : 0.7)),
                           lineWidth: 1)
        }
        .onAppear { startSubscription() }
        .onDisappear { cancellable?.cancel() }
    }

    private func startSubscription() {
        cancellable = analyzer.waveformSubject
            .receive(on: RunLoop.main)
            .sink { newWave in
                guard !newWave.isEmpty else { return }
                waveform = newWave
            }
    }
}

// MARK: - Live Spectrum (频谱柱状图备用)

struct LiveSpectrumView: View {
    let analyzer: SpectrumAnalyzer
    let isPaused: Bool

    @State private var bands: [Float] = Array(repeating: 0, count: 32)
    @State private var cancellable: AnyCancellable?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let count = bands.count
            let step = w / CGFloat(count)
            let barW = max(1, step - 1.5)

            Canvas { context, _ in
                for (i, val) in bands.enumerated() {
                    let barH = max(1, CGFloat(val) * h * 0.9)
                    let x = CGFloat(i) * step
                    let t = Double(val)
                    let color = Color(
                        hue: 0.55 + 0.12 * t,
                        saturation: 0.8,
                        brightness: 0.5 + 0.5 * t
                    )
                    let alpha = isPaused ? 0.15 : (0.3 + 0.7 * t)
                    let y = h - barH
                    context.fill(
                        Path(roundedRect: CGRect(x: x, y: y, width: barW, height: barH), cornerRadius: barW / 2),
                        with: .color(color.opacity(alpha))
                    )
                }
            }
        }
        .onAppear { startSubscription() }
        .onDisappear { cancellable?.cancel() }
    }

    private func startSubscription() {
        cancellable = analyzer.spectrumSubject
            .receive(on: RunLoop.main)
            .sink { newBands in
                guard !newBands.isEmpty else { return }
                bands = newBands
            }
    }
}
