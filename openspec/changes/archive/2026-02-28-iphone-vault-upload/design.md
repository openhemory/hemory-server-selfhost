## Context

iPhone 端已有基础版 `iPhoneVaultUploader`，采用整文件一次性上传，无断点续传、无进度跟踪、无用户绑定。Watch 端 `VaultUploader` 已实现完整的分块断点续传体系（init → chunk → complete → finalize），经过生产验证。

现需将 iPhone 端上传能力对齐 Watch 端，同时增加 source 来源标记和录音列表 UI 状态展示。

**当前架构：**
- Watch 端：`VaultUploader` → Vault `/ingest/audio/*` 系列 API（chunked）
- iPhone 端：`iPhoneVaultUploader` → Vault `/ingest/audio`（单次 multipart POST）
- Vault 服务端：已支持 chunked upload（init/chunk/complete/finalize），`source` 字段为任意字符串

**约束：**
- Vault 服务端不做改动，复用现有 chunked upload API
- Watch 端 VaultUploader 不做改动
- iPhone 端 Auth 使用 `AuthManager`（与 Watch 端的 `WatchAuthManager` 不同）
- iPhone 录音文件存储在 `Documents/Hemory/users/<dir>/audio/iphone/`

## Goals / Non-Goals

**Goals:**
- 将 iPhoneVaultUploader 升级为分块断点续传，确保大文件和弱网环境下的上传可靠性
- 通过 source 字段区分 watch / iphone_recorded / iphone_imported 三种来源
- 在录音列表 UI 展示全局上传队列状态和每条录音的上传状态
- 支持 Wi-Fi Only 模式和后台持续上传

**Non-Goals:**
- 不重构 Watch 端 VaultUploader（已稳定运行）
- 不修改 Vault 服务端 API（已满足需求）
- 不实现跨设备上传队列同步（Watch 和 iPhone 各自独立队列）
- 不实现上传优先级调度（FIFO 即可）

## Decisions

### D1: 复用 Watch 端上传流程，而非抽取公共模块

**选择**：在 `iPhoneVaultUploader` 中重新实现 init → chunk → complete → finalize 流程，参考但不共享 Watch 端代码。

**理由**：
- Watch 和 iPhone 的 Auth 体系不同（WatchAuthManager vs AuthManager），Vault 地址获取方式不同
- Watch 端代码依赖 WatchKit 特有 API（如 WCSession、ExtendedRuntimeSession）
- 两端编译 target 不同，共享代码需要引入 shared framework，增加构建复杂度
- 上传核心逻辑不复杂（~300 行），复制适配的成本低于抽象的收益

**备选**：抽取 `SharedVaultUploader` 到共享 framework → 过度工程化，两端差异大

### D2: 分块大小 512KB

**选择**：iPhone 端使用 512KB 分块（Watch 端 256KB）。

**理由**：
- iPhone 内存充裕（最低 3GB），512KB 不构成压力
- 更大的分块减少 HTTP 请求数，提高吞吐量
- Vault 服务端对 chunk 大小无限制，客户端自行决定

### D3: 上传状态持久化在队列 JSON 中，不在 session metadata 中

**选择**：上传状态（pending/uploaded/failed）存储在 `iphone_upload_queue.json` 的队列项中，session metadata JSON 不增加上传状态字段。

**理由**：
- 上传状态是运行时/传输层概念，不属于录音元数据
- 队列 JSON 已有完整的上传生命周期信息（retryCount、uploadId、uploadedChunks）
- UI 通过查询 uploader 队列状态即可判断每条录音的上传进度
- 已上传的录音不在队列中 → 即为 "uploaded" 状态

**上传状态判定逻辑：**
- 文件在 pending 队列中 + retryCount < max → `uploading` 或 `pending`
- 文件在 pending 队列中 + retryCount >= max → `failed`
- 文件不在 pending 队列中 → `uploaded`（通过 syncUploadStatus 与服务端确认）

### D4: Vault 地址解析复用 AuthManager 的 endpoint

**选择**：通过 `AuthManager` 获取 vault endpoint 列表，实现 LAN 优先 → tunnel fallback 的地址解析。

**理由**：
- iPhone 端的 `AuthManager` 已有 `fetchVaultEndpoints()` 能力（或可从 router 获取）
- LAN 优先可以利用本地网络的低延迟和高带宽
- 与 Watch 端策略一致，用户体验统一

### D5: 后台上传使用 URLSession background configuration

**选择**：使用 `URLSessionConfiguration.background` 创建后台上传 session，结合 `BGTaskScheduler` 注册后台处理任务。

**理由**：
- iOS 原生支持后台 URL session，系统会在 App 挂起后继续传输
- 比单纯依赖 `BGTaskScheduler` 的短时间后台执行窗口更可靠
- 大文件分块上传天然适合后台传输模式

### D6: source 字段值使用下划线分隔的复合标识

**选择**：`iphone_recorded` 和 `iphone_imported` 而非 `iphone-recorded` 或简单的 `iphone`。

**理由**：
- 下划线与现有 `watch` 风格一致（单词级标识）
- 复合标识携带设备+类型两个维度，方便服务端未来按维度筛选
- 比用两个字段（device + type）更简洁，不需要改服务端 schema

## Risks / Trade-offs

**[R1] 队列 JSON 文件损坏导致上传丢失**
→ 缓解：写入使用 `.atomic` 选项；App 启动时 decode 失败则清空队列（文件本身不丢，下次 syncUploadStatus 会重新入队）

**[R2] 后台上传 session 在 App 被系统杀死后丢失进度**
→ 缓解：每个 chunk 上传成功后立即持久化 `uploadedChunks`，App 重启后从断点恢复

**[R3] LAN 探测增加上传启动延迟**
→ 缓解：探测超时 2 秒 + resolved URL 缓存 2 分钟，正常情况下不影响体验

**[R4] 录音列表 UI 频繁刷新影响性能**
→ 缓解：上传进度更新节流（每 3 个 chunk 或进度变化 > 5% 才触发 UI 刷新）；状态图标仅在状态变更时刷新

**[R5] 账号切换后旧用户的上传项残留**
→ 缓解：AuthManager token 刷新通知中检测 userId 变化，批量清除旧用户上传项（与 Watch 端策略一致）
