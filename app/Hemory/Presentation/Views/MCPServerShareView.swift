//
//  MCPServerShareView.swift
//  Hemory
//
//  MCP 服务器配置视图 — 设备级 API Key 管理 + 配置生成
//

import SwiftUI
import Security

struct MCPKeyInfo: Identifiable, Codable {
    let id_masked: String
    let device_name: String
    let created_at: String
    let last_used_at: String?
    let revoked: Bool
    
    var id: String { id_masked }
}

/// Local storage for full MCP API keys (Keychain-backed, per-device)
private enum MCPKeyStore {
    private static let service = "app.hemory.mcp"
    
    static func save(maskedId: String, fullKey: String) {
        delete(account: maskedId)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: maskedId,
            kSecValueData as String: fullKey.data(using: .utf8)!,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }
    
    static func fullKey(for maskedId: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: maskedId,
            kSecReturnData as String: true
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    
    static func remove(maskedId: String) {
        delete(account: maskedId)
    }
    
    private static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

struct MCPServerShareView: View {
    @Environment(\.dismiss) private var dismiss
    
    @State private var vaultEndpoint: String = ""
    @State private var existingKeys: [MCPKeyInfo] = []
    @State private var isLoading = false
    @State private var newDeviceName = ""
    @State private var showCreateSheet = false
    @State private var createdKey: String?
    @State private var createdDeviceName: String?
    @State private var copied = false
    @State private var errorMessage: String?
    
    private let keychain = KeychainService.shared
    
    private func configJSON(apiKey: String) -> String {
        let sseURL = vaultEndpoint.hasSuffix("/") ? "\(vaultEndpoint)mcp/sse" : "\(vaultEndpoint)/mcp/sse"
        return """
        {
          "mcpServers": {
            "hemory-vault": {
              "transport": {
                "type": "sse",
                "url": "\(sseURL)"
              },
              "headers": {
                "Authorization": "Bearer \(apiKey)"
              }
            }
          }
        }
        """
    }
    
    var body: some View {
        ZStack {
            Color.hemoryBackground.ignoresSafeArea()
            
            VStack(spacing: 0) {
                headerView
                
                ScrollView(showsIndicators: false) {
                    VStack(spacing: HemorySpacing.lg) {
                        if let key = createdKey, let name = createdDeviceName {
                            newKeySection(key: key, deviceName: name)
                        }
                        
                        devicesSection
                        usageSection
                        securitySection
                    }
                    .padding(.horizontal, HemorySpacing.md)
                    .padding(.bottom, HemorySpacing.xxl)
                }
            }
        }
        .onAppear { loadData() }
        .alert("新建连接", isPresented: $showCreateSheet) {
            TextField("设备名称（如 Claude Desktop）", text: $newDeviceName)
            Button("创建") { createKey() }
            Button("取消", role: .cancel) { newDeviceName = "" }
        } message: {
            Text("为 MCP 客户端创建专用 API Key")
        }
        .alert("操作失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好的", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }
    
    // MARK: - Header
    
    private var headerView: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16))
                    .foregroundColor(.hemoryGray400)
                    .frame(width: 36, height: 36)
            }
            Spacer()
            Text("MCP 服务器")
                .font(HemoryFont.headline(18))
                .foregroundColor(.white)
            Spacer()
            Button { showCreateSheet = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16))
                    .foregroundColor(.hemoryBlue)
                    .frame(width: 36, height: 36)
            }
        }
        .padding(.horizontal, HemorySpacing.md)
        .padding(.top, HemorySpacing.lg)
        .padding(.bottom, HemorySpacing.md)
    }
    
    // MARK: - New Key Section (shown after creation)
    
    private func newKeySection(key: String, deviceName: String) -> some View {
        CardView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label {
                        Text("「\(deviceName)」配置已生成")
                            .font(HemoryFont.body())
                            .foregroundColor(.hemoryGreen)
                    } icon: {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.hemoryGreen)
                    }
                    
                    Spacer()
                    
                    Button {
                        UIPasteboard.general.string = configJSON(apiKey: key)
                        withAnimation { copied = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                            withAnimation { copied = false }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 12))
                            Text(copied ? "已复制" : "复制配置")
                                .font(HemoryFont.small())
                        }
                        .foregroundColor(copied ? .hemoryGreen : .hemoryBlue)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            (copied ? Color.hemoryGreen : Color.hemoryBlue).opacity(0.15)
                        )
                        .cornerRadius(HemoryRadius.sm)
                    }
                }
                
                Text(configJSON(apiKey: key))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.hemoryGray300)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.3))
                    .cornerRadius(HemoryRadius.md)
                
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.hemoryYellow)
                    Text("API Key 仅显示一次，请立即复制配置")
                        .font(HemoryFont.caption())
                        .foregroundColor(.hemoryYellow)
                }
            }
        }
    }
    
    // MARK: - Devices Section
    
    private var devicesSection: some View {
        CardView {
            VStack(alignment: .leading, spacing: 12) {
                Label {
                    Text("已连接设备")
                        .font(HemoryFont.body())
                        .foregroundColor(.white)
                } icon: {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .foregroundColor(.hemoryPurple)
                }
                
                if isLoading {
                    HStack {
                        Spacer()
                        ProgressView()
                            .tint(.hemoryGray400)
                        Spacer()
                    }
                    .padding(.vertical, 8)
                } else if existingKeys.isEmpty {
                    Text("暂无已连接设备，点击右上角 + 创建新连接")
                        .font(HemoryFont.small())
                        .foregroundColor(.hemoryGray500)
                        .padding(.vertical, 4)
                } else {
                    VStack(spacing: 0) {
                        ForEach(existingKeys) { key in
                            deviceRow(key: key)
                            if key.id != existingKeys.last?.id {
                                Divider().background(Color.hemoryGray800)
                            }
                        }
                    }
                }
            }
        }
    }
    
    private func deviceRow(key: MCPKeyInfo) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(key.device_name)
                    .font(HemoryFont.body())
                    .foregroundColor(key.revoked ? .hemoryGray500 : .white)
                    .strikethrough(key.revoked)
                
                HStack(spacing: 8) {
                    Text(key.id_masked)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.hemoryGray500)
                    
                    if let lastUsed = key.last_used_at {
                        Text("最近使用: \(formatDate(lastUsed))")
                            .font(HemoryFont.caption())
                            .foregroundColor(.hemoryGray500)
                    }
                }
            }
            
            Spacer()
            
            if key.revoked {
                Text("已撤销")
                    .font(HemoryFont.caption())
                    .foregroundColor(.hemoryGray500)
            } else {
                HStack(spacing: 8) {
                    if MCPKeyStore.fullKey(for: key.id_masked) != nil {
                        Button {
                            if let fullKey = MCPKeyStore.fullKey(for: key.id_masked) {
                                UIPasteboard.general.string = configJSON(apiKey: fullKey)
                            }
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 12))
                                .foregroundColor(.hemoryBlue)
                                .frame(width: 28, height: 28)
                                .background(Color.hemoryBlue.opacity(0.1))
                                .cornerRadius(HemoryRadius.sm)
                        }
                    }
                    
                    Button {
                        revokeKey(maskedId: key.id_masked)
                    } label: {
                        Text("撤销")
                            .font(HemoryFont.small())
                            .foregroundColor(.hemoryRed)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.hemoryRed.opacity(0.1))
                            .cornerRadius(HemoryRadius.sm)
                    }
                }
            }
        }
        .padding(.vertical, 8)
    }
    
    // MARK: - Usage Section
    
    private var usageSection: some View {
        CardView {
            VStack(alignment: .leading, spacing: 12) {
                Label {
                    Text("使用方法")
                        .font(HemoryFont.body())
                        .foregroundColor(.white)
                } icon: {
                    Image(systemName: "questionmark.circle")
                        .foregroundColor(.hemoryGreen)
                }
                
                VStack(alignment: .leading, spacing: 8) {
                    usageStep(number: "1", text: "点击 + 创建新设备连接，输入设备名称")
                    usageStep(number: "2", text: "复制生成的 MCP 配置 JSON")
                    usageStep(number: "3", text: "粘贴到 Claude Desktop 或 Cursor 的 MCP 配置文件中")
                    usageStep(number: "4", text: "重启 AI 工具即可访问你的 Hemory 数据")
                }
            }
        }
    }
    
    private func usageStep(number: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(number)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(.hemoryBlue)
                .frame(width: 20, height: 20)
                .background(Color.hemoryBlue.opacity(0.15))
                .cornerRadius(HemoryRadius.full)
            
            Text(text)
                .font(HemoryFont.small())
                .foregroundColor(.hemoryGray400)
        }
    }
    
    // MARK: - Security Section
    
    private var securitySection: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield")
                .foregroundColor(.hemoryGray500)
                .font(.system(size: 14))
            Text("每个设备使用独立 API Key，可随时撤销单个设备的访问权限。Key 不会过期，但可以在此页面管理。")
                .font(HemoryFont.caption())
                .foregroundColor(.hemoryGray500)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hemoryGray800.opacity(0.5))
        .cornerRadius(HemoryRadius.md)
    }
    
    // MARK: - Network
    
    private func loadData() {
        Task {
            let endpoint = await AuthManager.shared.getVaultEndpoint()
            await MainActor.run { vaultEndpoint = endpoint ?? "" }
        }
        fetchKeys()
    }
    
    private func fetchKeys() {
        guard let token = try? keychain.getAccessToken(), !token.isEmpty else { return }
        isLoading = true
        
        Task {
            guard let endpoint = await AuthManager.shared.getVaultEndpoint() else {
                await MainActor.run {
                    isLoading = false
                    errorMessage = "Vault 地址不可用，请检查绑定状态"
                }
                return
            }
            let url = URL(string: "\(endpoint)/mcp/keys")!
            var request = URLRequest(url: url)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200...299).contains(statusCode) else {
                    await MainActor.run {
                        isLoading = false
                        errorMessage = "获取设备列表失败: HTTP \(statusCode)"
                    }
                    return
                }
                let decoded = try JSONDecoder().decode(MCPKeysResponse.self, from: data)
                await MainActor.run {
                    existingKeys = decoded.keys
                    isLoading = false
                }
            } catch {
                await MainActor.run { isLoading = false }
            }
        }
    }
    
    private func createKey() {
        guard !newDeviceName.isEmpty,
              let token = try? keychain.getAccessToken(), !token.isEmpty else { return }
        let deviceName = newDeviceName
        newDeviceName = ""
        
        Task {
            guard let endpoint = await AuthManager.shared.getVaultEndpoint() else {
                await MainActor.run { errorMessage = "Vault 地址不可用，请检查绑定状态" }
                return
            }
            let url = URL(string: "\(endpoint)/mcp/keys")!
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["device_name": deviceName])
            
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200...299).contains(statusCode) else {
                    await MainActor.run { errorMessage = "创建失败: HTTP \(statusCode)" }
                    return
                }
                let decoded = try JSONDecoder().decode(MCPCreateKeyResponse.self, from: data)
                let fullKey = decoded.id
                let masked = fullKey.count > 12
                    ? "\(fullKey.prefix(8))...\(fullKey.suffix(4))"
                    : fullKey
                MCPKeyStore.save(maskedId: masked, fullKey: fullKey)
                await MainActor.run {
                    createdKey = fullKey
                    createdDeviceName = decoded.device_name
                }
                fetchKeys()
            } catch {
                await MainActor.run {
                    errorMessage = "创建失败: \(error.localizedDescription)"
                }
            }
        }
    }
    
    private func revokeKey(maskedId: String) {
        guard let token = try? keychain.getAccessToken(), !token.isEmpty else { return }
        
        Task {
            guard let endpoint = await AuthManager.shared.getVaultEndpoint() else { return }
            guard let encodedId = maskedId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let url = URL(string: "\(endpoint)/mcp/keys/\(encodedId)") else { return }
            var request = URLRequest(url: url)
            request.httpMethod = "DELETE"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            
            let (_, response) = try await URLSession.shared.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(statusCode) else {
                await MainActor.run { errorMessage = "撤销失败: HTTP \(statusCode)" }
                return
            }
            MCPKeyStore.remove(maskedId: maskedId)
            fetchKeys()
        }
    }
    
    private func formatDate(_ iso: String) -> String {
        let formatter = ISO8601DateFormatter()
        guard let date = formatter.date(from: iso) else { return iso }
        let display = DateFormatter()
        display.dateFormat = "MM/dd HH:mm"
        return display.string(from: date)
    }
}

private struct MCPKeysResponse: Codable {
    let keys: [MCPKeyInfo]
}

private struct MCPCreateKeyResponse: Codable {
    let id: String
    let device_name: String
    let created_at: String
}

#Preview {
    MCPServerShareView()
}
