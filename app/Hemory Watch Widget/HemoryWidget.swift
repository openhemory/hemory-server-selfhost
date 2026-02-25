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

// MARK: - Hemory Icon (代码绘制的气泡Logo)
struct SaturnIcon: View {
    let size: CGFloat

    var body: some View {
        HemoryLogoView(size: size, color: .white)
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

            Text("Tap to Remember")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(URL(string: "himory://record"))
    }
}

// MARK: - Inline Complication (单行文字)
struct InlineComplicationView: View {
    var body: some View {
        HStack(spacing: 4) {
            HemoryLogoView(size: 12, color: .cyan)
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
        .supportedFamilies({
            var families: [WidgetFamily] = [
                .accessoryCircular,
                .accessoryRectangular,
                .accessoryInline
            ]
            #if os(watchOS)
            families.append(.accessoryCorner)
            #endif
            return families
        }())
    }
}

// MARK: - Preview
#Preview(as: .accessoryCircular) {
    HemoryWidget()
} timeline: {
    HemoryEntry(date: Date())
}
