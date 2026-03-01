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
        // scrollView 是 weak ref，可能已被释放；每次都检查并重新绑定
        if context.coordinator.scrollView == nil || context.coordinator.scrollView?.superview == nil {
            context.coordinator.invalidateObservations()
            DispatchQueue.main.async {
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
        var trackingObservation: NSKeyValueObservation?
        private var wasDragging = false
        
        init(pullOffset: Binding<CGFloat>, isDragging: Binding<Bool>) {
            _pullOffset = pullOffset
            _isDragging = isDragging
        }
        
        func findAndObserve(from view: UIView) {
            // 找第一个 UIScrollView（最近的祖先，即 SwiftUI ScrollView）
            var current = view.superview
            while let parent = current {
                if let sv = parent as? UIScrollView {
                    scrollView = sv
                    
                    offsetObservation = sv.observe(\.contentOffset, options: [.new]) { [weak self] scrollView, change in
                        guard let offset = change.newValue else { return }
                        let insetTop = scrollView.adjustedContentInset.top
                        let overscroll = max(0, -(offset.y + insetTop))
                        let tracking = scrollView.isTracking
                        let dragging = scrollView.isDragging
                        
                        DispatchQueue.main.async {
                            self?.pullOffset = overscroll
                            
                            let fingerDown = tracking || dragging
                            if let wasDragging = self?.wasDragging, wasDragging && !fingerDown {
                                self?.isDragging = false
                            } else if fingerDown && overscroll > 0 {
                                self?.isDragging = true
                            }
                            self?.wasDragging = fingerDown
                        }
                    }
                    return
                }
                current = parent.superview
            }
            print("⚠️ [ScrollObserver] UIScrollView NOT found in hierarchy")
        }
        
        func invalidateObservations() {
            offsetObservation?.invalidate()
            offsetObservation = nil
            draggingObservation?.invalidate()
            draggingObservation = nil
            trackingObservation?.invalidate()
            trackingObservation = nil
            scrollView = nil
        }
        
        deinit {
            invalidateObservations()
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
