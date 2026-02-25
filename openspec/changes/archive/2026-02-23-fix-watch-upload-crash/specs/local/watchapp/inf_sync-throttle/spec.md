# Sync Throttle

> spec.local.watchapp.inf.sync-throttle

## Purpose

对 VaultUploader.syncUploadStatus() 的调用进行节流，避免短时间内多个触发源（scene active、reachability change、force retry）重复执行导致资源浪费。

## ADDED Requirements

### Requirement: syncUploadStatus 最小调用间隔
VaultUploader.syncUploadStatus() MUST 强制最小调用间隔，短时间内的重复调用被跳过。

#### Scenario: 间隔内调用被跳过
- **WHEN** syncUploadStatus() 被调用且距上次成功执行不足 5 秒
- **THEN** MUST 立即返回，不执行任何 sync 逻辑
- **THEN** MUST 记录 debug 日志 "syncUploadStatus throttled — last sync {N}s ago"

#### Scenario: 超过间隔正常执行
- **WHEN** syncUploadStatus() 被调用且距上次成功执行已超过 5 秒
- **THEN** MUST 正常执行 sync 逻辑
- **THEN** MUST 在执行完成后更新 lastSyncTime

#### Scenario: 首次调用不受节流限制
- **WHEN** App 启动后首次调用 syncUploadStatus()（lastSyncTime 为 nil）
- **THEN** MUST 正常执行，不受节流限制

### Requirement: scene active 触发合并
App 进入前台时的 syncUploadStatus() + forceRetryAll() 调用 MUST 作为单一流程执行，避免重复触发。

#### Scenario: scene active 触发一次 sync
- **WHEN** scenePhase 变为 .active
- **THEN** MUST 调用 syncUploadStatus()（受节流保护）
- **THEN** MUST 在 syncUploadStatus() 完成后调用 forceRetryAll()
- **THEN** MUST NOT 因多次 scene active 事件（如 deep link 导致的连续 active）重复执行

#### Scenario: reachability change 与 scene active 合并
- **WHEN** reachability 变为 true 且同时 scenePhase 变为 .active
- **THEN** 节流机制 MUST 确保 syncUploadStatus() 只执行一次
- **THEN** 第二个触发源的调用 MUST 被节流跳过
