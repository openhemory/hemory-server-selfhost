//
//  HeartRateOverlayView.swift
//  Hemory
//
//  心率折线图叠加视图 — 在 24h 时间轴上绘制心率曲线
//

import SwiftUI

struct HeartRateOverlayView: View {
    let samples: [HeartRateSample]
    let hourHeight: CGFloat
    let leadingOffset: CGFloat
    
    private var minBpm: Double { samples.map(\.bpm).min() ?? 0 }
    private var maxBpm: Double { samples.map(\.bpm).max() ?? 0 }
    
    var body: some View {
        if samples.count >= 2 {
            GeometryReader { geo in
                let width = geo.size.width - leadingOffset - 16
                ZStack(alignment: .topLeading) {
                    heartRatePath(width: width)
                        .stroke(Color.hemoryRed.opacity(0.6), lineWidth: 1.5)
                        .padding(.leading, leadingOffset)
                        .padding(.trailing, 16)
                    
                    // Min/Max labels
                    if let maxSample = samples.max(by: { $0.bpm < $1.bpm }) {
                        bpmLabel(sample: maxSample, width: width, isMax: true)
                    }
                    if let minSample = samples.min(by: { $0.bpm < $1.bpm }) {
                        bpmLabel(sample: minSample, width: width, isMax: false)
                    }
                }
            }
            .frame(height: 24 * hourHeight)
            .allowsHitTesting(false)
        }
    }
    
    private func heartRatePath(width: CGFloat) -> Path {
        Path { path in
            guard samples.count >= 2, maxBpm > minBpm else { return }
            let bpmRange = maxBpm - minBpm
            
            for (index, sample) in samples.enumerated() {
                let minutes = minutesFromMidnight(sample.date)
                let y = CGFloat(minutes) / 60.0 * hourHeight
                let x = CGFloat((sample.bpm - minBpm) / bpmRange) * width
                
                if index == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
        }
    }
    
    private func bpmLabel(sample: HeartRateSample, width: CGFloat, isMax: Bool) -> some View {
        let minutes = minutesFromMidnight(sample.date)
        let y = CGFloat(minutes) / 60.0 * hourHeight
        let bpmRange = maxBpm - minBpm
        let x = bpmRange > 0
            ? CGFloat((sample.bpm - minBpm) / bpmRange) * width + leadingOffset
            : leadingOffset
        
        return Text("\(Int(sample.bpm))")
            .font(.system(size: 9, weight: .medium))
            .foregroundColor(.hemoryRed.opacity(0.8))
            .offset(x: x - 8, y: y + (isMax ? -14 : 2))
    }
    
    private func minutesFromMidnight(_ date: Date) -> Int {
        let cal = Calendar.current
        return cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
    }
}
