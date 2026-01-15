//
//  WaveformView.swift
//  Hemory Watch App
//
//  实时波形可视化
//

import SwiftUI

struct WaveformView: View {
    let levels: [Float]
    var barColor: Color = .blue
    var barWidth: CGFloat = 3
    var spacing: CGFloat = 2
    var maxBars: Int = 30
    
    var body: some View {
        GeometryReader { geometry in
            HStack(alignment: .center, spacing: spacing) {
                ForEach(displayLevels.indices, id: \.self) { index in
                    RoundedRectangle(cornerRadius: barWidth / 2)
                        .fill(barColor)
                        .frame(width: barWidth, height: barHeight(for: displayLevels[index], maxHeight: geometry.size.height))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    
    private var displayLevels: [Float] {
        if levels.count <= maxBars {
            return Array(repeating: Float(0), count: maxBars - levels.count) + levels
        }
        return Array(levels.suffix(maxBars))
    }
    
    private func barHeight(for level: Float, maxHeight: CGFloat) -> CGFloat {
        let minHeight: CGFloat = 4
        let height = CGFloat(level) * maxHeight
        return max(minHeight, min(height, maxHeight))
    }
}

// MARK: - Animated Waveform

struct AnimatedWaveformView: View {
    @Binding var isRecording: Bool
    @Binding var levels: [Float]
    
    var body: some View {
        ZStack {
            if isRecording {
                WaveformView(levels: levels, barColor: .red)
                    .animation(.easeInOut(duration: 0.1), value: levels)
            } else {
                // 静态波形占位
                WaveformView(levels: Array(repeating: Float(0.1), count: 30), barColor: .gray.opacity(0.5))
            }
        }
    }
}

// MARK: - Circular Waveform (for Watch)

struct CircularWaveformView: View {
    let levels: [Float]
    var color: Color = .blue
    var lineWidth: CGFloat = 2
    
    var body: some View {
        GeometryReader { geometry in
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            let baseRadius = min(geometry.size.width, geometry.size.height) / 2 - 10
            
            Path { path in
                for (index, level) in levels.enumerated() {
                    let progress = Double(index) / Double(max(levels.count, 1))
                    let angle = progress * 2 * .pi - .pi / 2
                    let levelRadius = baseRadius * (0.5 + CGFloat(level) * 0.5)
                    
                    let point = CGPoint(
                        x: center.x + levelRadius * CGFloat(cos(angle)),
                        y: center.y + levelRadius * CGFloat(sin(angle))
                    )
                    
                    if index == 0 {
                        path.move(to: point)
                    } else {
                        path.addLine(to: point)
                    }
                }
                path.closeSubpath()
            }
            .stroke(color, lineWidth: lineWidth)
        }
    }
}

// MARK: - Preview

#Preview {
    VStack(spacing: 20) {
        WaveformView(levels: (0..<30).map { _ in Float.random(in: 0.1...1.0) })
            .frame(height: 50)
        
        CircularWaveformView(levels: (0..<60).map { _ in Float.random(in: 0.3...1.0) })
            .frame(width: 100, height: 100)
    }
    .padding()
}
