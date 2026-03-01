# TestFlight 发布准备指南

## 前置条件

### 1. 安装 Fastlane

```bash
brew install fastlane
```

### 2. 创建 Apple Distribution 证书

本机必须有 Distribution 证书才能上传 TestFlight。检查是否已有：

```bash
security find-identity -v -p codesigning | grep "Distribution"
```

如果没有，按以下步骤创建：

**生成 CSR：**

```bash
openssl req -nodes -newkey rsa:2048 \
  -keyout ~/Desktop/distribution.key \
  -out ~/Desktop/distribution.csr \
  -subj '/emailAddress=oldbruce@gmail.com/CN=Apple Distribution/C=US'
```

**申请证书：**

1. 打开 https://developer.apple.com/account/resources/certificates/add
2. 选择 **Apple Distribution**
3. 上传 `~/Desktop/distribution.csr`
4. 下载生成的 `.cer` 文件

**安装到钥匙串：**

```bash
# 导入证书
security import ~/Downloads/distribution.cer -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign -A

# 导入私钥
security import ~/Desktop/distribution.key -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign -A
```

验证：

```bash
security find-identity -v -p codesigning | grep "Distribution"
# 应显示: Apple Distribution: Beijing Wozhi Technology Co. Ltd (KCS8N3QJ92)
```

### 3. 配置 App Store Connect API Key（推荐）

使用 API Key 可免去每次上传时的 2FA 验证，也用于自动下载 Provisioning Profiles。

1. 打开 https://appstoreconnect.apple.com/access/integrations/api
2. 创建 API Key，权限选 **App Manager**
3. 下载 `.p8` 文件到 `~/.appstoreconnect/`
4. 设置环境变量（加到 `~/.zshrc`）：

```bash
export ASC_KEY_ID="你的Key ID"
export ASC_ISSUER_ID="你的Issuer ID"
export ASC_API_KEY_PATH="$HOME/.appstoreconnect/AuthKey_XXX.p8"
```

不配置也能用，但上传时会弹出 Apple ID 登录和 2FA。

## 发布

```bash
# 完整流程: build number++ → 构建 → 上传
./tools/testflight.sh

# 仅构建 IPA
./tools/testflight.sh build

# 上传已有 IPA
./tools/testflight.sh upload
```

## 签名流程说明

脚本的签名流程完全自动化，无需手动管理 Provisioning Profiles：

1. **sigh** 自动从 Apple Developer Portal 下载 App Store Provisioning Profiles（3 个 bundle ID）
2. **build_app** 使用 Automatic Signing + API Key 认证进行 archive 和 export
3. Xcode 项目保持 `Apple Development` 签名（日常开发不受影响）

涉及的 3 个 Bundle ID：
- `com.hemory.app` — iOS 主 App
- `com.hemory.app.watch` — Watch App
- `com.hemory.app.watch.widget` — Watch Widget

## 常见问题

| 错误 | 原因 | 解决 |
|------|------|------|
| Missing code-signing certificate | 没有 Distribution 证书 | 按上面步骤 2 创建 |
| Provisioning Profile invalid | Profile 与证书不匹配 | 确保 Distribution 证书已安装，sigh 会自动下载匹配的 Profile |
| Cloud signing permission error | API Key 权限不足以进行 cloud signing | Fastfile 已改用本地 Profile，确保 sigh 步骤成功即可 |
| No account for team | Team ID 不匹配 | 检查 `fastlane/Appfile` 中的 `team_id` |
| Missing purpose string in Info.plist | 缺少隐私权限描述 | 在对应 target 的 Info.plist 中添加所需的 `NS*UsageDescription` |
| Invalid WKBackgroundModes | Watch App 后台模式值无效 | 检查 Watch App Info.plist，移除不被 SDK 接受的值 |
