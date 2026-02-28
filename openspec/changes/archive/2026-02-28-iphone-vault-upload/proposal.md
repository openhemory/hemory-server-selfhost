# 提案：iPhone 录音可靠队列上传 Vault

## 背景

当前 iPhone 端已有一个基础版的 `iPhoneVaultUploader`，但存在以下不足：

| 能力 | Watch VaultUploader | iPhone VaultUploader |
|------|---------------------|----------------------|
| 分块上传（chunked） | 256KB 分块 + CRC32 校验 | 整文件一次性上传 |
| 断点续传 | uploadId + uploadedChunks 持久化 | 无 |
| 上传进度跟踪 | progress / speed / fileName | 仅 pendingCount / isUploading |
| Wi-Fi Only 模式 | 支持（蜂窝手动放行） | 无 |
| Vault 地址解析 | LAN 优先 → tunnel → fallback | 固定 endpoint |
| 用户绑定校验 | userId 匹配检查 + 账号切换清理 | 无 |
| 服务端状态同步 | syncUploadStatus (双向对账) | 无 |
| 上传队列 UI | 文件名 / 进度 / 速度 / 状态 | 无 |
| source 字段 | 固定 "watch" | 固定 "iphone" |
| 来源区分（录制 vs 导入） | 无需区分 | 需区分 recorded / imported |

## 目标

将 iPhone 端上传能力对齐 Watch 端，实现：

1. **可靠队列上传** — 分块上传、断点续传、CRC32 完整性校验
2. **来源标记** — vault JSON 中标记 `source` 区分设备和类型
3. **上传状态 UI** — 录音列表展示全局上传队列状态

## 设计方案

### 1. 升级 iPhoneVaultUploader

将 `iPhoneVaultUploader` 从"整文件单次上传"升级为"分块断点续传"，复用 Watch 端已验证的 init → chunk → complete → finalize 流程。

**核心改动：**

- **分块上传**：采用 512KB 分块（iPhone 内存宽裕，比 Watch 256KB 更高效），每块计算 CRC32 校验
- **断点续传**：PendingiPhoneUpload 增加 `uploadId: String?` 和 `uploadedChunks: Set<Int>` 字段，持久化到 `iphone_upload_queue.json`
- **上传进度**：新增 `@Published` 属性：`uploadProgress`、`uploadSpeed`、`currentUploadFileName`
- **userId 绑定**：PendingiPhoneUpload 增加 `userId` 字段，上传时校验当前用户一致性
- **Vault 地址解析**：复用 AuthManager 的 endpoint 获取逻辑（LAN 优先探测）
- **Wi-Fi Only**：读取 `UserDefaults("wifiOnlyUpload")`，蜂窝网络下暂停自动上传
- **服务端同步**：新增 `syncUploadStatus()` 方法，对比服务端已上传列表，修复本地状态不一致
- **后台上传**：利用 iOS `BGTaskScheduler` 注册后台任务，在 App 挂起后继续上传

### 2. source 字段标记

vault 服务端 `/ingest/audio` 接口的 `source` 字段（当前默认 "watch"）已支持任意字符串，无需服务端改动。

**客户端上传时的 source 值约定：**

| 场景 | source 值 | 说明 |
|------|----------|------|
| Watch 录音 | `watch` | 保持不变 |
| iPhone 录音 | `iphone_recorded` | iPhone 端直接录制 |
| iPhone 导入 | `iphone_imported` | iPhone 端导入的外部音频文件 |

**实现方式：**

- `iPhoneRecordingViewModel` 录音完成入队时：`source = "iphone_recorded"`
- `AudioImportProcessor` 导入完成入队时：`source = "iphone_imported"`
- Watch `VaultUploader.enqueueUpload()` 默认 `source = "watch"`（已是如此）

### 3. 录音列表 UI 增强

在 `iPhoneRecordingsView` 中增加上传状态展示：

**3.1 全局上传状态条（列表顶部）**

当有待上传任务时，在列表顶部显示固定状态条：

```
┌─────────────────────────────────┐
│ ⬆ 上传中 2/5  ·  128 KB/s      │
│ ████████░░░░░░░  53%            │
└─────────────────────────────────┘
```

- 显示：当前文件名、已上传/总数、实时速度、进度条
- 网络不可用时显示"离线，等待网络..."
- Wi-Fi Only 蜂窝下显示"等待 Wi-Fi..."（可手动放行）
- 全部上传完成后自动隐藏

**3.2 每条录音的上传状态图标**

在 session row 右侧展示上传状态：

| 状态 | 图标 | 颜色 |
|------|------|------|
| 待上传 | `arrow.up.circle` | gray |
| 上传中 | `arrow.up.circle.fill` + 旋转 | blue |
| 已上传 | `checkmark.circle.fill` | green |
| 上传失败 | `exclamationmark.circle.fill` | red（点击重试） |

**3.3 上传状态数据流**

- `iPhoneVaultUploader` 通过 `@Published` 属性暴露队列状态
- `iPhoneRecordingsView` 通过 `@ObservedObject` 订阅 uploader 的变化
- 每条 session 的上传状态通过匹配 fileName 从 uploader 队列和本地元数据获取

### 4. 数据流总览

```
录音完成 / 导入完成
    ↓
iPhoneVaultUploader.enqueueUpload(source: "iphone_recorded" | "iphone_imported")
    ↓
持久化到 iphone_upload_queue.json
    ↓
processQueue() 按 FIFO 顺序处理
    ↓
┌─ init (获取 upload_id)
│  ↓
├─ chunk × N (512KB, CRC32, 断点续传)
│  ↓
├─ complete (文件 CRC32 校验)
│  ↓
└─ finalize (最后一个 segment 触发)
    ↓
更新本地状态 → UI 刷新
```

## 不涉及的改动

- **Vault 服务端**：`source` 字段已为任意字符串，无需改动
- **Watch 端**：Watch VaultUploader 保持不变
- **Router**：不涉及

## 任务拆分

1. **升级 PendingiPhoneUpload 数据模型** — 增加 userId、uploadId、uploadedChunks 等字段，向后兼容旧队列文件
2. **实现分块断点上传流程** — init → chunk → complete → finalize，CRC32 校验
3. **实现 Vault 地址解析** — 复用 AuthManager endpoint 逻辑，LAN 探测
4. **实现 Wi-Fi Only + 网络监控增强** — 蜂窝暂停、手动放行、网络恢复重试
5. **实现 userId 绑定校验** — 账号切换清理、上传用户匹配
6. **实现 syncUploadStatus** — 服务端对账、状态修复
7. **source 字段对接** — 录音传 `iphone_recorded`、导入传 `iphone_imported`
8. **UI：全局上传状态条** — 进度、速度、文件名、队列统计
9. **UI：session 行上传状态图标** — pending/uploading/uploaded/failed 四态图标
10. **后台上传支持** — BGTaskScheduler 注册 + URLSession background configuration
