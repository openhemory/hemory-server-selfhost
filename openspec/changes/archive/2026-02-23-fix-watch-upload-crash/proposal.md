## Why

Watch App 在录音过程中频繁崩溃（4 分钟内重启 5 次），日志显示每次都是 `app force-killed, system terminated` 导致孤儿文件。根本原因是并发上传风暴：`syncUploadStatus()` 被多个触发源（scene active、reachability change、force retry）同时调用，导致同一文件被 3 个并行流程同时上传，内存暴涨触发 watchOS OOM kill。同时，10 个已删除文件的"幽灵"上传项每次启动都重试失败，浪费大量资源。

## What Changes

- **并发控制**：为 `syncUploadStatus()` 和 `processQueue()` 添加互斥锁，确保同一文件不会被并发上传
- **上传项清理**：对连续 N 次 `file empty or unreadable` 的项标记为 permanently failed 并从队列移除
- **延迟 auto-record**：deep link 触发录音时，等待 orphan recovery 和初始 sync 完成后再开始
- **节流 sync 调用**：合并短时间内的多个 `syncUploadStatus()` 触发，避免重复执行
- **item 级别去重**：在 `doProcessItem()` 中检查文件是否正在被其他流程上传，避免重复处理
- **录音列表懒加载**：MemoriesListView 首次仅加载最近 10 条录音组，支持"加载更多"分页

## Capabilities

### New Capabilities
- `upload-concurrency-control`: 上传并发控制机制，防止同一文件被多个流程同时上传
- `upload-queue-cleanup`: 自动清理无效上传项（文件不存在、连续失败）的机制
- `sync-throttle`: syncUploadStatus 调用节流，避免短时间内重复执行

### Modified Capabilities
- `inf_vault-audio-upload`: 修改上传队列处理逻辑，添加并发控制、item 级别去重、失败清理机制
- `app_background-recording`: 修改 auto-record 触发时机，延迟到 orphan recovery 完成后
- `ui_recording-display-logic`: 录音列表添加懒加载分页，首次仅显示最近 10 条

## Impact

**受影响代码**：
- `app/Hemory Watch App/Services/VaultUploader.swift`: 核心修改，添加并发控制、队列清理、节流逻辑
- `app/Hemory Watch App/ViewModels/RecordingViewModel.swift`: 修改 auto-record 触发时机
- `app/Hemory Watch App/HemoryWatchApp.swift`: 修改 scene active 时的 sync 触发逻辑
- `app/Hemory Watch App/Views/MemoriesListView.swift`: 录音列表懒加载分页

**API 变更**：无破坏性变更，仅内部实现优化

**依赖**：无新增依赖

**风险**：
- 并发控制可能影响上传吞吐量（通过串行化上传），但 Watch 网络带宽有限，串行上传更稳定
- 清理逻辑需要谨慎设计阈值，避免误删可恢复的失败项
