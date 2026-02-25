//
//  StepCountOverlayView.swift
//  Hemory
//
//  步数柱状图叠加视图 — 在每小时区间绘制水平柱状条
//

import SwiftUI

struct StepCountOverlayView: View {
    let samples: [StepCountSample]
    let hourHeight: CGFloat
    let leadingOffset: CGFloat
    
    private var maxHourlySteps: Int {
        samples.map(\.count).max() ?? 0
    }
    
    var body: some View {
        if maxHourlySteps > 0 {
            GeometryReader { geo in
                let availableWidth = geo.size.width - leadingOffset - 16
                
                ForEach(samples) { sample in
                    if sample.count > 0 {
                        let ratio = CGFloat(sample.count) / CGFloat(maxHourlySteps)
                        let barHeight = hourHeight * 0.3
                        let barWidth = ratio * availableWidth
                        let yOffset = CGFloat(sample.startHour) * hourHeight + (hourHeight - barHeight)
                        
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.green.opacity(0.4))
                            .frame(width: barWidth, height: barHeight)
                            .offset(x: leadingOffset, y: yOffset)
                    }
                }
            }
            .frame(height: 24 * hourHeight)
            .allowsHitTesting(false)
        }
    }
}
