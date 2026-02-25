//
//  UploadIndicatorView.swift
//  Hemory Watch App
//
//  3方块横向上传状态指示器 - 显示上传任务总进度
//  绿色=正常，红色=失败，灰色=待上传
//

import SwiftUI

struct UploadIndicatorView: View {
    @ObservedObject var uploader = VaultUploader.shared
    @ObservedObject var viewModel: RecordingViewModel
    @State private var animationPhase: Int = 0
    @State private var animationTimer: Timer?
    
    // 计算上传进度（0-4个方块）
    private var progressBlocks: Int {
        let total = uploader.pendingSegments + uploader.uploadedSegments
        guard total > 0 else { return 4 } // 无任务时全绿
        
        let progress = Double(uploader.uploadedSegments) / Double(total)
        return Int(ceil(progress * 4))
    }
    
    // 是否有失败的上传
    private var hasFailed: Bool {
        viewModel.recordingGroups.contains { group in
            group.allRecordings.contains { $0.uploadStatus == .failed }
        }
    }
    
    // 是否正在上传
    private var isUploading: Bool {
        uploader.currentUploadFileName != nil
    }
    
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<4, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(blockColor(for: index))
                    .frame(width: 5, height: 5)
                    .opacity(blockOpacity(for: index))
            }
        }
        .padding(6)
        .background(Color.black.opacity(0.3))
        .cornerRadius(6)
        .allowsHitTesting(false)
        .onAppear {
            startAnimation()
        }
        .onDisappear {
            stopAnimation()
        }
        .onChange(of: isUploading) { _, uploading in
            if uploading {
                startAnimation()
            } else {
                stopAnimation()
            }
        }
    }
    
    private func blockColor(for index: Int) -> Color {
        if hasFailed {
            return .red
        }
        
        if index < progressBlocks {
            return .green
        }
        
        return .gray
    }
    
    private func blockOpacity(for index: Int) -> Double {
        if hasFailed {
            return 0.9
        }
        
        // 上传中：逐步点亮动画
        if isUploading {
            let currentBlock = max(0, progressBlocks - 1)
            if index == currentBlock {
                // 当前上传的方块：根据动画相位显示
                return index == animationPhase % 4 ? 0.9 : 0.3
            }
        }
        
        if index < progressBlocks {
            return 0.9
        }
        
        return 0.3
    }
    
    private func startAnimation() {
        guard isUploading else { return }
        
        // 先停止旧的 timer，避免重复创建
        stopAnimation()
        
        animationTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { timer in
            if !self.isUploading {
                timer.invalidate()
                self.animationTimer = nil
                return
            }
            withAnimation(.easeInOut(duration: 0.3)) {
                self.animationPhase += 1
            }
        }
    }
    
    private func stopAnimation() {
        animationTimer?.invalidate()
        animationTimer = nil
    }
}

#Preview {
    UploadIndicatorView(viewModel: RecordingViewModel())
}
