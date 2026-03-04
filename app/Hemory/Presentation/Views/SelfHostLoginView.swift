//
//  SelfHostLoginView.swift
//  Hemory
//
//  自托管 Vault 登录视图
//

import SwiftUI

struct SelfHostLoginView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    
    var initialLanURL: String?
    var initialTunnelURL: String?
    var initialVaultName: String?
    
    @State private var lanURL: String = ""
    @State private var tunnelURL: String = ""
    @State private var vaultName: String?
    @State private var password: String = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showScanner = false
    @State private var savePassword: Bool = false
    @State private var hasSavedCredentials: Bool = false
    @State private var canUseBiometrics: Bool = false
    @State private var biometricType: BiometricType = .none
    
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            
            VStack(spacing: 32) {
                Spacer()
                
                // 标题
                VStack(spacing: 8) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 40))
                        .foregroundColor(.white)
                    
                    Text("连接自托管服务器")
                        .font(.title2.bold())
                        .foregroundColor(.white)
                }
                
                Spacer()
                
                // 扫码连接（优先位置，醒目）
                Button(action: { showScanner = true }) {
                    HStack(spacing: 12) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 24))
                        Text("扫码连接")
                            .font(.headline)
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(
                        LinearGradient(
                            colors: [Color.blue, Color.purple],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .cornerRadius(12)
                }
                .padding(.horizontal, 40)
                
                // 分隔线
                HStack {
                    Rectangle()
                        .fill(Color.gray.opacity(0.3))
                        .frame(height: 1)
                    Text("或")
                        .font(.caption)
                        .foregroundColor(.gray)
                        .padding(.horizontal, 12)
                    Rectangle()
                        .fill(Color.gray.opacity(0.3))
                        .frame(height: 1)
                }
                .padding(.horizontal, 40)
                
                // 表单
                VStack(spacing: 16) {
                    if let name = vaultName, !name.isEmpty {
                        Text(name)
                            .font(.subheadline)
                            .foregroundColor(.gray)
                    }
                    
                    TextField("局域网地址 (LAN)", text: $lanURL)
                        .textFieldStyle(.plain)
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .padding()
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(12)
                        .foregroundColor(.white)
                    
                    TextField("互联网地址 (Tunnel)", text: $tunnelURL)
                        .textFieldStyle(.plain)
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .padding()
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(12)
                        .foregroundColor(.white)
                    
                    SecureField("密码", text: $password)
                        .textFieldStyle(.plain)
                        .padding()
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(12)
                        .foregroundColor(.white)
                    
                    // 保存密码选项（仅在支持生物识别时显示）
                    if canUseBiometrics && !hasSavedCredentials {
                        Toggle(isOn: $savePassword) {
                            HStack(spacing: 8) {
                                Image(systemName: biometricType == .faceID ? "faceid" : "touchid")
                                    .foregroundColor(.white)
                                Text("使用\(biometricType.displayName)保存密码")
                                    .font(.subheadline)
                                    .foregroundColor(.white)
                            }
                        }
                        .toggleStyle(SwitchToggleStyle(tint: .blue))
                    }
                    
                    if let error = errorMessage {
                        Text(error)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                    
                    // 生物识别快速登录（已保存凭据时）
                    if hasSavedCredentials && canUseBiometrics {
                        Button(action: handleBiometricLogin) {
                            HStack(spacing: 12) {
                                Image(systemName: biometricType == .faceID ? "faceid" : "touchid")
                                    .font(.system(size: 20))
                                if isLoading {
                                    ProgressView()
                                        .tint(.black)
                                } else {
                                    Text("使用\(biometricType.displayName)登录")
                                }
                            }
                            .font(.headline)
                            .foregroundColor(.black)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(Color.white)
                            .cornerRadius(12)
                        }
                        .disabled(isLoading)
                        
                        Button(action: clearSavedCredentials) {
                            Text("清除已保存的凭据")
                                .font(.caption)
                                .foregroundColor(.gray)
                                .underline()
                        }
                    } else {
                        Button(action: handleLogin) {
                            HStack {
                                if isLoading {
                                    ProgressView()
                                        .tint(.black)
                                } else {
                                    Text("登录")
                                }
                            }
                            .font(.headline)
                            .foregroundColor(.black)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(Color.white)
                            .cornerRadius(12)
                        }
                        .disabled(isLoading || lanURL.isEmpty || tunnelURL.isEmpty || password.isEmpty)
                        .opacity((lanURL.isEmpty || tunnelURL.isEmpty || password.isEmpty) ? 0.5 : 1.0)
                    }
                }
                .padding(.horizontal, 40)
                
                Spacer()
                
                // 底部链接
                Button(action: { dismiss() }) {
                    Text("返回")
                        .font(.caption)
                        .foregroundColor(.gray)
                        .underline()
                }
                
                Spacer()
                    .frame(height: 40)
            }
            
            if isLoading {
                Color.black.opacity(0.3).ignoresSafeArea()
            }
        }
        .onAppear {
            loadCachedCredentials()
            checkBiometricAvailability()
        }
        .fullScreenCover(isPresented: $showScanner) {
            SelfHostScanView(
                onScanned: { lan, tunnel, name in
                    lanURL = lan
                    tunnelURL = tunnel
                    vaultName = name
                    showScanner = false
                },
                onDismiss: { showScanner = false }
            )
        }
    }
    
    // MARK: - Login
    
    private func loadCachedCredentials() {
        // 加载初始参数或缓存的地址
        if let url = initialLanURL {
            lanURL = url
        } else if let cached = KeychainService.shared.getSelfHostLanURL() {
            lanURL = cached
        }
        
        if let url = initialTunnelURL {
            tunnelURL = url
        } else if let cached = KeychainService.shared.getSelfHostTunnelURL() {
            tunnelURL = cached
        }
        
        vaultName = initialVaultName
        
        // 检查是否有保存的密码
        hasSavedCredentials = !lanURL.isEmpty && !tunnelURL.isEmpty && 
                              (try? KeychainService.shared.getSelfHostPassword()) != nil
    }
    
    private func checkBiometricAvailability() {
        canUseBiometrics = BiometricAuthService.shared.isBiometricAvailable()
        biometricType = BiometricAuthService.shared.biometricType()
    }
    
    private func clearSavedCredentials() {
        try? KeychainService.shared.deleteSelfHostPassword()
        hasSavedCredentials = false
        password = ""
    }
    
    private func handleBiometricLogin() {
        guard hasSavedCredentials else { return }
        
        isLoading = true
        errorMessage = nil
        
        Task {
            do {
                // 生物识别验证并获取密码
                let savedPassword = try await KeychainService.shared.getSelfHostPassword()
                guard let savedPassword = savedPassword else {
                    errorMessage = "未找到已保存的密码"
                    isLoading = false
                    return
                }
                
                // 使用保存的密码登录
                await performLogin(password: savedPassword)
            } catch KeychainError.userCanceled {
                errorMessage = nil
                isLoading = false
            } catch {
                errorMessage = "生物识别验证失败：\(error.localizedDescription)"
                isLoading = false
            }
        }
    }
    
    private func handleLogin() {
        guard !lanURL.isEmpty, !tunnelURL.isEmpty, !password.isEmpty else { return }
        
        isLoading = true
        errorMessage = nil
        
        Task {
            await performLogin(password: password)
        }
    }
    
    private func performLogin(password: String) async {
        // 规范化 URL：去尾部斜杠
        var cleanLanURL = lanURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleanLanURL.hasSuffix("/") { cleanLanURL.removeLast() }
        
        var cleanTunnelURL = tunnelURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleanTunnelURL.hasSuffix("/") { cleanTunnelURL.removeLast() }
        
        // 1. 探测健康端点（优先 LAN，失败则尝试 Tunnel）
        var vaultURL = cleanLanURL
        var healthy = await probeHealth(vaultURL: vaultURL)
        if !healthy {
            vaultURL = cleanTunnelURL
            healthy = await probeHealth(vaultURL: vaultURL)
        }
        
        guard healthy else {
            errorMessage = "无法连接到 Vault 服务器"
            isLoading = false
            return
        }
        
        // 2. 登录（传递两个 URL）
        do {
            _ = try await AuthManager.shared.signInSelfHost(
                vaultURL: vaultURL,
                password: password,
                lanURL: cleanLanURL,
                tunnelURL: cleanTunnelURL
            )
            
            // 3. 保存凭据（如果用户选择）
            if savePassword && canUseBiometrics {
                try? KeychainService.shared.saveSelfHostPassword(password)
            }
            
            // 4. 缓存地址
            try? KeychainService.shared.saveSelfHostLanURL(cleanLanURL)
            try? KeychainService.shared.saveSelfHostTunnelURL(cleanTunnelURL)
            
            await appState.checkAuthStatus()
            dismiss()
        } catch AuthError.identityRejected {
            errorMessage = "密码错误"
        } catch AuthError.routerUnavailable {
            errorMessage = "Vault 尚未初始化"
        } catch AuthError.loginFailed {
            errorMessage = "请求过于频繁，请稍后重试"
        } catch {
            errorMessage = "登录失败：\(error.localizedDescription)"
        }
        isLoading = false
    }
    
    private func probeHealth(vaultURL: String) async -> Bool {
        guard let url = URL(string: "\(vaultURL)/health") else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 3
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return status == 200
        } catch {
            return false
        }
    }
}
