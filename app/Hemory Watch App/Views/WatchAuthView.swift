//
//  WatchAuthView.swift
//  Hemory Watch App
//
//  Watch 登录视图 — Sign in with Apple
//  作为 sheet 弹出，用于 Tier 2/Tier 3 认证
//

import SwiftUI
import AuthenticationServices

struct WatchAuthView: View {
    @EnvironmentObject var authState: WatchAuthState
    @Environment(\.dismiss) private var dismiss
    
    @State private var isLoading = false
    @State private var errorMessage: String?
    
    /// 提示文字（根据触发场景不同显示不同内容）
    var promptText: String = "登录以查看您的录音"
    
    /// 是否仅本地验证（不调用后端 API）
    var localOnly: Bool = false
    
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Logo
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(
                        LinearGradient(colors: [.purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                
                Text("Hemory")
                    .font(.headline)
                    .foregroundColor(.white)
                
                Text(promptText)
                    .font(.caption2)
                    .foregroundColor(.gray)
                    .multilineTextAlignment(.center)
                
                // Sign in with Apple
                SignInWithAppleButton(.signIn) { request in
                    request.requestedScopes = [.fullName, .email]
                } onCompletion: { result in
                    handleSignIn(result)
                }
                .frame(height: 45)
                .cornerRadius(10)
                
                if let error = errorMessage {
                    Text(error)
                        .font(.caption2)
                        .foregroundColor(.red)
                }
                
                if isLoading {
                    ProgressView()
                        .tint(.white)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
        }
    }
    
    private func handleSignIn(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let auth):
            guard let credential = auth.credential as? ASAuthorizationAppleIDCredential else {
                return
            }
            
            if localOnly {
                // Tier 2: 仅本地验证 — Apple 验证通过即可，不调后端
                Task {
                    await WatchAuthManager.shared.saveLocalAppleLogin(credential: credential)
                    await authState.refreshAuthStatus()
                    dismiss()
                }
            } else {
                // Tier 3: 完整登录 — 调用后端 API 获取 token
                isLoading = true
                errorMessage = nil
                Task {
                    do {
                        _ = try await WatchAuthManager.shared.signInWithApple(credential: credential)
                        await authState.refreshAuthStatus()
                        dismiss()
                    } catch {
                        errorMessage = "登录失败，请重试"
                    }
                    isLoading = false
                }
            }
            
        case .failure(let error):
            if (error as NSError).code != ASAuthorizationError.canceled.rawValue {
                errorMessage = "Apple 登录失败"
            }
        }
    }
}
