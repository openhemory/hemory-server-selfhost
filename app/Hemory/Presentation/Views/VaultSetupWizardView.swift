//
//  VaultSetupWizardView.swift
//  Hemory
//
//  Vault 设置向导 — 首次登录未绑定时展示
//  选择自部署扫码 或 SaaS 自动分配
//

import SwiftUI
import AVFoundation

// MARK: - Wizard Main View

struct VaultSetupWizardView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var currentStep: WizardStep = .choose
    @State private var isBinding = false
    @State private var errorMessage: String?
    @State private var bindResult: VaultBindingService.BindResult?
    
    var onComplete: () -> Void
    
    enum WizardStep {
        case choose
        case scanQR
        case binding
        case success
    }
    
    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                
                switch currentStep {
                case .choose:
                    chooseView
                case .scanQR:
                    QRScannerView { payload in
                        handleQRPayload(payload)
                    }
                case .binding:
                    bindingView
                case .success:
                    successView
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if currentStep == .scanQR {
                        Button("返回") { currentStep = .choose }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("跳过") {
                        // 仅关闭向导，不调用 onComplete，避免未绑定用户被标记为已绑定
                        dismiss()
                    }
                    .foregroundColor(.gray)
                }
            }
        }
    }
    
    // MARK: - Choose View
    
    private var chooseView: some View {
        VStack(spacing: 32) {
            Spacer()
            
            Image(systemName: "externaldrive.connected.to.line.below.fill")
                .font(.system(size: 60))
                .foregroundStyle(.linearGradient(colors: [.purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
            
            Text("连接你的 Vault")
                .font(.title2.bold())
                .foregroundColor(.white)
            
            Text("Vault 是你的私人数据存储，所有录音和记忆都安全存放在这里")
                .font(.subheadline)
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            
            VStack(spacing: 16) {
                // 自部署扫码（醒目主按钮）
                Button {
                    currentStep = .scanQR
                } label: {
                    HStack(spacing: 16) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 32))
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [.blue, .purple],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        VStack(alignment: .leading, spacing: 6) {
                            Text("扫码连接 Vault")
                                .font(.title3.bold())
                                .foregroundColor(.white)
                            Text("扫描 Vault 管理页面上的 QR 码")
                                .font(.subheadline)
                                .foregroundColor(.gray)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.title3)
                            .foregroundColor(.white.opacity(0.6))
                    }
                    .padding(20)
                    .background(
                        LinearGradient(
                            colors: [Color.blue.opacity(0.2), Color.purple.opacity(0.2)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(
                                LinearGradient(
                                    colors: [.blue, .purple],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 2
                            )
                    )
                    .cornerRadius(16)
                    .shadow(color: .blue.opacity(0.3), radius: 10, x: 0, y: 5)
                }
                
                // 暂时隐藏 SaaS 云服务
                /*
                // SaaS 自动分配
                Button {
                    bindSaaS()
                } label: {
                    HStack {
                        Image(systemName: "cloud.fill")
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("使用 Hemory Cloud")
                                .font(.headline)
                            Text("自动分配云端 Vault，即刻开始")
                                .font(.caption)
                                .foregroundColor(.gray)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .padding()
                    .background(Color.white.opacity(0.1))
                    .cornerRadius(12)
                }
                .foregroundColor(.white)
                */
            }
            .padding(.horizontal, 24)
            
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundColor(.red)
                    .padding(.horizontal)
            }
            
            Spacer()
        }
    }
    
    // MARK: - Binding View
    
    private var bindingView: some View {
        VStack(spacing: 24) {
            Spacer()
            ProgressView()
                .scaleEffect(1.5)
                .tint(.white)
            Text("正在绑定...")
                .font(.headline)
                .foregroundColor(.white)
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundColor(.red)
                Button("重试") {
                    currentStep = .choose
                    self.errorMessage = nil
                }
                .foregroundColor(.blue)
            }
            Spacer()
        }
    }
    
    // MARK: - Success View
    
    private var successView: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 80))
                .foregroundColor(.green)
            Text("绑定成功")
                .font(.title2.bold())
                .foregroundColor(.white)
            if let result = bindResult {
                Text(result.vaultName ?? result.vaultId)
                    .font(.subheadline)
                    .foregroundColor(.gray)
            }
            Button("开始使用") {
                onComplete()
                dismiss()
            }
            .font(.headline)
            .foregroundColor(.white)
            .padding(.horizontal, 48)
            .padding(.vertical, 14)
            .background(Color.blue)
            .cornerRadius(12)
            Spacer()
        }
    }
    
    // MARK: - Actions
    
    private func handleQRPayload(_ payload: String) {
        guard let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let vaultId = json["vault_id"] as? String,
              let claimToken = json["claim_token"] as? String else {
            errorMessage = "无效的 QR 码"
            currentStep = .choose
            return
        }
        
        currentStep = .binding
        errorMessage = nil
        
        Task {
            do {
                let token = try await AuthManager.shared.ensureValidToken()
                let result = try await VaultBindingService.shared.bindVault(
                    accessToken: token,
                    vaultId: vaultId,
                    claimToken: claimToken,
                    source: "self_hosted"
                )
                // 绑定成功：无论 endpoint 是否可用，都标记为已绑定
                await AuthManager.shared.setVaultBound(true)
                if let vaultEndpoint = result.vaultEndpoint, !vaultEndpoint.isEmpty {
                    try? KeychainService.shared.saveVaultEndpoint(vaultEndpoint)
                } else {
                    try? KeychainService.shared.deleteVaultEndpoint()
                }
                let refreshToken = try? KeychainService.shared.getRefreshToken()
                await MainActor.run {
                    WatchConnectivityService.shared.syncTokensToWatch(
                        accessToken: token,
                        refreshToken: refreshToken ?? "",
                        vaultEndpoint: result.vaultEndpoint,
                        bound: true
                    )
                    bindResult = result
                    currentStep = .success
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
    
    private func bindSaaS() {
        currentStep = .binding
        errorMessage = nil
        
        Task {
            do {
                let token = try await AuthManager.shared.ensureValidToken()
                let result = try await VaultBindingService.shared.bindVault(
                    accessToken: token,
                    source: "saas"
                )
                // 绑定成功：无论 endpoint 是否可用，都标记为已绑定
                await AuthManager.shared.setVaultBound(true)
                if let vaultEndpoint = result.vaultEndpoint, !vaultEndpoint.isEmpty {
                    try? KeychainService.shared.saveVaultEndpoint(vaultEndpoint)
                } else {
                    try? KeychainService.shared.deleteVaultEndpoint()
                }
                let refreshToken = try? KeychainService.shared.getRefreshToken()
                await MainActor.run {
                    WatchConnectivityService.shared.syncTokensToWatch(
                        accessToken: token,
                        refreshToken: refreshToken ?? "",
                        vaultEndpoint: result.vaultEndpoint,
                        bound: true
                    )
                    bindResult = result
                    currentStep = .success
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    currentStep = .choose
                }
            }
        }
    }
}

// MARK: - QR Scanner View

struct QRScannerView: UIViewControllerRepresentable {
    var onCodeScanned: (String) -> Void
    
    func makeUIViewController(context: Context) -> QRScannerViewController {
        let vc = QRScannerViewController()
        vc.onCodeScanned = onCodeScanned
        return vc
    }
    
    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {}
}

class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCodeScanned: ((String) -> Void)?
    private var captureSession: AVCaptureSession?
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var hasScanned = false
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupCamera()
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }
    
    private func setupCamera() {
        let session = AVCaptureSession()
        
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else {
            showNoCameraLabel()
            return
        }
        
        if session.canAddInput(input) {
            session.addInput(input)
        }
        
        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
        }
        
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer
        
        captureSession = session
        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
    }
    
    private func showNoCameraLabel() {
        let label = UILabel()
        label.text = "无法访问相机"
        label.textColor = .white
        label.textAlignment = .center
        label.frame = view.bounds
        view.addSubview(label)
    }
    
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !hasScanned,
              let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = object.stringValue else { return }
        
        hasScanned = true
        captureSession?.stopRunning()
        onCodeScanned?(value)
    }
}
