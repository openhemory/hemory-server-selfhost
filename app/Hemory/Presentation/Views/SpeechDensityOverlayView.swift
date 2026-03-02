//
//  SpeechDensityOverlayView.swift
//  Hemory
//
//  说话密度热力图叠加视图 — 在每 5 分钟时间段绘制色块，颜色深浅表达密度
//

import SwiftUI

struct SpeechDensityOverlayView: View {
    let buckets: [SpeechDensityBucket]
    let hourHeight: CGFloat
    let leadingOffset: CGFloat
    
    private let bucketMinutes: CGFloat = 5
    
    var body: some View {
        if !buckets.isEmpty {
            ZStack(alignment: .topLeading) {
                let bucketHeight = bucketMinutes / 60.0 * hourHeight
                
                ForEach(buckets) { bucket in
                    let yOffset = CGFloat(bucket.minute) / 60.0 * hourHeight
                    let opacity = 0.08 + bucket.density * 0.42
                    
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.orange.opacity(opacity))
                        .frame(height: bucketHeight)
                        .padding(.leading, leadingOffset)
                        .padding(.trailing, HemorySpacing.md)
                        .offset(y: yOffset)
                }
            }
            .frame(height: 24 * hourHeight, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }
}
