//
//  HemoryWidget.swift
//  Hemory Watch Widget
//
//  Watch Complication - "Hi,mory!" 一触即录，记忆不等人
//

import WidgetKit
import SwiftUI

// MARK: - Timeline Provider
struct HemoryTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> HemoryEntry {
        HemoryEntry(date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (HemoryEntry) -> Void) {
        let entry = HemoryEntry(date: Date())
        completion(entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HemoryEntry>) -> Void) {
        let entry = HemoryEntry(date: Date())
        // 静态内容，不需要频繁刷新
        let timeline = Timeline(entries: [entry], policy: .never)
        completion(timeline)
    }
}

// MARK: - Timeline Entry
struct HemoryEntry: TimelineEntry {
    let date: Date
}

// MARK: - Saturn Icon (土星图标)
struct SaturnIcon: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            // 星球本体（深蓝色）
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.12, green: 0.14, blue: 0.22),
                            Color(red: 0.06, green: 0.08, blue: 0.14)
                        ],
                        center: UnitPoint(x: 0.4, y: 0.35),
                        startRadius: 0,
                        endRadius: size * 0.5
                    )
                )
                .frame(width: size, height: size)

            // 底部蓝色光弧
            Circle()
                .trim(from: 0.55, to: 0.95)
                .stroke(
                    AngularGradient(
                        colors: [
                            Color.cyan.opacity(0),
                            Color.cyan.opacity(0.5),
                            Color.cyan,
                            Color.cyan.opacity(0.5),
                            Color.cyan.opacity(0)
                        ],
                        center: .center,
                        startAngle: .degrees(198),
                        endAngle: .degrees(342)
                    ),
                    style: StrokeStyle(lineWidth: size * 0.08, lineCap: .round)
                )
                .frame(width: size, height: size)
                .shadow(color: .cyan.opacity(0.5), radius: 3)
        }
        .rotationEffect(.degrees(180))  // 旋转180度，光弧在底部
    }
}

// MARK: - Complication Views
struct HemoryWidgetEntryView: View {
    var entry: HemoryTimelineProvider.Entry
    @Environment(\.widgetFamily) var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            CircularComplicationView()
        case .accessoryCorner:
            CornerComplicationView()
        case .accessoryRectangular:
            RectangularComplicationView()
        case .accessoryInline:
            InlineComplicationView()
        default:
            CircularComplicationView()
        }
    }
}

// MARK: - Circular Complication (表盘圆形)
struct CircularComplicationView: View {
    var body: some View {
        ZStack {
            AccessoryWidgetBackground()

            SaturnIcon(size: 28)
        }
        .widgetURL(URL(string: "himory://record"))
    }
}

// MARK: - Corner Complication (表盘角落)
struct CornerComplicationView: View {
    var body: some View {
        ZStack {
            SaturnIcon(size: 22)
        }
        .widgetLabel {
            Text("Hi,mory!")
                .foregroundStyle(.cyan)
        }
        .widgetURL(URL(string: "himory://record"))
    }
}

// MARK: - Rectangular Complication (矩形)
struct RectangularComplicationView: View {
    var body: some View {
        HStack(spacing: 8) {
            SaturnIcon(size: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text("Hi,mory!")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)

                Text("点击开始记录")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(URL(string: "himory://record"))
    }
}

// MARK: - Inline Complication (单行文字)
struct InlineComplicationView: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "circle.fill")
                .font(.system(size: 8))
            Text("Hi,mory!")
        }
        .foregroundStyle(.cyan)
        .widgetURL(URL(string: "himory://record"))
    }
}

// MARK: - Widget Configuration
@main
struct HemoryWidget: Widget {
    let kind: String = "HemoryWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HemoryTimelineProvider()) { entry in
            HemoryWidgetEntryView(entry: entry)
                .containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Hi,mory!")
        .description("一触即录，记忆不等人 🎙️")
        .supportedFamilies([
            .accessoryCircular,
            .accessoryCorner,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

// MARK: - Preview
#Preview(as: .accessoryCircular) {
    HemoryWidget()
} timeline: {
    HemoryEntry(date: Date())
}
