//
//  HemoryLogoShape.swift
//  HemoryLiveActivity
//
//  Hemory Logo - 椭圆气泡 + 底部尖尾 + 眼睛 + 嘴巴
//

import SwiftUI

struct HemoryLogoShape: Shape {
    func path(in rect: CGRect) -> Path {
        let size = min(rect.width, rect.height)
        let scale = size / 512.0
        let offsetX = (rect.width - size) / 2
        let offsetY = (rect.height - size) / 2
        
        var path = Path()
        
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: x * scale + offsetX, y: y * scale + offsetY)
        }
        
        path.move(to: p(120, 150))
        path.addCurve(to: p(260, 60), control1: p(120, 80), control2: p(190, 60))
        path.addCurve(to: p(440, 160), control1: p(360, 60), control2: p(430, 95))
        path.addCurve(to: p(300, 360), control1: p(455, 260), control2: p(405, 340))
        path.addCurve(to: p(256, 410), control1: p(275, 365), control2: p(270, 395))
        path.addCurve(to: p(210, 365), control1: p(248, 395), control2: p(238, 370))
        path.addCurve(to: p(95, 220), control1: p(130, 350), control2: p(95, 280))
        path.addCurve(to: p(120, 150), control1: p(95, 185), control2: p(105, 165))
        path.closeSubpath()
        
        let eyeWidth = 18 * scale
        let eyeHeight = 60 * scale
        let eyeRadius = 9 * scale
        
        path.addRoundedRect(
            in: CGRect(x: 235 * scale + offsetX, y: 195 * scale + offsetY, width: eyeWidth, height: eyeHeight),
            cornerSize: CGSize(width: eyeRadius, height: eyeRadius)
        )
        path.addRoundedRect(
            in: CGRect(x: 350 * scale + offsetX, y: 195 * scale + offsetY, width: eyeWidth, height: eyeHeight),
            cornerSize: CGSize(width: eyeRadius, height: eyeRadius)
        )
        
        let mouthWidth = 45 * scale
        let mouthHeight = 12 * scale
        let mouthRadius = 6 * scale
        path.addRoundedRect(
            in: CGRect(x: 290 * scale + offsetX, y: 265 * scale + offsetY, width: mouthWidth, height: mouthHeight),
            cornerSize: CGSize(width: mouthRadius, height: mouthRadius)
        )
        
        return path
    }
}
