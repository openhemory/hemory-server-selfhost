//
//  PullToRefreshHeader.swift
//  Hemory
//
//  自定义下拉刷新 — 基于 UIScrollView KVO 检测 overscroll
//

import SwiftUI

// MARK: - UIScrollView 偏移量观察器

struct ScrollOffsetObserver: UIViewRepresentable {
    @Binding var pullOffset: CGFloat
    @Binding var isDragging: Bool
    
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.isHidden = true
        return view
    }
    
    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async {
            if context.coordinator.scrollView == nil {
                context.coordinator.findAndObserve(from: uiView)
            }
        }
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(pullOffset: $pullOffset, isDragging: $isDragging)
    }
    
    class Coordinator {
        @Binding var pullOffset: CGFloat
        @Binding var isDragging: Bool
        weak var scrollView: UIScrollView?
        var offsetObservation: NSKeyValueObservation?
        var draggingObservation: NSKeyValueObservation?
        
        init(pullOffset: Binding<CGFloat>, isDragging: Binding<Bool>) {
            _pullOffset = pullOffset
            _isDragging = isDragging
        }
        
        func findAndObserve(from view: UIView) {
            var current = view.superview
            while let parent = current {
                if let sv = parent as? UIScrollView {
                    scrollView = sv
                    offsetObservation = sv.observe(\.contentOffset, options: [.new]) { [weak self] _, change in
                        guard let offset = change.newValue else { return }
                        DispatchQueue.main.async {
                            self?.pullOffset = max(0, -offset.y)
                        }
                    }
                    draggingObservation = sv.observe(\.isDragging, options: [.new]) { [weak self] _, change in
                        guard let dragging = change.newValue else { return }
                        DispatchQueue.main.async {
                            self?.isDragging = dragging
                        }
                    }
                    return
                }
                current = parent.superview
            }
        }
        
        deinit {
            offsetObservation?.invalidate()
            draggingObservation?.invalidate()
        }
    }
}

// MARK: - 下拉刷新提示视图

struct PullToRefreshHeader: View {
    let pullOffset: CGFloat
    let isRefreshing: Bool
    static let threshold: CGFloat = 60
    
    var body: some View {
        if pullOffset > 10 || isRefreshing {
            HStack(spacing: 8) {
                if isRefreshing {
                    ProgressView()
                        .tint(.hemoryGray400)
                } else {
                    Image(systemName: pullOffset > Self.threshold ? "arrow.up" : "arrow.down")
                        .font(.system(size: 12))
                        .foregroundColor(.hemoryGray400)
                }
                Text(isRefreshing ? "Refreshing..." :
                     pullOffset > Self.threshold ? "Release to refresh" : "Pull to refresh timeline")
                    .font(HemoryFont.caption())
                    .foregroundColor(.hemoryGray400)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(Color.hemoryBackground.opacity(0.9))
        }
    }
}
