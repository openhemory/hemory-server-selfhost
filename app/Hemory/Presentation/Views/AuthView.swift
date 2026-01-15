//
//  AuthView.swift
//  Hemory
//
//  登录视图
//

import SwiftUI
import AuthenticationServices

struct AuthView: View {
    @EnvironmentObject var appState: AppState
    @State private var isLoading = false
    @State private var errorMessage: String?
    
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
    }
    
    private func handleSignIn(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let auth):
            guard let credential = auth.credential as? ASAuthorizationAppleIDCredential else {
                print("[AuthView] ❌ Invalid credential type")
                return
            }
            print("[AuthView] ✅ Apple credential received")
            print("[AuthView] 👤 User ID: \(credential.user)")
            print("[AuthView] 📧 Email: \(credential.email ?? "nil")")
            print("[AuthView] 👤 Name: \(credential.fullName?.givenName ?? "nil") \(credential.fullName?.familyName ?? "nil")")
            
            isLoading = true
            Task {
                do {
                    _ = try await AuthManager.shared.signInWithApple(credential: credential)
                    print("[AuthView] ✅ Sign in completed")
                    await appState.checkAuthStatus()
                } catch {
                    print("[AuthView] ❌ Sign in error: \(error)")
                    errorMessage = "登录失败，请重试"
                }
                isLoading = false
            }
        case .failure(let error):
            print("[AuthView] ❌ Apple Sign In failed: \(error)")
            errorMessage = error.localizedDescription
        }
    }
}

#Preview {
    AuthView()
        .environmentObject(AppState())
}
