//
//  ClockFaceView.swift
//  Hemory Watch App
//
//  时钟表盘视图 - 始终显示
//  设计风格与 BreathingAuraView 的月球主题一致
//
//  性能优化：
//  - 静态表盘（背景、刻度、外圈）用 drawingGroup() 光栅化缓存，不随秒针重绘
//  - DateFormatter 使用静态实例，避免每秒创建
//  - 日期/星期仅在分钟变化时更新
//

import SwiftUI

// MARK: - Cached DateFormatters
private enum ClockFormatters {
    static let weekday: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "EEEE"
        return f
    }()
    
    static let date: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f
    }()
}

// MARK: - Clock Face View
struct ClockFaceView: View {
    let screenSize: CGFloat
    var isRecording: Bool = false  // 录音时每秒刷新，否则每分钟刷新
    
    var body: some View {
        TimelineView(.periodic(from: .now, by: isRecording ? 1.0 : 60.0)) { timeline in
            ClockFaceContent(screenSize: screenSize, currentTime: timeline.date, showSeconds: isRecording)
        }
    }
}

// MARK: - Static Dial (光栅化缓存，不随时间重绘)
private struct ClockDialView: View {
    let clockSize: CGFloat
    
    var body: some View {
        ZStack {
            // 表盘背景
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.10, green: 0.12, blue: 0.18),
                            Color(red: 0.06, green: 0.08, blue: 0.14),
                            Color(red: 0.03, green: 0.04, blue: 0.08)
                        ],
                        center: UnitPoint(x: 0.4, y: 0.35),
                        startRadius: 0,
                        endRadius: clockSize * 0.5
                    )
                )
                .frame(width: clockSize, height: clockSize)
            
            // 外圈光晕
            Circle()
                .stroke(
                    AngularGradient(
                        colors: [
                            AuraTheme.lavender.opacity(0.1),
                            AuraTheme.lavender.opacity(0.3),
                            AuraTheme.lavender.opacity(0.1),
                            AuraTheme.lavender.opacity(0.3),
                            AuraTheme.lavender.opacity(0.1)
                        ],
                        center: .center
                    ),
                    lineWidth: 1.5
                )
                .frame(width: clockSize, height: clockSize)
            
            // 小时刻度
            ForEach(0..<12, id: \.self) { index in
                ClockTickMark(index: index, clockSize: clockSize, isHour: true)
            }
            
            // 分钟刻度
            ForEach(0..<60, id: \.self) { index in
                if index % 5 != 0 {
                    ClockTickMark(index: index, clockSize: clockSize, isHour: false)
                }
            }
        }
        .drawingGroup() // 光栅化为位图，避免每秒重绘 72 个图形元素
    }
}

// MARK: - Clock Face Content
struct ClockFaceContent: View {
    let screenSize: CGFloat
    let currentTime: Date
    let showSeconds: Bool  // 是否显示秒针和秒数
    
    private var calendar: Calendar { Calendar.current }
    
    private var hour: Int { calendar.component(.hour, from: currentTime) }
    private var minute: Int { calendar.component(.minute, from: currentTime) }
    private var second: Int { calendar.component(.second, from: currentTime) }
    
    private var weekday: String { ClockFormatters.weekday.string(from: currentTime) }
    private var dateString: String { ClockFormatters.date.string(from: currentTime) }
    
    var body: some View {
        let clockSize = screenSize * 0.85
        
        ZStack {
            // 静态表盘（光栅化缓存）
            ClockDialView(clockSize: clockSize)
            
            // 数字时间显示
            VStack(spacing: 2) {
                // 日期
                Text(dateString)
                    .font(.system(size: screenSize * 0.06, weight: .light))
                    .foregroundColor(AuraTheme.lavender.opacity(0.6))
                
                // 主时间
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(String(format: "%02d", hour))
                        .font(.system(size: screenSize * 0.22, weight: .thin, design: .rounded))
                        .foregroundColor(.white.opacity(0.9))
                    
                    Text(":")
                        .font(.system(size: screenSize * 0.18, weight: .thin))
                        .foregroundColor(AuraTheme.amber.opacity(0.8))
                        .opacity(showSeconds && second % 2 == 0 ? 1.0 : 0.3)
                    
                    Text(String(format: "%02d", minute))
                        .font(.system(size: screenSize * 0.22, weight: .thin, design: .rounded))
                        .foregroundColor(.white.opacity(0.9))
                }
                
                // 秒数（仅录音时显示）
                if showSeconds {
                    Text(String(format: "%02d", second))
                        .font(.system(size: screenSize * 0.08, weight: .light, design: .monospaced))
                        .foregroundColor(AuraTheme.lavender.opacity(0.5))
                }
                
                // 星期
                Text(weekday)
                    .font(.system(size: screenSize * 0.055, weight: .light))
                    .foregroundColor(AuraTheme.lavender.opacity(0.5))
            }
            .offset(y: -screenSize * 0.02)
            
            // 指针层
            ClockHandsView(
                hour: hour,
                minute: minute,
                second: second,
                clockSize: clockSize,
                showSecondHand: showSeconds
            )
            
            // 中心点
            Circle()
                .fill(AuraTheme.amber)
                .frame(width: 6, height: 6)
                .shadow(color: AuraTheme.amber.opacity(0.5), radius: 4)
        }
    }
}

// MARK: - Clock Tick Mark
struct ClockTickMark: View {
    let index: Int
    let clockSize: CGFloat
    let isHour: Bool
    
    var body: some View {
        let angle = Double(index) * (isHour ? 30 : 6) - 90
        let length: CGFloat = isHour ? clockSize * 0.08 : clockSize * 0.03
        let width: CGFloat = isHour ? 2 : 1
        let radius = clockSize / 2 - (isHour ? 8 : 6)
        
        Rectangle()
            .fill(isHour ? AuraTheme.lavender.opacity(0.6) : AuraTheme.lavender.opacity(0.2))
            .frame(width: length, height: width)
            .offset(x: radius - length / 2)
            .rotationEffect(.degrees(angle))
    }
}

// MARK: - Clock Hands View
struct ClockHandsView: View {
    let hour: Int
    let minute: Int
    let second: Int
    let clockSize: CGFloat
    var showSecondHand: Bool = true
    
    private var hourAngle: Double {
        let hourValue = Double(hour % 12)
        let minuteContribution = Double(minute) / 60.0
        return (hourValue + minuteContribution) * 30 - 90
    }
    
    private var minuteAngle: Double {
        let secondContribution = Double(second) / 60.0
        return (Double(minute) + secondContribution) * 6 - 90
    }
    
    private var secondAngle: Double {
        Double(second) * 6 - 90
    }
    
    var body: some View {
        ZStack {
            // 时针
            ClockHand(
                length: clockSize * 0.22,
                width: 4,
                color: .white.opacity(0.8),
                angle: hourAngle
            )
            
            // 分针
            ClockHand(
                length: clockSize * 0.32,
                width: 3,
                color: .white.opacity(0.7),
                angle: minuteAngle
            )
            
            // 秒针（仅录音时显示）
            if showSecondHand {
                ClockHand(
                    length: clockSize * 0.38,
                    width: 1.5,
                    color: AuraTheme.amber,
                    angle: secondAngle,
                    hasGlow: true
                )
            }
        }
    }
}

// MARK: - Clock Hand
struct ClockHand: View {
    let length: CGFloat
    let width: CGFloat
    let color: Color
    let angle: Double
    var hasGlow: Bool = false
    
    var body: some View {
        RoundedRectangle(cornerRadius: width / 2)
            .fill(color)
            .frame(width: length, height: width)
            .offset(x: length / 2 - width)
            .rotationEffect(.degrees(angle))
            .shadow(color: hasGlow ? color.opacity(0.6) : .clear, radius: hasGlow ? 4 : 0)
    }
}

// MARK: - Preview
#Preview {
    ZStack {
        Color.black.edgesIgnoringSafeArea(.all)
        ClockFaceView(screenSize: 180)
    }
}
