//
//  DetailView.swift
//  Hemory
//
//  会话详情视图
//

import SwiftUI

struct DetailView: View {
    let conversation: ConversationItem
    var safeAreaTop: CGFloat = 0
    @Environment(\.dismiss) var dismiss
    @State private var isPlaying = false
    @State private var playbackProgress: Double = 0.3
    @State private var currentTime: TimeInterval = 812 // 13:32
    @State private var totalTime: TimeInterval = 2700 // 45:00
    @State private var selectedTab: DetailTab = .summary
    @State private var playbackSpeed: Double = 1.0
    @State private var showAskAI = false
    
    enum DetailTab: String, CaseIterable {
        case summary = "摘要"
        case transcript = "原文"
        case highlights = "亮点"
    }
    
    var body: some View {
        GeometryReader { geometry in
            let safeTop = geometry.safeAreaInsets.top
            let safeBottom = geometry.safeAreaInsets.bottom
            let screenHeight = geometry.size.height
            
            ZStack {
                VStack(spacing: 0) {
                    headerView(safeTop: safeTop)
                    audioPlayerView(geometry: geometry)
                    tabSelector
                    tabContent(safeBottom: safeBottom + 80) // Extra space for FAB
                }
                .background(Color.hemoryBackground)
                
                // Ask AI FAB
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            showAskAI = true
                        } label: {
                            Image(systemName: "sparkles")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 52, height: 52)
                                .background(LinearGradient.hemoryPrimaryGradient)
                                .clipShape(Circle())
                                .shadow(color: .hemoryPurple.opacity(0.4), radius: 12, y: 4)
                        }
                    }
                    .padding(.horizontal, HemorySpacing.lg)
                    .padding(.bottom, safeBottom + HemorySpacing.lg)
                }
                
                // Ask AI Modal
                if showAskAI {
                    AskAIModal(isPresented: $showAskAI, screenHeight: screenHeight)
                }
            }
            .ignoresSafeArea()
        }
    }
    
    // MARK: - Header
    private func headerView(safeTop: CGFloat) -> some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
            }
            Spacer()
            VStack(spacing: 4) {
                Text(conversation.title)
                    .font(HemoryFont.headline())
                    .foregroundColor(.white)
                Text("\(conversation.time) · \(conversation.duration)")
                    .font(HemoryFont.caption())
                    .foregroundColor(.hemoryGray500)
            }
            Spacer()
            Menu {
                Button { /* TODO: Share */ } label: {
                    Label("分享", systemImage: "square.and.arrow.up")
                }
                Button { /* TODO: Export */ } label: {
                    Label("导出文字", systemImage: "doc.text")
                }
                Button { /* TODO: Delete */ } label: {
                    Label("删除", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.top, safeTop + HemorySpacing.sm)
        .padding(.bottom, HemorySpacing.sm)
    }
    
    // MARK: - Audio Player
    private func audioPlayerView(geometry: GeometryProxy) -> some View {
        CardView {
            VStack(spacing: 12) {
                // Waveform - 自适应宽度
                GeometryReader { waveGeo in
                    let barCount = Int(waveGeo.size.width / 6)
                    HStack(spacing: 2) {
                        ForEach(0..<barCount, id: \.self) { i in
                            let progress = Double(i) / Double(barCount)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(progress < playbackProgress ? Color.hemoryBlue : Color.hemoryGray700)
                                .frame(width: 4, height: CGFloat.random(in: 15...45))
                        }
                    }
                }
                .frame(height: 50)
                
                // Progress bar with drag
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.hemoryGray700)
                            .frame(height: 4)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.hemoryBlue)
                            .frame(width: geo.size.width * playbackProgress, height: 4)
                        
                        // Drag handle
                        Circle()
                            .fill(Color.white)
                            .frame(width: 12, height: 12)
                            .offset(x: geo.size.width * playbackProgress - 6)
                    }
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let newProgress = max(0, min(1, value.location.x / geo.size.width))
                                playbackProgress = newProgress
                                currentTime = totalTime * newProgress
                            }
                    )
                }
                .frame(height: 12)
                
                // Time labels
                HStack {
                    Text(formatTime(currentTime))
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                    Spacer()
                    Text(formatTime(totalTime))
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                }
                
                // Controls
                HStack(spacing: 24) {
                    // Speed button
                    Button {
                        playbackSpeed = playbackSpeed == 1.0 ? 1.5 : (playbackSpeed == 1.5 ? 2.0 : 1.0)
                    } label: {
                        Text("\(playbackSpeed, specifier: "%.1f")x")
                            .font(HemoryFont.small())
                            .foregroundColor(.hemoryGray400)
                            .frame(width: 40, height: 32)
                            .background(Color.hemoryGray800)
                            .cornerRadius(HemoryRadius.sm)
                    }
                    
                    Spacer()
                    
                    Button {
                        currentTime = max(0, currentTime - 15)
                        playbackProgress = currentTime / totalTime
                    } label: {
                        Image(systemName: "gobackward.15")
                            .font(.system(size: 20))
                            .foregroundColor(.hemoryGray400)
                    }
                    
                    Button {
                        isPlaying.toggle()
                    } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 24))
                            .foregroundColor(.white)
                            .frame(width: 56, height: 56)
                            .background(Color.hemoryBlue)
                            .clipShape(Circle())
                    }
                    
                    Button {
                        currentTime = min(totalTime, currentTime + 15)
                        playbackProgress = currentTime / totalTime
                    } label: {
                        Image(systemName: "goforward.15")
                            .font(.system(size: 20))
                            .foregroundColor(.hemoryGray400)
                    }
                    
                    Spacer()
                    
                    // Bookmark button
                    Button { /* TODO: Bookmark */ } label: {
                        Image(systemName: "bookmark")
                            .font(.system(size: 18))
                            .foregroundColor(.hemoryGray400)
                            .frame(width: 40, height: 32)
                    }
                }
            }
        }
        .padding(.horizontal, HemorySpacing.md)
    }
    
    // MARK: - Format Time
    private func formatTime(_ time: TimeInterval) -> String {
        let minutes = Int(time) / 60
        let seconds = Int(time) % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
    
    // MARK: - Tab Selector
    private var tabSelector: some View {
        HStack(spacing: 0) {
            ForEach(DetailTab.allCases, id: \.self) { tab in
                Button {
                    withAnimation { selectedTab = tab }
                } label: {
                    Text(tab.rawValue)
                        .font(HemoryFont.caption())
                        .foregroundColor(selectedTab == tab ? .white : .hemoryGray500)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(selectedTab == tab ? Color.hemoryGray800 : Color.clear)
                        .cornerRadius(HemoryRadius.sm)
                }
            }
        }
        .padding(4)
        .background(Color.hemoryCard)
        .cornerRadius(HemoryRadius.md)
        .padding(.horizontal, HemorySpacing.md)
        .padding(.vertical, HemorySpacing.md)
    }
    
    // MARK: - Tab Content
    @ViewBuilder
    private func tabContent(safeBottom: CGFloat) -> some View {
        ScrollView(showsIndicators: false) {
            switch selectedTab {
            case .summary:
                summaryContent
            case .transcript:
                transcriptContent
            case .highlights:
                highlightsContent
            }
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.bottom, safeBottom + HemorySpacing.md)
        .frame(maxHeight: .infinity)
    }
    
    // MARK: - Summary Content
    private var summaryContent: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.md) {
            // AI Summary
            CardView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "sparkles").foregroundColor(.hemoryPurple)
                        Text("AI 摘要").font(HemoryFont.caption()).foregroundColor(.hemoryPurple)
                        Spacer()
                        Button { /* TODO: Regenerate */ } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 14))
                                .foregroundColor(.hemoryGray500)
                        }
                    }
                    Text(conversation.summary)
                        .font(HemoryFont.body())
                        .foregroundColor(.hemoryGray400)
                        .lineSpacing(6)
                    
                    // Key points
                    VStack(alignment: .leading, spacing: 8) {
                        Text("关键要点").font(HemoryFont.small()).foregroundColor(.hemoryGray500)
                        ForEach(["确定了V2.0核心功能优先级", "导入流程需要优化", "下周一前完成设计稿"], id: \.self) { point in
                            HStack(alignment: .top, spacing: 8) {
                                Circle().fill(Color.hemoryBlue).frame(width: 6, height: 6).padding(.top, 6)
                                Text(point).font(HemoryFont.body()).foregroundColor(.hemoryGray400)
                            }
                        }
                    }
                    .padding(.top, 8)
                }
            }
            
            // Participants
            CardView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("参与者").font(HemoryFont.caption()).foregroundColor(.hemoryGray500)
                        Spacer()
                        Text("\(conversation.participants.count) 人")
                            .font(HemoryFont.small())
                            .foregroundColor(.hemoryGray600)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16) {
                            ForEach(conversation.participants, id: \.self) { name in
                                VStack(spacing: 6) {
                                    AvatarView(name: name, size: 44)
                                    Text(name).font(HemoryFont.small()).foregroundColor(.hemoryGray400)
                                    Text("发言 \(Int.random(in: 5...20)) 次")
                                        .font(HemoryFont.small())
                                        .foregroundColor(.hemoryGray600)
                                }
                            }
                        }
                    }
                }
            }
            
            // Action Items
            CardView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "checklist").foregroundColor(.hemoryBlue)
                        Text("待办事项").font(HemoryFont.caption()).foregroundColor(.hemoryBlue)
                        Spacer()
                        Text("3 项").font(HemoryFont.small()).foregroundColor(.hemoryGray600)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        ActionItemRow(text: "完成设计稿修改", assignee: "Sarah", isCompleted: false)
                        ActionItemRow(text: "准备技术方案文档", assignee: "Mike", isCompleted: false)
                        ActionItemRow(text: "安排下次评审会议", assignee: "Lisa", isCompleted: true)
                    }
                }
            }
            
            // Topics
            CardView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("讨论话题").font(HemoryFont.caption()).foregroundColor(.hemoryGray500)
                    FlowLayout(spacing: 8) {
                        ForEach(["产品设计", "技术方案", "用户体验", "性能优化", "项目排期"], id: \.self) { topic in
                            Text(topic)
                                .font(HemoryFont.small())
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.hemoryGray800)
                                .cornerRadius(HemoryRadius.full)
                        }
                    }
                }
            }
        }
    }
    
    // MARK: - Transcript Content
    private var transcriptContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Search bar
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.hemoryGray500)
                TextField("搜索内容...", text: .constant(""))
                    .font(HemoryFont.body())
                    .foregroundColor(.white)
            }
            .padding(12)
            .background(Color.hemoryCard)
            .cornerRadius(HemoryRadius.md)
            .padding(.bottom, HemorySpacing.md)
            
            // Transcript lines
            ForEach(transcriptData) { line in
                TranscriptLine(
                    speaker: line.speaker,
                    time: line.time,
                    text: line.text,
                    onTimeTap: {
                        // Jump to time
                        currentTime = line.timeSeconds
                        playbackProgress = currentTime / totalTime
                    }
                )
            }
        }
    }
    
    // Mock transcript data
    private var transcriptData: [TranscriptData] {
        [
            TranscriptData(speaker: "Alex", time: "00:32", timeSeconds: 32, text: "好的，我们开始今天的会议。主要讨论V2.0版本的核心功能。"),
            TranscriptData(speaker: "Sarah", time: "01:15", timeSeconds: 75, text: "我先介绍一下设计方案的更新，主要是导入流程的优化。我们收到了很多用户反馈，说现在的导入流程太复杂了。"),
            TranscriptData(speaker: "Mike", time: "03:42", timeSeconds: 222, text: "技术上我们需要考虑性能问题，特别是大文件的处理。我建议采用分块上传的方案。"),
            TranscriptData(speaker: "Lisa", time: "05:20", timeSeconds: 320, text: "用户反馈显示这个功能的需求很高，我们需要尽快上线。"),
            TranscriptData(speaker: "Alex", time: "08:15", timeSeconds: 495, text: "那我们确定一下优先级，先做导入流程优化，然后是性能提升。"),
            TranscriptData(speaker: "Sarah", time: "12:35", timeSeconds: 755, text: "好的，我下周一前完成设计稿的修改。"),
            TranscriptData(speaker: "Mike", time: "15:20", timeSeconds: 920, text: "我会准备技术方案文档，预计周三前完成。"),
            TranscriptData(speaker: "Lisa", time: "18:00", timeSeconds: 1080, text: "我来安排下次评审会议，大家看周四下午怎么样？")
        ]
    }
    
    // MARK: - Highlights Content
    private var highlightsContent: some View {
        VStack(alignment: .leading, spacing: HemorySpacing.md) {
            // Filter tabs
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    HighlightFilterChip(title: "全部", count: 6, isSelected: true)
                    HighlightFilterChip(title: "决策", count: 2, isSelected: false)
                    HighlightFilterChip(title: "行动项", count: 3, isSelected: false)
                    HighlightFilterChip(title: "洞察", count: 1, isSelected: false)
                }
            }
            .padding(.bottom, 4)
            
            HighlightCard(type: .decision, time: "05:20", text: "确定优先级：先做导入流程优化，再做性能提升") {
                currentTime = 320
                playbackProgress = currentTime / totalTime
            }
            HighlightCard(type: .action, time: "12:35", text: "Sarah 负责下周一前完成设计稿修改") {
                currentTime = 755
                playbackProgress = currentTime / totalTime
            }
            HighlightCard(type: .action, time: "15:20", text: "Mike 准备技术方案文档，周三前完成") {
                currentTime = 920
                playbackProgress = currentTime / totalTime
            }
            HighlightCard(type: .action, time: "18:00", text: "Lisa 安排下次评审会议（周四下午）") {
                currentTime = 1080
                playbackProgress = currentTime / totalTime
            }
            HighlightCard(type: .decision, time: "23:10", text: "确定采用分块上传方案处理大文件") {
                currentTime = 1390
                playbackProgress = currentTime / totalTime
            }
            HighlightCard(type: .insight, time: "35:42", text: "用户对导入速度的期望是 5 秒内完成") {
                currentTime = 2142
                playbackProgress = currentTime / totalTime
            }
        }
    }
}

// MARK: - Transcript Data Model
struct TranscriptData: Identifiable {
    let id = UUID()
    let speaker: String
    let time: String
    let timeSeconds: TimeInterval
    let text: String
}

// MARK: - Action Item Row
struct ActionItemRow: View {
    let text: String
    let assignee: String
    var isCompleted: Bool = false
    @State private var completed: Bool
    
    init(text: String, assignee: String, isCompleted: Bool = false) {
        self.text = text
        self.assignee = assignee
        self.isCompleted = isCompleted
        self._completed = State(initialValue: isCompleted)
    }
    
    var body: some View {
        HStack {
            Button {
                completed.toggle()
            } label: {
                Image(systemName: completed ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundColor(completed ? .hemoryGreen : .hemoryGray600)
            }
            Text(text)
                .font(HemoryFont.body())
                .foregroundColor(completed ? .hemoryGray600 : .white)
                .strikethrough(completed)
            Spacer()
            Text("@\(assignee)")
                .font(HemoryFont.small())
                .foregroundColor(.hemoryBlue)
        }
    }
}

// MARK: - Transcript Line
struct TranscriptLine: View {
    let speaker: String
    let time: String
    let text: String
    var onTimeTap: () -> Void = {}
    
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AvatarView(name: speaker, size: 32)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(speaker).font(HemoryFont.caption()).foregroundColor(.white)
                    Button(action: onTimeTap) {
                        Text(time)
                            .font(HemoryFont.small())
                            .foregroundColor(.hemoryBlue)
                    }
                }
                Text(text)
                    .font(HemoryFont.body())
                    .foregroundColor(.hemoryGray400)
                    .lineSpacing(4)
            }
        }
        .padding(.vertical, 10)
    }
}

// MARK: - Highlight Filter Chip
struct HighlightFilterChip: View {
    let title: String
    let count: Int
    let isSelected: Bool
    
    var body: some View {
        HStack(spacing: 4) {
            Text(title)
            Text("\(count)")
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(isSelected ? Color.white.opacity(0.2) : Color.hemoryGray700)
                .cornerRadius(HemoryRadius.full)
        }
        .font(HemoryFont.small())
        .foregroundColor(isSelected ? .white : .hemoryGray500)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isSelected ? Color.hemoryBlue : Color.hemoryCard)
        .cornerRadius(HemoryRadius.full)
    }
}

// MARK: - Highlight Card
struct HighlightCard: View {
    enum HighlightType { case decision, action, insight }
    let type: HighlightType
    let time: String
    let text: String
    var onTimeTap: () -> Void = {}
    
    var body: some View {
        CardView {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: iconName)
                    .foregroundColor(iconColor)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(typeName).font(HemoryFont.small()).foregroundColor(iconColor)
                        Spacer()
                        Button(action: onTimeTap) {
                            HStack(spacing: 4) {
                                Image(systemName: "play.fill").font(.system(size: 8))
                                Text(time)
                            }
                            .font(HemoryFont.small())
                            .foregroundColor(.hemoryBlue)
                        }
                    }
                    Text(text)
                        .font(HemoryFont.body())
                        .foregroundColor(.white)
                }
            }
        }
    }
    
    private var iconName: String {
        switch type {
        case .decision: return "checkmark.seal.fill"
        case .action: return "flag.fill"
        case .insight: return "lightbulb.fill"
        }
    }
    
    private var iconColor: Color {
        switch type {
        case .decision: return .hemoryGreen
        case .action: return .hemoryBlue
        case .insight: return .hemoryYellow
        }
    }
    
    private var typeName: String {
        switch type {
        case .decision: return "决策"
        case .action: return "行动项"
        case .insight: return "洞察"
        }
    }
}

#Preview {
    DetailView(conversation: ConversationItem.mockData[0])
}
