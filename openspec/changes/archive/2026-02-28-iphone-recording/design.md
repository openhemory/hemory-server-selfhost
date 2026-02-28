## Context

iOS App 已有基础录音服务 `AudioRecordingService`（actor，简单的 start/stop/cancel），但 HomeView 的麦克风按钮未接入，仅 toggle 一个 bool 显示 mock 录音卡片。Watch App 已有完整的录音架构（RecordingViewModel ~1800 行），经过生产验证，包含会话分段、ADTS 格式、中断恢复、启动修复、上传等完整链路。

本设计将 Watch App 的录音架构移植到 iPhone，适配 iOS 平台特性。

关键约束：
- Watch App 的 `ADTSVerificationService`、`Recording` 模型目前仅在 Watch target 中
- iOS 后台录音使用 `AVAudioSession` 后台音频模式，不需要 `ExtendedRuntimeSession`
- `audio/iphone/` 目录已被导入功能使用，录音文件需与导入文件共存
- Watch 的 `VaultUploader` 依赖 `WatchAuthManager`，iOS 端需要适配认证层

## Goals / Non-Goals

**Goals:**
- iPhone 端具备完整录音能力：开始/暂停/恢复/停止，后台录音
- 30 分钟自动分段，ADTS 格式，与 Watch 完全一致的文件规范
- 音频中断自动恢复（来电、Siri 等）
- 启动时孤儿文件修复
- 录音完成后自动入队上传到 Vault
- HomeView 麦克风按钮接入真实录音，录音卡片显示实时数据

**Non-Goals:**
- Watch 与 iPhone 同时录音的设备协调（后续通过 WatchConnectivity 实现）
- 录音调度（定时自动录音）— Watch 专属功能，iPhone 不需要
- M4A 格式兼容 — iPhone 端从未产生过 M4A 临时文件，无需 M4ARepairService
- 录音列表视图重构 — 仅更名和扩展现有 `iPhoneImportedFilesView`，不做大改

## Decisions

### D1: 新建 iPhoneRecordingViewModel 而非扩展 AudioRecordingService

**选择**: 新建 `iPhoneRecordingViewModel`（ObservableObject），废弃 `AudioRecordingService`

**理由**:
- `AudioRecordingService` 是 actor，不适合直接驱动 SwiftUI（`@Published` 需要 ObservableObject）
- Watch 的 `RecordingViewModel` 是 `NSObject + ObservableObject + AVAudioRecorderDelegate`，这个模式在 iOS 上同样适用
- 功能差距太大（缺少分段、中断恢复、启动修复等），扩展不如重写清晰

**替代方案**: 将 AudioRecordingService 改为 ObservableObject 并逐步添加功能 — 但 actor 到 class 的改造加上大量新增逻辑，实际上等于重写，不如直接新建。

### D2: 代码共享策略 — Xcode Target Membership

**选择**: 通过 Xcode target membership 将共享文件同时添加到 Watch 和 iOS target

**共享文件**:
- `ADTSVerificationService.swift` — ADTS 帧解析与文件修复，纯 Foundation，无平台依赖
- `Recording.swift`（模型部分）— `Recording` 结构体、`RecordingSessionMetadata`、文件名解析逻辑

**理由**:
- 这些文件无平台特定 API（不依赖 WatchKit 或 UIKit）
- Target membership 是最简单的共享方式，无需创建 framework
- 文件数量少（2 个），维护成本低

**替代方案**: 创建 Shared framework — 过度工程化，当前仅 2 个文件需要共享。

### D3: iOS 后台录音 — 标准 AVAudioSession 后台模式

**选择**: 使用 `AVAudioSession.Category.playAndRecord` + `UIBackgroundModes: audio`

**理由**:
- iOS 后台音频模式允许无限时长录音，只要音频会话保持活跃
- 不需要 Watch 的 `ExtendedRuntimeSession`（1 小时限制 + 续期逻辑）
- Info.plist 已声明 `UIBackgroundModes: audio`
- 大幅简化了后台录音的复杂度

**影响**: `iPhoneRecordingViewModel` 不需要 `ExtendedRuntimeManager` 相关代码，30 分钟切分纯粹是为了控制文件大小和上传粒度。

### D4: 上传服务 — 复制 VaultUploader 并适配 iOS 认证

**选择**: 从 Watch 的 `VaultUploader` 复制核心上传逻辑，创建 `iPhoneVaultUploader`，替换认证层

**理由**:
- Watch 的 `VaultUploader` 依赖 `WatchAuthManager`（Watch 专属的 Keychain + WatchConnectivity 认证）
- iOS 端有自己的认证服务（通过 AppState 或 KeychainService 获取 token）
- 上传协议（init → chunk → complete）、分块大小（256KB）、CRC32 校验、LAN 优先探测等核心逻辑完全一致
- 复制后仅需替换 token 获取和 endpoint 发现的调用

**替代方案**: 提取公共上传协议到 Shared — 认证层差异较大，抽象收益不高，后续可重构。

### D5: 录音卡片 — 独立 View 组件

**选择**: 新建 `RecordingCardView`，从 HomeView 中提取录音卡片为独立组件

**理由**:
- 现有 mock 录音卡片内联在 HomeView 中（~20 行），真实版本需要波形、控制按钮、中断警告等，代码量显著增加
- 独立组件便于测试和复用
- HomeView 已经很长（~500 行），不宜继续膨胀

### D6: 中断恢复 — 复用 Watch 模式 + iOS 增强

**选择**: 复用 Watch 的中断恢复模式（麦克风空闲检测 → 自动新建子录音），同时利用 iOS 的 `.ended` + `.shouldResume` 回调

**理由**:
- iOS 的 `AVAudioSession.interruptionNotification` 在中断结束时会发送 `.ended` 类型通知，且 options 可能包含 `.shouldResume`
- Watch 上这个回调不可靠（后台限制），所以 Watch 用了主动轮询麦克风的方案
- iPhone 上两种方案并行：优先响应 `.ended` + `.shouldResume` 立即恢复，同时保留麦克风轮询作为兜底

### D7: 启动修复延迟 — 3 秒

**选择**: App 启动后延迟 3 秒执行 `fixOrphanedRecordings()`

**理由**:
- Watch 用 5 秒延迟是因为 watchOS UI 渲染更慢
- iPhone 性能更好，3 秒足够避免与 UI 初始化竞争
- 延迟期间设置 `isInitialized = false`，防止其他操作干扰

### D8: 录音/导入来源标识 — source 字段

**选择**: 在 `iPhoneRecordingSessionMetadata` 和 `ImportedSessionMetadata` 中各添加 `source: String?` 字段

**理由**:
- 录制和导入的 JSON schema 高度相似，仅靠解码器顺序或文件名模式无法可靠区分
- 之前尝试过的方案（先解码 `iPhoneRecordingSessionMetadata` 再回退到 `ImportedSessionMetadata`、检查 `originalFileName`/`processingStatus` 字段）在边界情况下都会误判
- 显式 `source` 字段是最可靠的区分方式，且向后兼容（`Optional`，旧数据为 `nil` 时回退到启发式检测）

**值**:
- `iPhoneRecordingSessionMetadata.source` 默认 `"recorded"`
- `ImportedSessionMetadata.source` 默认 `"imported"`

**兼容性**: 旧 JSON 无 `source` 字段时，统一列表回退到检查 `originalFileName`/`processingStatus` 字段，再回退到录制格式解码。

## Risks / Trade-offs

**[Risk] 录音文件与导入文件共存在同一目录可能造成混淆**
→ Mitigation: 文件名格式严格区分 — 录音 `yyyyMMdd_HHmmss.aac`，导入 `import_*.m4a` 或 `recording_*.m4a`。列表视图通过文件名模式匹配分类。

**[Risk] VaultUploader 代码复制导致维护成本**
→ Mitigation: 核心上传协议（分块、CRC32、重试）逻辑稳定，短期内不会频繁变更。中期可提取公共协议层。

**[Risk] Watch 和 iPhone 同时录音产生重复数据**
→ Mitigation: 初期不处理，两端独立录音独立上传。Vault 端通过 `convId` 前缀（`conv_` + 时间戳）天然区分。后续通过 WatchConnectivity 协调。

**[Risk] iOS 后台录音被系统终止**
→ Mitigation: ADTS 格式确保即使被终止也能恢复已录制内容。启动修复逻辑自动处理孤儿文件。实际上 iOS 后台音频模式很稳定，被终止的概率极低。

**[Trade-off] 不创建 Shared framework**
→ 当前仅 2 个文件需要共享，target membership 足够。如果后续共享文件增多（>5 个），应考虑提取 framework。

## Open Questions

1. ~~**录音列表视图的导入/录音混合排序**~~ — **已解决**: 创建了 `iPhoneRecordingsView` 统一列表，使用 `UnifiedSession` 模型抽象录制和导入会话。通过 JSON 中的 `source` 字段（`"recorded"` / `"imported"`）区分来源，按 `sessionStartTime` 倒序排列。

2. **iPhone 录音的 convId 命名** — Watch 用 `conv_yyyyMMdd_HHmmss`，iPhone 是否需要加设备前缀（如 `conv_iphone_yyyyMMdd_HHmmss`）以便 Vault 端区分来源？还是通过上传时的 `device_source` 字段区分？
