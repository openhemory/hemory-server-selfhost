//
//  TopicDetailView.swift
//  Hemory
//
//  话题详情视图 - 严格按照原型实现
//

import SwiftUI

struct TopicDetailView: View {
    let topic: Topic
    var onBack: () -> Void = {}
    var onMeetingClick: ((TopicMeeting) -> Void)? = nil
    
    @State private var meetings: [TopicMeeting] = TopicMeeting.mockData
    
    private var filteredMeetings: [TopicMeeting] {
        meetings.filter { $0.topicId == topic.id }
    }
    
    private var keyMeetingIds: [Int] {
        Array(filteredMeetings.prefix(2).map { $0.id })
    }
    
    private var keyDecisions: [String] {
        var items: [String] = []
        for meeting in filteredMeetings {
            for point in meeting.keyPoints {
                if items.count < 4 {
                    items.append(point)
                }
            }
        }
        return items.isEmpty ? ["暂无汇总，待添加决策。"] : items
    }
    
    var body: some View {
        ZStack(alignment: .top) {
            Color.hemoryBackground.ignoresSafeArea()
            
            VStack(spacing: 0) {
                // Gradient Header
                headerSection
                
                // Content - 向上偏移与header重叠
                ScrollView(showsIndicators: false) {
                    VStack(spacing: HemorySpacing.sm) {
                        if topic.type == .people {
                            contributionsSection
                        } else {
                            decisionsSection
                                .padding(.top, HemorySpacing.lg)
                            meetingsSection
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 80)
                }
                .offset(y: -12)
            }
        }
    }
    
    // MARK: - Header Section
    private var headerSection: some View {
        ZStack(alignment: .topLeading) {
            // Gradient background
            LinearGradient(
                colors: topic.gradientColors + [Color.hemoryBackground],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .top)
            
            // Carbon fiber texture overlay
            Rectangle()
                .fill(Color.white.opacity(0.03))
            
            VStack(alignment: .leading, spacing: 0) {
                // Back button row
                HStack {
                    Button(action: onBack) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.white)
                            .frame(width: 32, height: 32)
                            .background(Color.black.opacity(0.25))
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color.white.opacity(0.1), lineWidth: 1))
                    }
                    Spacer()
                }
                .padding(.top, 56)
                .padding(.bottom, 12)
                
                // Topic info
                VStack(alignment: .leading, spacing: 16) {
                    // Type badge
                    Text(topic.type.rawValue)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.2))
                        .cornerRadius(20)
                        .overlay(
                            RoundedRectangle(cornerRadius: 20)
                                .stroke(Color.white.opacity(0.3), lineWidth: 1)
                        )
                    
                    // Title
                    Text(topic.title)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(2)
                    
                    // Description
                    Text(topicSubtitle)
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.9))
                        .lineSpacing(4)
                        .lineLimit(3)
                    
                    // Stats badges (for non-people type)
                    if topic.type != .people {
                        statsBadges
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 36)
        }
        .frame(height: 300)
    }
    
    private var topicSubtitle: String {
        if topic.type == .people {
            let names = topic.topSpeakers?.map { $0.name }.joined(separator: "、") ?? "多位成员"
            return "评估 \(names) 近期的活跃表现与精彩观点，并观察与您之间的互动频率、协作默契与正向反馈。"
        }
        return topic.description
    }
    
    private var statsBadges: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                StatBadge(text: "相关会议 \(filteredMeetings.count)")
                StatBadge(text: "关键词 \(topic.keywords.count)")
                StatBadge(text: "最近更新 \(topic.lastUpdate)")
                
                ForEach(topic.keywords, id: \.self) { keyword in
                    StatBadge(text: "#\(keyword)")
                }
            }
        }
    }
}

// MARK: - Decisions Section
extension TopicDetailView {
    private var decisionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("决策 / 行动合集")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                Text("\(keyDecisions.count) 条")
                    .font(.system(size: 11))
                    .foregroundColor(.hemoryGray500)
            }
            
            VStack(spacing: 8) {
                ForEach(Array(keyDecisions.enumerated()), id: \.offset) { _, decision in
                    HStack(alignment: .top, spacing: 8) {
                        Text("#")
                            .font(.system(size: 10))
                            .foregroundColor(.hemoryBlue.opacity(0.8))
                            .padding(.top, 2)
                        Text(decision)
                            .font(.system(size: 14))
                            .foregroundColor(.hemoryGray200)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.hemoryGray800.opacity(0.5))
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.hemoryGray700.opacity(0.6), lineWidth: 1)
                    )
                }
            }
        }
        .padding(16)
        .background(Color.hemoryGray800.opacity(0.7))
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.hemoryGray700, lineWidth: 1)
        )
    }
}

// MARK: - Meetings Section
extension TopicDetailView {
    private var meetingsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 14))
                        .foregroundColor(.hemoryBlue)
                    Text("相关会议")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                }
                Spacer()
                Text("\(filteredMeetings.count) 个记录")
                    .font(.system(size: 12))
                    .foregroundColor(.hemoryGray500)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.hemoryGray800)
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.hemoryGray700, lineWidth: 1)
                    )
            }
            .padding(.top, 8)
            
            if filteredMeetings.isEmpty {
                emptyMeetingsView
            } else {
                VStack(spacing: 12) {
                    ForEach(filteredMeetings) { meeting in
                        TopicMeetingCard(
                            meeting: meeting,
                            isKeyMeeting: keyMeetingIds.contains(meeting.id)
                        ) {
                            onMeetingClick?(meeting)
                        }
                    }
                }
            }
        }
    }
    
    private var emptyMeetingsView: some View {
        VStack(spacing: 8) {
            Image(systemName: "doc.text")
                .font(.system(size: 32))
                .foregroundColor(.hemoryGray600.opacity(0.5))
            Text("暂无相关会议记录")
                .font(.system(size: 12))
                .foregroundColor(.hemoryGray500)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .stroke(style: StrokeStyle(lineWidth: 2, dash: [8]))
                .foregroundColor(.hemoryGray700)
        )
    }
}

// MARK: - Contributions Section (for People type)
extension TopicDetailView {
    private var contributionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 14))
                        .foregroundColor(.hemoryBlue)
                    Text("成员贡献")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                }
                Spacer()
                Text("\(topic.topSpeakers?.count ?? 0) 位成员")
                    .font(.system(size: 12))
                    .foregroundColor(.hemoryGray500)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.hemoryGray800)
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.hemoryGray700, lineWidth: 1)
                    )
            }
            
            ForEach(Array((topic.topSpeakers ?? []).enumerated()), id: \.offset) { index, speaker in
                ContributionCard(speaker: speaker, index: index)
            }
        }
    }
}

// MARK: - Stat Badge
struct StatBadge: View {
    let text: String
    
    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundColor(.white.opacity(0.8))
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Color.black.opacity(0.25))
            .cornerRadius(20)
            .overlay(
                RoundedRectangle(cornerRadius: 20)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
            )
    }
}

// MARK: - Contribution Card
struct ContributionCard: View {
    let speaker: TopicSpeaker
    let index: Int
    
    private var impact: String { "\(20 + index * 15)%" }
    private var highlight: String {
        "\(speaker.name) 最近的高光发言引导了团队讨论，促进了与您的互动频次提升。"
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Circle()
                    .fill(speaker.color)
                    .frame(width: 40, height: 40)
                    .overlay(
                        Text(String(speaker.name.prefix(1)))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                    )
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(speaker.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                    Text("\(speaker.role) · 互动频率 \(impact)")
                        .font(.system(size: 11))
                        .foregroundColor(.hemoryGray500)
                }
            }
            
            Text(highlight)
                .font(.system(size: 14))
                .foregroundColor(.hemoryGray200)
                .lineSpacing(4)
        }
        .padding(16)
        .background(Color.hemoryGray800.opacity(0.8))
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.hemoryGray700, lineWidth: 1)
        )
    }
}

// MARK: - Topic Meeting Card
struct TopicMeetingCard: View {
    let meeting: TopicMeeting
    var isKeyMeeting: Bool = false
    var onTap: () -> Void = {}
    
    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                // Header row
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            TypeBadgeView(type: meeting.type)
                            Text(meeting.date)
                                .font(.system(size: 12))
                                .foregroundColor(.hemoryGray500)
                        }
                        Text(meeting.title)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer()
                    Text(meeting.duration)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.hemoryGray500)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.hemoryGray800.opacity(0.6))
                        .cornerRadius(4)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(Color.hemoryGray700, lineWidth: 1)
                        )
                }
                
                // Footer row
                HStack {
                    // Speakers avatars
                    HStack(spacing: -6) {
                        ForEach(meeting.speakers.prefix(3)) { speaker in
                            Circle()
                                .fill(speaker.color)
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Text(String(speaker.name.prefix(1)))
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundColor(.white)
                                )
                                .overlay(Circle().stroke(Color.hemoryGray800, lineWidth: 1))
                        }
                    }
                    
                    Spacer()
                    
                    // Hotspots indicator
                    if meeting.hotspots > 0 {
                        HStack(spacing: 4) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 10))
                            Text("\(meeting.hotspots) 高能")
                                .font(.system(size: 10, weight: .medium))
                            
                            if isKeyMeeting {
                                Text("关键")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(.yellow)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.yellow.opacity(0.2))
                                    .cornerRadius(4)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4)
                                            .stroke(Color.yellow.opacity(0.4), lineWidth: 1)
                                    )
                            }
                        }
                        .foregroundColor(.hemoryRed)
                    }
                }
                .padding(.top, 4)
            }
            .padding(16)
            .background(Color.hemoryGray800.opacity(0.8))
            .cornerRadius(16)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.hemoryGray700, lineWidth: 1)
            )
        }
        .buttonStyle(PlainButtonStyle())
    }
}

// MARK: - Type Badge View
struct TypeBadgeView: View {
    let type: String
    
    private var badgeColor: Color {
        switch type.lowercased() {
        case "review": return .hemoryBlue
        case "brainstorm": return .hemoryPurple
        case "idea": return .hemoryYellow
        default: return .hemoryGray500
        }
    }
    
    var body: some View {
        Text(type)
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(badgeColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(badgeColor.opacity(0.15))
            .cornerRadius(4)
    }
}

// MARK: - Topic Meeting Model
struct TopicMeeting: Identifiable {
    let id: Int
    let topicId: Int
    let title: String
    let date: String
    let duration: String
    let type: String
    let speakers: [TopicSpeaker]
    let hotspots: Int
    var keyPoints: [String] = []
    
    static let mockData: [TopicMeeting] = [
        TopicMeeting(
            id: 1, topicId: 1,
            title: "产品需求评审会 - V2.0",
            date: "10:30", duration: "45:20", type: "Review",
            speakers: [
                TopicSpeaker(name: "Alex", role: "PM", color: .blue),
                TopicSpeaker(name: "Sarah", role: "Design", color: .purple),
                TopicSpeaker(name: "Lily", role: "Dev", color: .orange)
            ],
            hotspots: 4,
            keyPoints: ["确定了无感化导入方案", "使用 Dynamic Island 风格提示", "灰度发布到 10% 用户"]
        ),
        TopicMeeting(
            id: 4, topicId: 1,
            title: "硬件堆叠架构初审",
            date: "16:00", duration: "1h 05m", type: "Review",
            speakers: [
                TopicSpeaker(name: "Mike", role: "Dev", color: .green),
                TopicSpeaker(name: "Dave", role: "Dev", color: .orange)
            ],
            hotspots: 2,
            keyPoints: ["散热板面积需扩大 15%", "天线位置需避开金属中框"]
        ),
        TopicMeeting(
            id: 2, topicId: 2,
            title: "Q4 营销预算对齐",
            date: "上周五", duration: "55:00", type: "Review",
            speakers: [
                TopicSpeaker(name: "Lisa", role: "Marketing", color: .pink),
                TopicSpeaker(name: "Alex", role: "PM", color: .blue)
            ],
            hotspots: 4,
            keyPoints: ["KOL渠道预算增加20%", "社交媒体投放策略调整"]
        ),
        TopicMeeting(
            id: 3, topicId: 3,
            title: "技术架构升级讨论",
            date: "1周前", duration: "1h 12m", type: "Brainstorm",
            speakers: [
                TopicSpeaker(name: "Mike", role: "Dev", color: .green),
                TopicSpeaker(name: "Dave", role: "Dev", color: .orange)
            ],
            hotspots: 5,
            keyPoints: ["API网关升级方案", "数据库分片策略"]
        )
    ]
}

// MARK: - Color Extension for hemoryGray200
extension Color {
    static let hemoryGray200 = Color(hex: "E5E7EB")
}

#Preview {
    TopicDetailView(topic: Topic.mockData[0])
}
