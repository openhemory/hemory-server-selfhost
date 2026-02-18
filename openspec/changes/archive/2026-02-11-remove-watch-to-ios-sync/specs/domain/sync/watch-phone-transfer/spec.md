# spec.domain.sync.watch-phone-transfer (delta)

> Watch → iPhone 录音文件传输 — 整体移除

## REMOVED Requirements

### Requirement: Auth Token 同步消息协议
**Reason**: Auth Token 同步消息协议已独立定义在 `spec.domain.sync.watch-token-sync` 中，本 spec 中的重复定义不再需要。
**Migration**: 参考 `spec.domain.sync.watch-token-sync`，该 spec 保持不变。

### Requirement: Token 同步触发时机
**Reason**: 同上，已在 `spec.domain.sync.watch-token-sync` 中完整定义。
**Migration**: 无需迁移，`spec.domain.sync.watch-token-sync` 已覆盖。

### Requirement: Watch 录音文件传输到 iPhone
**Reason**: Watch App 已实现 `VaultUploader` 直传 Vault，不再需要通过 iPhone 中转。整条 WatchConnectivity 文件传输链路（`transferFile`、ACK、重试队列）被移除。
**Migration**: 录音上传由 `VaultUploader` 直接完成，无需经过 iPhone。

### Requirement: iPhone 接收并存储 Watch 录音文件
**Reason**: Watch 不再通过 WatchConnectivity 传输录音文件，iPhone 端无需接收。
**Migration**: iOS App 中 `WatchConnectivityService` 的文件接收逻辑、`iWatch` 目录、`recordings_index.json` 均被移除。

### Requirement: SHA-256 ACK 确认机制
**Reason**: 文件传输链路移除后，ACK 确认机制不再需要。
**Migration**: Watch 端 `SyncAckResponse` 和 iOS 端 `SyncAckResponseiOS` 均被删除。

### Requirement: 同步队列与重试策略
**Reason**: 文件传输链路移除后，`SyncQueueManager`（指数退避重试、充电优先、电量检查）不再需要。
**Migration**: `SyncQueue.swift` 和 `SyncLogger.swift` 整文件删除。

### Requirement: 日志同步到 iPhone
**Reason**: Watch 日志通过 WCSession `sendMessage`/`transferUserInfo` 同步到 iPhone 再存入 iCloud 的链路被移除。
**Migration**: Watch 日志仅保留本地存储。如需远程日志，后续可通过 Vault 上传。
