//
//  AISplitOverlayView.swift
//  Hemory
//
//  AI 智能分段叠加层 — 按 category 着色显示对话分段
//

import SwiftUI

struct AISplitOverlayView: View {
    let segments: [AISplitSegment]
    let hourHeight: CGFloat
    let leadingOffset: CGFloat
    var onTap: (AISplitSegment) -> Void = { _ in }
    
    private let pixelsPerMinute: CGFloat = 0.8
    
    var body: some View {
        ForEach(segments) { segment in
            aiSplitBlock(segment)
        }
    }
    
    private func categoryColor(_ category: AISplitCategory?) -> Color {
        switch category {
        case .meeting:  return Color(hex: "34D399") // 薄荷绿
        case .media:    return Color(hex: "A78BFA") // 淡紫
        case .daily:    return Color(hex: "FBBF24") // 暖黄
        case .fragment: return Color(hex: "6B7280") // 灰
        case .none:     return Color(hex: "60A5FA") // 淡蓝
        }
    }
    
    private func categoryIcon(_ category: AISplitCategory?) -> String {
        switch category {
        case .meeting:  return "person.2.fill"
        case .media:    return "play.rectangle.fill"
        case .daily:    return "cup.and.saucer.fill"
        case .fragment: return "ellipsis"
        case .none:     return "scissors"
        }
    }
    
    private func aiSplitBlock(_ segment: AISplitSegment) -> some View {
        let startTotalMinutes = CGFloat(segment.startHour * 60 + segment.startMinute)
        let endTotalMinutes = CGFloat(segment.endHour * 60 + segment.endMinute)
        let yOffset = startTotalMinutes * pixelsPerMinute
        let height = max((endTotalMinutes - startTotalMinutes) * pixelsPerMinute, 16)
        let color = categoryColor(segment.category)
        
        return Button {
            onTap(segment)
        } label: {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(color.opacity(0.4), lineWidth: 1.5)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(color.opacity(0.06))
                    )
                
                HStack(spacing: 4) {
                    Image(systemName: categoryIcon(segment.category))
                        .font(.system(size: 8))
                    Text(segment.title)
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundColor(color.opacity(0.8))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
            }
            .frame(height: height)
        }
        .buttonStyle(.plain)
        .padding(.leading, leadingOffset)
        .padding(.trailing, 16)
        .offset(y: yOffset)
    }
}

struct AISplitDetailSheet: View {
    let segment: AISplitSegment
    @Environment(\.dismiss) private var dismiss
    
    private func categoryColor(_ category: AISplitCategory?) -> Color {
        switch category {
        case .meeting:  return Color(hex: "34D399") // 薄荷绿
        case .media:    return Color(hex: "A78BFA") // 淡紫
        case .daily:    return Color(hex: "FBBF24") // 暖黄
        case .fragment: return Color(hex: "6B7280") // 灰
        case .none:     return Color(hex: "60A5FA") // 淡蓝
        }
    }
    
    private func categoryLabel(_ category: AISplitCategory?) -> String {
        switch category {
        case .meeting:  return "会议"
        case .media:    return "媒体"
        case .daily:    return "日常"
        case .fragment: return "碎片"
        case .none:     return "未知"
        }
    }
    
    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Category + Time range
                    HStack(spacing: 8) {
                        Text(categoryLabel(segment.category))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(categoryColor(segment.category))
                            .cornerRadius(4)
                        
                        Text("\(segment.startTime) — \(segment.endTime)")
                            .font(.system(size: 14, weight: .medium, design: .monospaced))
                            .foregroundColor(.primary)
                        
                        if let dur = segment.durationMinutes, dur > 0 {
                            Text("\(dur) 分钟")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.horizontal)
                    
                    Divider()
                    
                    // Summary
                    VStack(alignment: .leading, spacing: 8) {
                        Text("摘要")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.secondary)
                        Text(segment.summary)
                            .font(.system(size: 15))
                            .foregroundColor(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal)
                    
                    // Key Topics
                    if let topics = segment.keyTopics, !topics.isEmpty {
                        Divider()
                        
                        VStack(alignment: .leading, spacing: 8) {
                            Text("关键词")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.secondary)
                            
                            TagFlowLayout(spacing: 6) {
                                ForEach(topics, id: \.self) { topic in
                                    Text(topic)
                                        .font(.system(size: 13))
                                        .foregroundColor(categoryColor(segment.category))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(categoryColor(segment.category).opacity(0.12))
                                        .cornerRadius(12)
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                }
                .padding(.vertical)
            }
            .navigationTitle(segment.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Flow Layout (tag-style wrapping)
private struct TagFlowLayout: Layout {
    var spacing: CGFloat = 6
    
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(proposal: proposal, subviews: subviews)
        return result.size
    }
    
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(proposal: ProposedViewSize(width: bounds.width, height: bounds.height), subviews: subviews)
        for (index, position) in result.positions.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y), proposal: .unspecified)
        }
    }
    
    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, positions: [CGPoint]) {
        let maxWidth = proposal.width ?? .infinity
        var positions: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
        
        return (CGSize(width: maxWidth, height: y + rowHeight), positions)
    }
}
