//
//  HemoryLogoShape.swift
//  Hemory Watch Widget
//
//  Hemory Logo - 椭圆气泡 + 底部尖尾 + 眼睛 + 嘴巴
//

import SwiftUI

struct HemoryLogoShape: Shape {
    func path(in rect: CGRect) -> Path {
        let size = min(rect.width, rect.height)
        let scale = size / 512.0 // 基于512x512的设计
        let offsetX = (rect.width - size) / 2
        let offsetY = (rect.height - size) / 2
        
        var path = Path()
        
        // 辅助函数：缩放坐标
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            return CGPoint(x: x * scale + offsetX, y: y * scale + offsetY)
        }
        
        // --- 气泡主体路径 ---
        path.move(to: p(120, 150))
        
        // 上半圈
        path.addCurve(
            to: p(260, 60),
            control1: p(120, 80),
            control2: p(190, 60)
        )
        path.addCurve(
            to: p(440, 160),
            control1: p(360, 60),
            control2: p(430, 95)
        )
        
        // 右侧到下方
        path.addCurve(
            to: p(300, 360),
            control1: p(455, 260),
            control2: p(405, 340)
        )
        
        // 底部尾巴（尖点）
        path.addCurve(
            to: p(256, 410),
            control1: p(275, 365),
            control2: p(270, 395)
        )
        path.addCurve(
            to: p(210, 365),
            control1: p(248, 395),
            control2: p(238, 370)
        )
        
        // 左下回到起点
        path.addCurve(
            to: p(95, 220),
            control1: p(130, 350),
            control2: p(95, 280)
        )
        path.addCurve(
            to: p(120, 150),
            control1: p(95, 185),
            control2: p(105, 165)
        )
        
        path.closeSubpath()
        
        // --- 左眼 (竖向胶囊) ---
        let eyeWidth = 18 * scale
        let eyeHeight = 60 * scale
        let eyeRadius = 9 * scale
        
        path.addRoundedRect(
            in: CGRect(
                x: 235 * scale + offsetX,
                y: 195 * scale + offsetY,
                width: eyeWidth,
                height: eyeHeight
            ),
            cornerSize: CGSize(width: eyeRadius, height: eyeRadius)
        )
        
        // --- 右眼 (竖向胶囊) ---
        path.addRoundedRect(
            in: CGRect(
                x: 350 * scale + offsetX,
                y: 195 * scale + offsetY,
                width: eyeWidth,
                height: eyeHeight
            ),
            cornerSize: CGSize(width: eyeRadius, height: eyeRadius)
        )
        
        // --- 嘴巴 (短横线，圆角) ---
        let mouthWidth = 45 * scale
        let mouthHeight = 12 * scale
        let mouthRadius = 6 * scale
        
        path.addRoundedRect(
            in: CGRect(
                x: 290 * scale + offsetX,
                y: 265 * scale + offsetY,
                width: mouthWidth,
                height: mouthHeight
            ),
            cornerSize: CGSize(width: mouthRadius, height: mouthRadius)
        )
        
        return path
    }
}

struct HemoryLogoView: View {
    let size: CGFloat
    var color: Color = .white
    var lineWidth: CGFloat? = nil
    
    var body: some View {
        let strokeWidth = lineWidth ?? (size * 0.035)
        HemoryLogoShape()
            .stroke(color, style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }
}

// 填充版本
struct HemoryLogoFilledView: View {
    let size: CGFloat
    var color: Color = .white
    
    var body: some View {
        HemoryLogoShape()
            .fill(color, style: FillStyle(eoFill: true))
            .frame(width: size, height: size)
    }
}

#Preview {
    VStack(spacing: 20) {
        HemoryLogoView(size: 100, color: .white)
            .background(Color.black)
            .clipShape(Circle())
        
        HemoryLogoView(size: 50, color: .cyan)
            .background(Color.black)
        
        HemoryLogoView(size: 28, color: .white)
            .background(Color.black)
    }
    .padding()
}
