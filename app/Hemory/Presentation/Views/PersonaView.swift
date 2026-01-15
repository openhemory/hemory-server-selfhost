//
//  PersonaView.swift
//  Hemory
//
//  人物视图 - 关系图谱
//

import SwiftUI

struct PersonaView: View {
    var safeAreaTop: CGFloat = 0
    var screenHeight: CGFloat = 800
    var bottomPadding: CGFloat = 120
    @State private var personas: [Persona] = Persona.mockData
    @State private var selectedPersona: Persona?
    @State private var showVoiceModal = false
    
    // 计算轨道视图高度 (屏幕高度的 45%)
    private var orbitViewHeight: CGFloat {
        min(screenHeight * 0.45, 450)
    }
    
    var body: some View {
        VStack(spacing: 0) {
            headerView
            
            ScrollView(showsIndicators: false) {
                VStack(spacing: HemorySpacing.lg) {
                    myVoiceprintCard
                    personaOrbitView
                }
                .padding(.horizontal, HemorySpacing.md)
                .padding(.bottom, bottomPadding)
            }
        }
        .background(Color.hemoryBackground)
        .sheet(item: $selectedPersona) { persona in
            PersonaDetailSheet(persona: persona)
        }
        .sheet(isPresented: $showVoiceModal) {
            VoiceRecordingModal(isPresented: $showVoiceModal)
        }
    }
    
    // MARK: - Header
    private var headerView: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Persona")
                    .font(HemoryFont.title(28))
                    .foregroundColor(.white)
                Text("我的关系图谱")
                    .font(HemoryFont.caption())
                    .foregroundColor(.hemoryGray500)
            }
            Spacer()
            GlassButton(icon: "plus") {
                // TODO: Add persona
            }
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.top, safeAreaTop + HemorySpacing.md)
        .padding(.bottom, HemorySpacing.md)
    }
    
    // MARK: - My Voiceprint Card
    private var myVoiceprintCard: some View {
        CardView {
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    Text("我的声纹 ID")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                    HStack(spacing: 8) {
                        Image(systemName: "touchid")
                            .foregroundColor(.hemoryBlue)
                        Text("USER_8829_XP")
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .foregroundColor(.hemoryBlue)
                    }
                }
                Spacer()
                Button { showVoiceModal = true } label: {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 18))
                        .foregroundColor(.hemoryBlue)
                        .frame(width: 48, height: 48)
                        .background(Color.hemoryGray800)
                        .clipShape(Circle())
                }
            }
        }
    }
    
    // MARK: - Persona Orbit View
    private var personaOrbitView: some View {
        let baseRadius = orbitViewHeight * 0.18
        let radiusStep = orbitViewHeight * 0.14
        
        return ZStack {
            // Orbit rings - 使用相对尺寸
            ForEach([1, 2, 3], id: \.self) { level in
                let radius = baseRadius + radiusStep * CGFloat(level - 1)
                Circle()
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
                    .frame(width: radius * 2, height: radius * 2)
            }
            
            // Center (Me)
            AvatarView(name: "我", color: .hemoryBlue, size: orbitViewHeight * 0.12)
                .overlay(Circle().stroke(Color.hemoryBlue.opacity(0.3), lineWidth: 2))
            
            // Persona nodes
            ForEach(Array(personas.enumerated()), id: \.element.id) { index, persona in
                let angle = Double(index) * (2 * .pi / Double(min(personas.count, 8)))
                let level = index < 4 ? 1 : (index < 8 ? 2 : 3)
                let radius = baseRadius + radiusStep * CGFloat(level - 1)
                let nodeSize = orbitViewHeight * (index < 4 ? 0.13 : 0.10)
                
                PersonaNode(persona: persona, size: nodeSize)
                    .offset(
                        x: cos(angle - .pi/2) * radius,
                        y: sin(angle - .pi/2) * radius
                    )
                    .onTapGesture { selectedPersona = persona }
            }
        }
        .frame(height: orbitViewHeight)
    }
}

// MARK: - Persona Model
struct Persona: Identifiable {
    let id = UUID()
    let name: String
    let role: String
    let color: Color
    let meetings: Int
    let closeness: Int
    let topics: [String]
    var conversations: [PersonaConversation] = []
    
    struct PersonaConversation: Identifiable {
        let id = UUID()
        let title: String
        let time: Date
        let project: String?
    }
    
    static let mockData: [Persona] = [
        Persona(name: "Sarah", role: "设计师", color: .pink, meetings: 24, closeness: 85, topics: ["UI设计", "用户体验"], conversations: [
            PersonaConversation(title: "设计评审会", time: Date().addingTimeInterval(-86400), project: "Hemory"),
            PersonaConversation(title: "配色方案讨论", time: Date().addingTimeInterval(-172800), project: nil)
        ]),
        Persona(name: "Mike", role: "工程师", color: .green, meetings: 18, closeness: 72, topics: ["技术架构", "性能优化"], conversations: [
            PersonaConversation(title: "技术方案评审", time: Date().addingTimeInterval(-86400), project: "Backend")
        ]),
        Persona(name: "Lisa", role: "产品经理", color: .orange, meetings: 15, closeness: 68, topics: ["需求分析", "项目管理"], conversations: []),
        Persona(name: "Tom", role: "运营", color: .purple, meetings: 12, closeness: 55, topics: ["数据分析", "用户增长"], conversations: []),
        Persona(name: "Amy", role: "市场", color: .cyan, meetings: 8, closeness: 42, topics: ["品牌推广"], conversations: []),
        Persona(name: "Jack", role: "客户", color: .yellow, meetings: 5, closeness: 30, topics: ["需求对接"], conversations: [])
    ]
}

// MARK: - Persona Node
struct PersonaNode: View {
    let persona: Persona
    var size: CGFloat = 50
    
    var body: some View {
        VStack(spacing: 4) {
            AvatarView(name: persona.name, color: persona.color, size: size)
            if size > 50 {
                Text(persona.name)
                    .font(HemoryFont.small())
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.6))
                    .cornerRadius(HemoryRadius.sm)
            }
        }
    }
}

// MARK: - Persona Detail Sheet
struct PersonaDetailSheet: View {
    let persona: Persona
    @Environment(\.dismiss) var dismiss
    
    var body: some View {
        VStack(spacing: HemorySpacing.lg) {
            // Header
            HStack {
                AvatarView(name: persona.name, color: persona.color, size: 50)
                VStack(alignment: .leading, spacing: 4) {
                    Text(persona.name).font(HemoryFont.headline()).foregroundColor(.white)
                    Text(persona.role).font(HemoryFont.caption()).foregroundColor(.hemoryGray500)
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text("亲密度").font(HemoryFont.small()).foregroundColor(.hemoryGray500)
                    Text("\(persona.closeness)%").font(HemoryFont.headline()).foregroundColor(.white)
                }
            }
            
            // Closeness bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(Color.hemoryGray800).frame(height: 8)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(LinearGradient.hemoryPrimaryGradient)
                        .frame(width: geo.size.width * CGFloat(persona.closeness) / 100, height: 8)
                }
            }
            .frame(height: 8)
            
            // Topics
            VStack(alignment: .leading, spacing: 8) {
                Text("共同话题").font(HemoryFont.caption()).foregroundColor(.hemoryGray400)
                FlowLayout(spacing: 8) {
                    ForEach(persona.topics, id: \.self) { topic in
                        Text(topic)
                            .font(HemoryFont.small())
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.hemoryGray800)
                            .cornerRadius(HemoryRadius.full)
                    }
                }
            }
            
            // Conversations
            if !persona.conversations.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("共同参与的会话").font(HemoryFont.caption()).foregroundColor(.hemoryGray400)
                    ForEach(persona.conversations) { conv in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(conv.title)
                                    .font(HemoryFont.body())
                                    .foregroundColor(.white)
                                HStack(spacing: 8) {
                                    Text(conv.time, style: .date)
                                        .font(HemoryFont.small())
                                        .foregroundColor(.hemoryGray500)
                                    if let project = conv.project {
                                        Text(project)
                                            .font(HemoryFont.small())
                                            .foregroundColor(.hemoryBlue)
                                    }
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12))
                                .foregroundColor(.hemoryGray600)
                        }
                        .padding(HemorySpacing.sm)
                        .background(Color.hemoryGray800.opacity(0.5))
                        .cornerRadius(HemoryRadius.md)
                    }
                }
            }
            
            Spacer()
            
            // Actions
            VStack(spacing: 12) {
                PrimaryButton(title: "分析此会话人", icon: "sparkles") {
                    // TODO: Analyze persona
                }
                Button {
                    // TODO: Ask AI
                } label: {
                    Text("向 AI 追问更多")
                        .font(HemoryFont.body())
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Color.hemoryGray800)
                        .cornerRadius(HemoryRadius.md)
                }
            }
        }
        .padding(HemorySpacing.lg)
        .background(Color.hemoryCard)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Flow Layout
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = FlowResult(in: proposal.width ?? 0, subviews: subviews, spacing: spacing)
        return result.size
    }
    
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = FlowResult(in: bounds.width, subviews: subviews, spacing: spacing)
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + result.positions[index].x, y: bounds.minY + result.positions[index].y), proposal: .unspecified)
        }
    }
    
    struct FlowResult {
        var size: CGSize = .zero
        var positions: [CGPoint] = []
        
        init(in width: CGFloat, subviews: Subviews, spacing: CGFloat) {
            var x: CGFloat = 0
            var y: CGFloat = 0
            var rowHeight: CGFloat = 0
            
            for subview in subviews {
                let size = subview.sizeThatFits(.unspecified)
                if x + size.width > width && x > 0 {
                    x = 0
                    y += rowHeight + spacing
                    rowHeight = 0
                }
                positions.append(CGPoint(x: x, y: y))
                rowHeight = max(rowHeight, size.height)
                x += size.width + spacing
            }
            self.size = CGSize(width: width, height: y + rowHeight)
        }
    }
}

// MARK: - Voice Recording Modal
struct VoiceRecordingModal: View {
    @Binding var isPresented: Bool
    @State private var isRecording = false
    @State private var hasRecorded = false
    
    var body: some View {
        VStack(spacing: HemorySpacing.lg) {
            HStack {
                VStack(alignment: .leading) {
                    Text("声纹录制").font(HemoryFont.small()).foregroundColor(.hemoryBlue)
                    Text("请朗读下方示例").font(HemoryFont.headline()).foregroundColor(.white)
                }
                Spacer()
                Button { isPresented = false } label: {
                    Image(systemName: "xmark").foregroundColor(.hemoryGray400)
                }
            }
            
            Text("\"你好，我是 Echo，正在注册我的专属声纹。以下是测试段落，保持自然语速和语调，便于系统识别。\"")
                .font(HemoryFont.body())
                .foregroundColor(.hemoryGray400)
                .padding()
                .background(Color.hemoryGray800.opacity(0.6))
                .cornerRadius(HemoryRadius.md)
            
            // Waveform placeholder
            HStack(spacing: 4) {
                ForEach(0..<16, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(isRecording ? Color.hemoryBlue : Color.hemoryGray700)
                        .frame(width: 6, height: CGFloat.random(in: 10...50))
                }
            }
            .frame(height: 60)
            .animation(.easeInOut(duration: 0.1), value: isRecording)
            
            Spacer()
            
            HStack(spacing: 12) {
                Button {
                    isRecording = false
                    hasRecorded = false
                } label: {
                    HStack {
                        Image(systemName: "arrow.counterclockwise")
                        Text("重置")
                    }
                    .font(HemoryFont.body())
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Color.hemoryGray800)
                    .cornerRadius(HemoryRadius.md)
                }
                
                Button {
                    if isRecording {
                        isRecording = false
                        hasRecorded = true
                    } else {
                        isRecording = true
                    }
                } label: {
                    HStack {
                        Image(systemName: isRecording ? "stop.fill" : "play.fill")
                        Text(isRecording ? "停止" : "开始录制")
                    }
                    .font(HemoryFont.body())
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(isRecording ? Color.hemoryRed : Color.hemoryBlue)
                    .cornerRadius(HemoryRadius.md)
                }
            }
            
            Button {
                isPresented = false
            } label: {
                HStack {
                    Image(systemName: "checkmark")
                    Text("保存声纹")
                }
                .font(HemoryFont.body())
                .foregroundColor(hasRecorded ? .white : .hemoryGray500)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(hasRecorded ? Color.hemoryGreen : Color.hemoryGray800)
                .cornerRadius(HemoryRadius.md)
            }
            .disabled(!hasRecorded)
        }
        .padding(HemorySpacing.lg)
        .background(Color.hemoryCard)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}

#Preview {
    PersonaView()
}
