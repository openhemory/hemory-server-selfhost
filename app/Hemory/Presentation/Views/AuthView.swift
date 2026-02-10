//
//  AuthView.swift
//  Hemory
//
//  登录视图 — Sign in with Apple (JWT) + 离线模式 (Face ID/Touch ID)
//  支持 router 不可用时的优雅降级
//

import SwiftUI
import AuthenticationServices
import Network
import LocalAuthentication

struct AuthView: View {
    @EnvironmentObject var appState: AppState
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var isNetworkAvailable: Bool = true
    @State private var canUseBiometrics: Bool = false
    
    private let networkMonitor = NWPathMonitor()
    
    /// 网络不可用时，仅在 Keychain 中存在 last_apple_user_id 时显示离线模式按钮
    private var hasLastUser: Bool {
        KeychainService.shared.getLastAppleUserId() != nil
    }
    
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            
            VStack(spacing: 40) {
                Spacer()
                
                // Logo
                VStack(spacing: 16) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 80))
                        .foregroundStyle(
                            LinearGradient(colors: [.purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                    
                    Text("Hemory")
                        .font(.largeTitle.bold())
                        .foregroundColor(.white)
                    
                    Text("智能音频管理与分析")
                        .font(.subheadline)
                        .foregroundColor(.gray)
                }
                
                Spacer()
                
                // Sign in button
                SignInWithAppleButton(.signIn) { request in
                    request.requestedScopes = [.fullName, .email]
                } onCompletion: { result in
                    handleSignIn(result)
                }
                .signInWithAppleButtonStyle(.white)
                .frame(height: 50)
                .cornerRadius(12)
                .padding(.horizontal, 40)
                
                // 离线模式按钮（仅在网络不可用、设备支持生物识别、且曾经登录过时显示）
                if !isNetworkAvailable && canUseBiometrics && hasLastUser {
                    Button(action: handleOfflineAuth) {
                        HStack(spacing: 8) {
                            Image(systemName: "faceid")
                                .font(.system(size: 18))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("离线模式")
                                    .font(.subheadline.bold())
                                Text("使用 Face ID 浏览离线数据")
                                    .font(.caption2)
                                    .opacity(0.7)
                            }
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Color.white.opacity(0.15))
                        .cornerRadius(12)
                    }
                    .padding(.horizontal, 40)
                }
                
                if !isNetworkAvailable && (!canUseBiometrics || !hasLastUser) {
                    Text("网络不可用，请连接网络后登录")
                        .font(.caption)
                        .foregroundColor(.gray)
                }
                
                if let error = errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundColor(.red)
                }
                
                Spacer()
                    .frame(height: 60)
            }
            
            if isLoading {
                Color.black.opacity(0.5).ignoresSafeArea()
                ProgressView()
                    .tint(.white)
            }
        }
        .onAppear {
            startNetworkMonitoring()
            checkBiometricAvailability()
        }
        .onDisappear {
            networkMonitor.cancel()
        }
    }
    
    // MARK: - Network Monitoring
    
    private func startNetworkMonitoring() {
        networkMonitor.pathUpdateHandler = { path in
            DispatchQueue.main.async {
                isNetworkAvailable = (path.status == .satisfied)
            }
        }
        networkMonitor.start(queue: DispatchQueue(label: "app.hemory.networkmonitor"))
    }
    
    // MARK: - Biometric Check
    
    private func checkBiometricAvailability() {
        let context = LAContext()
        var error: NSError?
        canUseBiometrics = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }
    
    // MARK: - Apple Sign In
    
    private func handleSignIn(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let auth):
            guard let credential = auth.credential as? ASAuthorizationAppleIDCredential else {
                return
            }
            
            isLoading = true
            errorMessage = nil
            Task {
                do {
                    _ = try await AuthManager.shared.signInWithApple(credential: credential)
                    await appState.checkAuthStatus()
                } catch AuthError.routerUnavailable {
                    // Router 不可用：保存 credential，提示离线模式
                    appState.pendingAppleCredential = credential
                    appState.showRouterUnavailablePrompt = true
                } catch AuthError.identityRejected {
                    // 身份被服务端拒绝：不提供离线模式
                    errorMessage = "登录失败，请重试"
                } catch {
                    errorMessage = "登录失败，请重试"
                }
                isLoading = false
            }
        case .failure(let error):
            if (error as NSError).code != ASAuthorizationError.canceled.rawValue {
                errorMessage = "Apple 登录失败"
            }
        }
    }
    
    // MARK: - Offline Auth (Face ID / Touch ID)
    
    private func handleOfflineAuth() {
        let context = LAContext()
        context.localizedCancelTitle = "取消"
        
        errorMessage = nil
        
        context.evaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics,
            localizedReason: "验证身份以浏览离线数据"
        ) { success, error in
            DispatchQueue.main.async {
                if success {
                    // 从 Keychain 读取上次登录的用户信息
                    Task {
                        let user = await AuthManager.shared.enterOfflineModeWithLastUser()
                        // 先确保用户数据目录存在，再重初始化服务
                        await FileSystemService.shared.setupBaseDirectories()
                        appState.enterOfflineMode(user: user)
                    }
                } else {
                    if let error = error as? LAError, error.code == .userCancel {
                        // 用户取消，不显示错误
                    } else {
                        errorMessage = "验证失败"
                    }
                }
            }
        }
    }
}

#Preview {
    AuthView()
        .environmentObject(AppState())
}
