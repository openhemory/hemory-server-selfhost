## 1. Vault 端：新增音频上传 API

- [x] 1.1 在 `vault/src/hemory_vault/ingest/models.py` 新增 `IngestAudioRequest` 和 `IngestAudioResponse` 模型
- [x] 1.2 在 `vault/src/hemory_vault/ingest/api.py` 新增 `POST /ingest/audio` 端点，接收 multipart/form-data（file + metadata），使用 JWT 认证
- [x] 1.3 实现音频文件存储逻辑：写入 `{user_id}/conversations/{conv_id}/audio/segment_{index}.m4a`
- [x] 1.4 实现幂等性：同一 conv_id + segment_index 重复上传时覆盖文件并返回 200
- [x] 1.5 为 `/ingest/audio` 编写单元测试

## 2. Watch App：新建 VaultUploader

- [x] 2.1 新建 `VaultUploader.swift`，定义基本结构（单例、@Published 状态属性、PendingUpload 模型）
- [x] 2.2 实现 HTTP multipart/form-data 上传方法，调用 Vault `/ingest/audio`
- [x] 2.3 实现 JWT token 管理：从 AuthManager 获取 token，过期前自动刷新，401 时刷新重试
- [x] 2.4 实现离线队列：持久化到 `pending_uploads.json`，App 启动时加载
- [x] 2.5 实现失败重试：指数退避（1s~512s），最多 10 次，区分可恢复/不可恢复错误
- [x] 2.6 实现幂等去重：以 conv_id + segment_index 为 key，队列中同一 key 只保留一项
- [x] 2.7 实现网络状态监控：NWPathMonitor，网络恢复时自动处理队列
- [x] 2.8 实现上传前文件校验：文件不存在或大小为 0 时跳过并记录日志

## 3. Watch App：统一 30 分钟分段逻辑

- [x] 3.1 将 `RecordingViewModel.maxRecordingDurationSeconds` 从 `55 * 60` 改为 `30 * 60`
- [x] 3.2 移除 `setupAzureUploadCallback()` 和 `splitAndUploadSegment()` 方法
- [x] 3.3 修改 `autoSplitRecording()`：切分后将已完成文件加入 VaultUploader 上传队列
- [x] 3.4 修改 `finalizeRecording()`：将 Azure 上传调用替换为 VaultUploader 上传调用
- [x] 3.5 修改 `stopRecordingForInterruption()`：中断时将当前文件加入 VaultUploader 上传队列
- [x] 3.6 修改 `stopRecording()`：用户停止时将最后一段加入 VaultUploader 上传队列

## 4. Watch App：移除 Azure 相关代码

- [x] 4.1 删除 `AzureBlobUploader.swift` 文件
- [x] 4.2 从 `RecordingViewModel` 移除所有 `AzureBlobUploader` 引用（`setupAzureUploadCallback`、`startStreamingUpload`、`stopStreamingUpload`、`uploadSegmentFile`）
- [x] 4.3 从 Xcode project 中移除 `AzureBlobUploader.swift` 的文件引用，替换为 `VaultUploader.swift`
- [x] 4.4 移除 `uploadSegmentIndex` 和 snapshot 相关逻辑（`uploadSnapshotsDirectory`、snapshot 文件复制）
- [x] 4.5 搜索并清理项目中所有残留的 Azure 引用（import、注释、日志标签）

## 5. 更新 Recording 模型和注释

- [x] 5.1 更新 `Recording.swift` 文件注释：将 "55分钟自动切分" 改为 "30分钟自动分段"
- [x] 5.2 更新 `RecordingViewModel` 中的日志和注释，反映新的分段逻辑

## 6. 新增录音会话元数据文件

- [x] 6.1 在 `Recording.swift` 新增 `RecordingSessionMetadata` 和 `SegmentMetadata` 模型，定义元数据文件结构
- [x] 6.2 在 `StorageManager.swift` 新增元数据文件路径方法：`metadataURL(for baseName: String) -> URL`
- [x] 6.3 在 `StorageManager.swift` 新增元数据读写方法：`readMetadata()` 和 `writeMetadata()`
- [x] 6.4 在 `RecordingViewModel.startRecording()` 中：主录音创建时生成元数据文件，写入 sessionStartTime 和第一个 segment（status="recording"）
- [x] 6.5 在 `RecordingViewModel.autoSplitRecording()` 中：子录音创建时追加新 segment 到元数据文件（status="recording"）
- [x] 6.6 在 `RecordingViewModel.finalizeRecording()` 中：更新当前 segment 的 duration、fileSize、status="completed"
- [x] 6.7 在 `RecordingViewModel.stopRecordingForInterruption()` 中：更新当前 segment 的 status="interrupted"
- [x] 6.8 在 `RecordingManager.delete()` 中：删除录音时同时删除对应的元数据文件

## 7. 验证和测试

- [x] 7.1 验证正常录音流程：开始 → 30 分钟自动切分 → 子录音继续 → 停止
- [x] 7.2 验证异常中断流程：中断 → 保存 → 恢复 → 新建子录音
- [x] 7.3 验证上传流程：文件完成 → 加入队列 → 上传到 Vault → 成功
- [x] 7.4 验证离线场景：离线录音 → 文件加入队列 → 网络恢复 → 自动上传
- [x] 7.5 验证幂等性：同一文件重复上传不产生重复数据
- [x] 7.6 Xcode 编译通过，无 Azure 相关编译错误
- [x] 7.7 验证元数据文件生成：主录音创建时生成 JSON 文件，包含 sessionStartTime
- [x] 7.8 验证元数据文件更新：子录音创建时追加 segment，完成时更新 duration/fileSize
- [x] 7.9 验证元数据文件删除：删除录音时同时删除元数据文件
