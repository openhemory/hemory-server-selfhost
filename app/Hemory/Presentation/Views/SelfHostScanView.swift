//
//  SelfHostScanView.swift
//  Hemory
//
//  QR 码扫描视图 — 扫描 selfhost Vault 连接码
//

import SwiftUI
import AVFoundation

struct SelfHostScanView: View {
    let onScanned: (_ lanURL: String, _ tunnelURL: String, _ vaultName: String?) -> Void
    let onDismiss: () -> Void
    
    @State private var errorMessage: String?
    
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            
            SelfHostQRScannerRepresentable { result in
                handleScanResult(result)
            }
            .ignoresSafeArea()
            
            VStack {
                HStack {
                    Spacer()
                    Button(action: onDismiss) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title)
                            .foregroundColor(.white.opacity(0.8))
                    }
                    .padding()
                }
                
                Spacer()
                
                VStack(spacing: 12) {
                    Text("扫描 Vault 连接码")
                        .font(.headline)
                        .foregroundColor(.white)
                    
                    if let error = errorMessage {
                        Text(error)
                            .font(.caption)
                            .foregroundColor(.red)
                            .transition(.opacity)
                    }
                }
                .padding(.bottom, 80)
            }
        }
    }
    
    private func handleScanResult(_ code: String) {
        guard let data = code.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let lanURL = json["lan_url"] as? String,
              let tunnelURL = json["tunnel_url"] as? String,
              let mode = json["mode"] as? String,
              mode == "selfhost" else {
            withAnimation { errorMessage = "无效的连接码" }
            return
        }
        let vaultName = json["vault_name"] as? String
        onScanned(lanURL, tunnelURL, vaultName)
    }
}

// MARK: - QR Scanner UIKit Bridge

struct SelfHostQRScannerRepresentable: UIViewControllerRepresentable {
    let onCodeScanned: (String) -> Void
    
    func makeUIViewController(context: Context) -> SelfHostQRScannerController {
        let vc = SelfHostQRScannerController()
        vc.onCodeScanned = onCodeScanned
        return vc
    }
    
    func updateUIViewController(_ uiViewController: SelfHostQRScannerController, context: Context) {}
}

class SelfHostQRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCodeScanned: ((String) -> Void)?
    
    private let captureSession = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var hasScanned = false
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupCamera()
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }
    
    private func setupCamera() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        
        if captureSession.canAddInput(input) {
            captureSession.addInput(input)
        }
        
        let output = AVCaptureMetadataOutput()
        if captureSession.canAddOutput(output) {
            captureSession.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
        }
        
        let layer = AVCaptureVideoPreviewLayer(session: captureSession)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.captureSession.startRunning()
        }
    }
    
    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !hasScanned,
              let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let code = object.stringValue else { return }
        hasScanned = true
        captureSession.stopRunning()
        onCodeScanned?(code)
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if captureSession.isRunning {
            captureSession.stopRunning()
        }
    }
}
