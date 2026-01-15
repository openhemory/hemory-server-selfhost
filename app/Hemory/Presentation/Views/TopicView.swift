//
//  TopicView.swift
//  Hemory
//
//  话题视图 - 按话题分组的会话列表
//

import SwiftUI

struct TopicView: View {
    var safeAreaTop: CGFloat = 0
    var bottomPadding: CGFloat = 120
    @State private var topics: [Topic] = Topic.mockData
    @State private var selectedTopic: Topic?
    @State private var showTopicDetail = false
    
    var body: some View {
        ZStack {
            Color.hemoryBackground.ignoresSafeArea()
            
            VStack(spacing: 0) {
                // Header
                headerView
                
                // Topics List
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: HemorySpacing.lg) {
                        ForEach(topics) { topic in
                            TopicCard(topic: topic) {
                                selectedTopic = topic
                                showTopicDetail = true
                            }
                        }
                    }
                    .padding(.horizontal, HemorySpacing.md)
                    .padding(.bottom, bottomPadding)
                }
            }
        }
        .fullScreenCover(isPresented: $showTopicDetail) {
            if let topic = selectedTopic {
                TopicDetailView(topic: topic, onBack: { showTopicDetail = false })
            }
        }
    }
    
    // MARK: - Header
    private var headerView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Topics")
                .font(HemoryFont.title(28))
                .foregroundColor(.white)
            Text("对话主题聚类与洞察")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray500)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, HemorySpacing.md)
        .padding(.top, safeAreaTop + HemorySpacing.md)
        .padding(.bottom, HemorySpacing.md)
    }
}

// MARK: - Topic Model
struct Topic: Identifiable {
    let id: Int
    let title: String
    let description: String
    let type: TopicType
    let count: Int
    let lastUpdate: String
    let keywords: [String]
    let gradientColors: [Color]
    var progress: Int? = nil
    var deadline: String? = nil
    var topSpeakers: [TopicSpeaker]? = nil
    
    enum TopicType: String {
        case project = "project"
        case deadline = "deadline"
        case people = "people"
    }
    
    static let mockData: [Topic] = [
        Topic(
            id: 1,
            title: "Echo App V2.0 改版",
            description: "您在此项目中表现卓越，特别是在无感化导入功能上提出的创新建议。",
            type: .project,
            count: 12,
            lastUpdate: "今天 10:30",
            keywords: ["UI/UX", "导入流程", "AI总结"],
            gradientColors: [Color(hex: "2563EB"), Color(hex: "1E40AF")]
        ),
        Topic(
            id: 2,
            title: "Q4 市场营销策略",
            description: "在此话题下，您积极推动了KOL渠道的合作方案。",
            type: .deadline,
            count: 5,
            lastUpdate: "3天前",
            keywords: ["预算", "渠道", "KOL"],
            gradientColors: [Color(hex: "9333EA"), Color(hex: "6B21A8")],
            progress: 65,
            deadline: "11月30日截止"
        ),
        Topic(
            id: 3,
            title: "技术架构升级",
            description: "在架构升级的讨论中，您作为关键技术把关人。",
            type: .project,
            count: 8,
            lastUpdate: "1周前",
            keywords: ["后端", "API", "性能"],
            gradientColors: [Color(hex: "059669"), Color(hex: "065F46")]
        ),
        Topic(
            id: 4,
            title: "团队活跃度与贡献",
            description: "您是团队中不可或缺的粘合剂。",
            type: .people,
            count: 15,
            lastUpdate: "昨天",
            keywords: ["发言占比", "影响力", "贡献度"],
            gradientColors: [Color(hex: "EA580C"), Color(hex: "991B1B")],
            topSpeakers: [
                TopicSpeaker(name: "Alex", role: "PM", color: .blue),
                TopicSpeaker(name: "Sarah", role: "Design", color: .purple),
                TopicSpeaker(name: "Mike", role: "Dev", color: .green)
            ]
        )
    ]
}

// MARK: - Topic Speaker
struct TopicSpeaker: Identifiable {
    let id = UUID()
    let name: String
    let role: String
    let color: Color
}

// MARK: - Topic Card (Gradient Style)
struct TopicCard: View {
    let topic: Topic
    var onTap: () -> Void = {}
    
    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .topTrailing) {
                // Background blur circle
                Circle()
                    .fill(Color.white.opacity(0.1))
                    .frame(width: 160, height: 160)
                    .blur(radius: 60)
                    .offset(x: 40, y: -40)
                
                VStack(alignment: .leading, spacing: 12) {
                    // Last update
                    HStack(spacing: 6) {
                        Image(systemName: "clock")
                            .font(.system(size: 10))
                        Text(topic.lastUpdate)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundColor(.white.opacity(0.7))
                    
                    // Title
                    Text(topic.title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(2)
                    
                    // Description
                    Text(topic.description)
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.9))
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                    
                    Spacer(minLength: 8)
                    
                    // Stats section
                    statsSection
                    
                    Spacer(minLength: 8)
                    
                    // Keywords
                    keywordsSection
                }
                .padding(HemorySpacing.lg)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: topic.gradientColors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .cornerRadius(HemoryRadius.xl)
            .shadow(color: topic.gradientColors.first?.opacity(0.4) ?? .clear, radius: 20, y: 10)
        }
        .buttonStyle(PlainButtonStyle())
    }
    
    // MARK: - Stats Section
    @ViewBuilder
    private var statsSection: some View {
        if topic.type == .people {
            // People type - show speakers
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: -12) {
                    ForEach(topic.topSpeakers?.prefix(3) ?? []) { speaker in
                        Circle()
                            .fill(speaker.color)
                            .frame(width: 36, height: 36)
                            .overlay(
                                Text(String(speaker.name.prefix(1)))
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(.white)
                            )
                            .overlay(Circle().stroke(Color.white.opacity(0.2), lineWidth: 2))
                    }
                    
                    Text("与你互动最多的 3 人")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.8))
                        .padding(.leading, 20)
                }
                
                Text("最近一次互动：\(topic.lastUpdate)")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.7))
            }
        } else {
            // Project/Deadline type
            VStack(alignment: .leading, spacing: 12) {
                // Count
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(topic.count)")
                        .font(.system(size: 48, weight: .bold))
                        .foregroundColor(.white)
                    Text("个相关会议")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white.opacity(0.8))
                }
                
                // Progress bar (for deadline type)
                if let progress = topic.progress, let deadline = topic.deadline {
                    VStack(spacing: 8) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color.black.opacity(0.2))
                                    .frame(height: 6)
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color.white)
                                    .frame(width: geo.size.width * CGFloat(progress) / 100, height: 6)
                                    .shadow(color: .white.opacity(0.5), radius: 4)
                            }
                        }
                        .frame(height: 6)
                        
                        HStack {
                            Text("进度 \(progress)%")
                            Spacer()
                            Text(deadline)
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white.opacity(0.9))
                    }
                } else if let speakers = topic.topSpeakers, !speakers.isEmpty {
                    // Show top speakers for project type
                    HStack(spacing: -12) {
                        ForEach(speakers.prefix(3)) { speaker in
                            Circle()
                                .fill(speaker.color)
                                .frame(width: 36, height: 36)
                                .overlay(
                                    Text(String(speaker.name.prefix(1)))
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(.white)
                                )
                                .overlay(Circle().stroke(Color.white.opacity(0.2), lineWidth: 2))
                        }
                        
                        Text("核心贡献者")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.8))
                            .padding(.leading, 20)
                    }
                }
            }
        }
    }
    
    // MARK: - Keywords Section
    private var keywordsSection: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(topic.keywords, id: \.self) { keyword in
                    Text("#\(keyword)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white.opacity(0.9))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.1))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color.white.opacity(0.05), lineWidth: 1)
                        )
                        .cornerRadius(12)
                }
            }
        }
    }
}

#Preview {
    TopicView()
}
