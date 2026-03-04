//
//  Components.swift
//  Hemory
//
//  通用 UI 组件
//

import SwiftUI

// MARK: - Glass Button
struct GlassButton: View {
    let icon: String
    var size: CGFloat = 40
    var action: () -> Void
    
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.45))
                .foregroundColor(.white)
                .frame(width: size, height: size)
                .background(.white.opacity(0.1))
                .clipShape(Circle())
                .overlay(Circle().stroke(.white.opacity(0.2), lineWidth: 1))
        }
    }
}

// MARK: - Primary Button
struct PrimaryButton: View {
    let title: String
    var icon: String? = nil
    var isLoading: Bool = false
    var action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView().tint(.white)
                } else {
                    if let icon = icon {
                        Image(systemName: icon)
                    }
                    Text(title).fontWeight(.semibold)
                }
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(LinearGradient.hemoryPrimaryGradient)
            .cornerRadius(HemoryRadius.md)
        }
        .disabled(isLoading)
    }
}

// MARK: - Card View
struct CardView<Content: View>: View {
    var padding: CGFloat = HemorySpacing.md
    @ViewBuilder var content: () -> Content
    
    var body: some View {
        content()
            .padding(padding)
            .background(Color.hemoryCard)
            .cornerRadius(HemoryRadius.lg)
            .overlay(
                RoundedRectangle(cornerRadius: HemoryRadius.lg)
                    .stroke(Color.hemoryCardBorder, lineWidth: 1)
            )
    }
}

// MARK: - Avatar View
struct AvatarView: View {
    let name: String
    var color: Color = .hemoryBlue
    var size: CGFloat = 40
    
    var body: some View {
        ZStack {
            Circle().fill(color)
            Text(String(name.prefix(1)).uppercased())
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundColor(.white)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Status Badge
struct StatusBadge: View {
    enum Status { case recording, transcribing, syncing, conflict, success, error }
    let status: Status
    
    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor)
                .frame(width: 6, height: 6)
            Text(statusText)
                .font(HemoryFont.small())
                .foregroundColor(statusColor)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(statusColor.opacity(0.15))
        .cornerRadius(HemoryRadius.full)
    }
    
    private var statusColor: Color {
        switch status {
        case .recording: return .hemoryRed
        case .transcribing: return .hemoryBlue
        case .syncing: return .hemoryBlue
        case .conflict: return .hemoryYellow
        case .success: return .hemoryGreen
        case .error: return .hemoryRed
        }
    }
    
    private var statusText: String {
        switch status {
        case .recording: return "录音中"
        case .transcribing: return "转录中"
        case .syncing: return "同步中"
        case .conflict: return "有冲突"
        case .success: return "已完成"
        case .error: return "错误"
        }
    }
}

// MARK: - Waveform View
struct WaveformBar: View {
    let heights: [CGFloat]
    var color: Color = .hemoryBlue
    var animated: Bool = false
    
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<heights.count, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2)
                    .fill(color)
                    .frame(width: 3, height: heights[i])
            }
        }
    }
}

// MARK: - Bottom Sheet
struct BottomSheet<Content: View>: View {
    @Binding var isPresented: Bool
    var height: CGFloat = 400
    @ViewBuilder var content: () -> Content
    
    var body: some View {
        ZStack(alignment: .bottom) {
            if isPresented {
                Color.black.opacity(0.5)
                    .ignoresSafeArea()
                    .onTapGesture { isPresented = false }
                
                VStack(spacing: 0) {
                    Capsule()
                        .fill(Color.hemoryGray600)
                        .frame(width: 40, height: 5)
                        .padding(.top, 12)
                        .padding(.bottom, 8)
                    
                    content()
                }
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(Color.hemoryCard)
                .cornerRadius(HemoryRadius.xl, corners: [.topLeft, .topRight])
                .transition(.move(edge: .bottom))
            }
        }
        .animation(.spring(response: 0.3), value: isPresented)
    }
}

// MARK: - Corner Radius Extension
extension View {
    func cornerRadius(_ radius: CGFloat, corners: UIRectCorner) -> some View {
        clipShape(RoundedCorner(radius: radius, corners: corners))
    }
}

struct RoundedCorner: Shape {
    var radius: CGFloat = .infinity
    var corners: UIRectCorner = .allCorners
    
    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: corners,
            cornerRadii: CGSize(width: radius, height: radius)
        )
        return Path(path.cgPath)
    }
}

// MARK: - Share Sheet (UIActivityViewController wrapper)
struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]
    var applicationActivities: [UIActivity]? = nil
    
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: applicationActivities)
    }
    
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
