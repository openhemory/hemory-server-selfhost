//
//  AskAIModal.swift
//  Hemory
//
//  AI 对话弹窗
//

import SwiftUI

struct AskAIModal: View {
    @Binding var isPresented: Bool
    var screenHeight: CGFloat = 800
    @State private var inputText = ""
    @State private var messages: [AIMessage] = []
    @State private var isLoading = false
    @FocusState private var isInputFocused: Bool
    
    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
                .onTapGesture { isPresented = false }
            
            VStack(spacing: 0) {
                headerView
                messagesView
                inputView
            }
            .frame(maxWidth: .infinity)
            .frame(height: screenHeight * 0.7)
            .background(Color.hemoryCard)
            .cornerRadius(HemoryRadius.xl, corners: [.topLeft, .topRight])
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .animation(.spring(response: 0.3), value: isPresented)
    }
    
    // MARK: - Header
    private var headerView: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundColor(.hemoryPurple)
                Text("Ask AI")
                    .font(HemoryFont.headline())
                    .foregroundColor(.white)
            }
            Spacer()
            Button { isPresented = false } label: {
                Image(systemName: "xmark")
                    .foregroundColor(.hemoryGray400)
                    .frame(width: 32, height: 32)
                    .background(Color.hemoryGray800)
                    .clipShape(Circle())
            }
        }
        .padding(HemorySpacing.md)
        .background(Color.hemoryCard)
    }
    
    // MARK: - Messages
    private var messagesView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: HemorySpacing.md) {
                    if messages.isEmpty {
                        emptyStateView
                    } else {
                        ForEach(messages) { message in
                            MessageBubble(message: message)
                                .id(message.id)
                        }
                    }
                    
                    if isLoading {
                        HStack {
                            ProgressView().tint(.hemoryBlue)
                            Text("思考中...").font(HemoryFont.caption()).foregroundColor(.hemoryGray500)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, HemorySpacing.md)
                    }
                }
                .padding(HemorySpacing.md)
            }
            .onChange(of: messages.count) { _, _ in
                if let last = messages.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }
    
    // MARK: - Empty State
    private var emptyStateView: some View {
        VStack(spacing: HemorySpacing.md) {
            Image(systemName: "sparkles")
                .font(.system(size: 40))
                .foregroundColor(.hemoryPurple.opacity(0.5))
            Text("有什么可以帮你的？")
                .font(HemoryFont.headline())
                .foregroundColor(.white)
            Text("你可以问我关于会话内容、人物关系等问题")
                .font(HemoryFont.caption())
                .foregroundColor(.hemoryGray500)
                .multilineTextAlignment(.center)
            
            // Quick prompts
            VStack(spacing: 8) {
                QuickPrompt(text: "总结今天的会议") { sendMessage("总结今天的会议") }
                QuickPrompt(text: "Sarah 最近关注什么？") { sendMessage("Sarah 最近关注什么？") }
                QuickPrompt(text: "有哪些待办事项？") { sendMessage("有哪些待办事项？") }
            }
            .padding(.top, HemorySpacing.md)
        }
        .padding(.vertical, HemorySpacing.xxl)
    }
    
    // MARK: - Input
    private var inputView: some View {
        HStack(spacing: 12) {
            TextField("输入问题...", text: $inputText)
                .font(HemoryFont.body())
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.hemoryGray800)
                .cornerRadius(HemoryRadius.full)
                .focused($isInputFocused)
            
            Button {
                guard !inputText.isEmpty else { return }
                sendMessage(inputText)
                inputText = ""
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(
                        Group {
                            if inputText.isEmpty {
                                AnyView(Color.hemoryGray700)
                            } else {
                                AnyView(LinearGradient.hemoryPrimaryGradient)
                            }
                        }
                    )
                    .clipShape(Circle())
            }
            .disabled(inputText.isEmpty)
        }
        .padding(HemorySpacing.md)
        .background(Color.hemoryCard)
    }
    
    // MARK: - Send Message
    private func sendMessage(_ text: String) {
        let userMessage = AIMessage(role: .user, content: text)
        messages.append(userMessage)
        isLoading = true
        
        // TODO: Call AI service
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            let response = AIMessage(role: .assistant, content: "这是一个模拟回复。实际功能需要连接 AI 服务。")
            messages.append(response)
            isLoading = false
        }
    }
}

// MARK: - AI Message Model
struct AIMessage: Identifiable {
    let id = UUID()
    let role: Role
    let content: String
    
    enum Role { case user, assistant }
}

// MARK: - Message Bubble
struct MessageBubble: View {
    let message: AIMessage
    
    var body: some View {
        HStack {
            if message.role == .user { Spacer() }
            
            Text(message.content)
                .font(HemoryFont.body())
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(message.role == .user ? Color.hemoryBlue : Color.hemoryGray800)
                .cornerRadius(HemoryRadius.lg)
            
            if message.role == .assistant { Spacer() }
        }
    }
}

// MARK: - Quick Prompt
struct QuickPrompt: View {
    let text: String
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            Text(text)
                .font(HemoryFont.caption())
                .foregroundColor(.hemoryGray400)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.hemoryGray800)
                .cornerRadius(HemoryRadius.full)
        }
    }
}

#Preview {
    AskAIModal(isPresented: .constant(true))
}
