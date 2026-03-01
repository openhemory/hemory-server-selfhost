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
        HemoryEntry(date: Date(), state: .ready, recordingStartTime: nil, baseElapsed: 0)
    }

    func getSnapshot(in context: Context, completion: @escaping (HemoryEntry) -> Void) {
        let shared = WidgetSharedState.read()
        let entry = HemoryEntry(date: Date(), state: shared.state, recordingStartTime: shared.startTime, baseElapsed: shared.elapsed)
        completion(entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HemoryEntry>) -> Void) {
        let shared = WidgetSharedState.read()
        
        if shared.state == .recording, let startTime = shared.startTime {
            // 录音中：生成未来 30 个条目（每分钟一个），让表盘时间动态更新
            var entries: [HemoryEntry] = []
            let now = Date()
            for minuteOffset in 0..<30 {
                let entryDate = Calendar.current.date(byAdding: .minute, value: minuteOffset, to: now)!
                entries.append(HemoryEntry(date: entryDate, state: .recording, recordingStartTime: startTime, baseElapsed: shared.elapsed))
            }
            let timeline = Timeline(entries: entries, policy: .after(Calendar.current.date(byAdding: .minute, value: 30, to: now)!))
            completion(timeline)
        } else {
            let entry = HemoryEntry(date: Date(), state: shared.state, recordingStartTime: nil, baseElapsed: shared.elapsed)
            let timeline = Timeline(entries: [entry], policy: .never)
            completion(timeline)
        }
    }
}

// MARK: - Timeline Entry
struct HemoryEntry: TimelineEntry {
    let date: Date
    let state: WidgetRecordingState
    let recordingStartTime: Date?
    let baseElapsed: Int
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
            CircularComplicationView(entry: entry)
        case .accessoryCorner:
            CornerComplicationView()
        case .accessoryRectangular:
            RectangularComplicationView(entry: entry)
        case .accessoryInline:
            InlineComplicationView(entry: entry)
        default:
            CircularComplicationView(entry: entry)
        }
    }
}

// MARK: - Circular Complication (表盘圆形)
struct CircularComplicationView: View {
    var entry: HemoryEntry

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()

            if entry.state == .recording {
                SaturnIcon(size: 28)
            } else if entry.state == .paused {
                Image(systemName: "pause.circle")
                    .font(.system(size: 28))
                    .foregroundStyle(.yellow)
            } else {
                SaturnIcon(size: 28)
            }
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
    var entry: HemoryEntry

    private var displayText: String {
        switch entry.state {
        case .recording:
            let elapsed: Int
            if let start = entry.recordingStartTime {
                elapsed = entry.baseElapsed + Int(entry.date.timeIntervalSince(start))
            } else {
                elapsed = entry.baseElapsed
            }
            if elapsed < 60 { return "Listening" }
            let hours = elapsed / 3600
            let minutes = (elapsed % 3600) / 60
            return String(format: "Listening %d:%02d", hours, minutes)
        case .paused:
            let hours = entry.baseElapsed / 3600
            let minutes = (entry.baseElapsed % 3600) / 60
            if entry.baseElapsed < 60 { return "Paused" }
            return String(format: "Paused %d:%02d", hours, minutes)
        case .ready:
            return "Tap to Listen"
        }
    }

    private var iconColor: Color {
        switch entry.state {
        case .recording: return .cyan
        case .paused: return .yellow
        case .ready: return .white
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            if entry.state == .recording {
                SaturnIcon(size: 28)
            } else if entry.state == .paused {
                Image(systemName: "pause.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.yellow)
            } else {
                SaturnIcon(size: 28)
            }

            Text(displayText)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(iconColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(URL(string: "himory://record"))
    }
}

// MARK: - Inline Complication (单行文字)
struct InlineComplicationView: View {
    var entry: HemoryEntry

    private var displayText: String {
        switch entry.state {
        case .recording:
            let elapsed: Int
            if let start = entry.recordingStartTime {
                elapsed = entry.baseElapsed + Int(entry.date.timeIntervalSince(start))
            } else {
                elapsed = entry.baseElapsed
            }
            if elapsed < 60 { return "Listening" }
            let hours = elapsed / 3600
            let minutes = (elapsed % 3600) / 60
            return String(format: "Listening %d:%02d", hours, minutes)
        case .paused:
            return "Paused"
        case .ready:
            return "Hi,mory!"
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            HemoryLogoView(size: 12, color: .cyan)
            Text(displayText)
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
    HemoryEntry(date: Date(), state: .ready, recordingStartTime: nil, baseElapsed: 0)
}
