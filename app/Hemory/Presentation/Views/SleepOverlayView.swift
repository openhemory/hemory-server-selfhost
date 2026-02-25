//
//  SleepOverlayView.swift
//  Hemory
//
//  睡眠区间色块叠加视图 — 透明红色背景块
//

import SwiftUI

struct SleepOverlayView: View {
    let samples: [SleepSample]
    let hourHeight: CGFloat
    
    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(samples) { sample in
                let startMinutes = minutesFromMidnight(sample.startDate)
                let endMinutes = minutesFromMidnight(sample.endDate)
                let yOffset = CGFloat(startMinutes) / 60.0 * hourHeight
                let height = max(CGFloat(endMinutes - startMinutes) / 60.0 * hourHeight, 2)
                
                if sample.isFallback {
                    // 小点块：无睡眠数据时的占位显示
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.hemoryRed.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        .background(Color.hemoryRed.opacity(0.03))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .frame(height: height)
                        .frame(maxWidth: .infinity)
                        .offset(y: yOffset)
                } else {
                    Rectangle()
                        .fill(Color.hemoryRed.opacity(opacityForStage(sample.stage)))
                        .frame(height: height)
                        .frame(maxWidth: .infinity)
                        .offset(y: yOffset)
                }
            }
        }
        .frame(height: 24 * hourHeight)
        .allowsHitTesting(false)
    }
    
    private func opacityForStage(_ stage: SleepStage) -> Double {
        switch stage {
        case .inBed: return 0.08
        case .asleepUnspecified: return 0.15
        case .asleepCore: return 0.15
        case .asleepDeep: return 0.25
        case .asleepREM: return 0.18
        }
    }
    
    private func minutesFromMidnight(_ date: Date) -> Int {
        let cal = Calendar.current
        return cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
    }
}
