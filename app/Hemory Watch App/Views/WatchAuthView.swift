//
//  WatchAuthView.swift
//  Hemory Watch App
//
//  Watch 登录视图 — 提示用户在 iPhone 端登录
//  Watch 共享 iPhone 登录态，通过 WCSession 同步 token
//

import SwiftUI

struct WatchAuthView: View {
    @EnvironmentObject var authState: WatchAuthState
    @Environment(\.dismiss) private var dismiss
    
    /// 提示文字
    var promptText: String = "登录以查看您的录音"
    
    /// 是否仅本地验证（保留参数兼容，但行为统一为提示去 iPhone 登录）
    var localOnly: Bool = false
    
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "iphone.and.arrow.forward")
                .font(.system(size: 28))
                .foregroundStyle(
                    LinearGradient(colors: [.purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
            
            Text("请在 iPhone 上登录")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
            
            Text("登录后会自动同步到手表")
                .font(.caption2)
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            
            if WatchSessionManager.shared.isPhoneReachable {
                HStack(spacing: 4) {
                    Circle()
                        .fill(.green)
                        .frame(width: 6, height: 6)
                    Text("iPhone 已连接")
                        .font(.system(size: 10))
                        .foregroundColor(.green.opacity(0.8))
                }
            } else {
                HStack(spacing: 4) {
                    Circle()
                        .fill(.orange)
                        .frame(width: 6, height: 6)
                    Text("iPhone 未连接")
                        .font(.system(size: 10))
                        .foregroundColor(.orange.opacity(0.8))
                }
            }
            
            Button("关闭") {
                dismiss()
            }
            .font(.system(size: 13))
            .foregroundColor(.gray)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}
