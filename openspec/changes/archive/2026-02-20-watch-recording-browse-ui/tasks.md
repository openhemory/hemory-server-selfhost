## 1. VaultUploader API 扩展

- [x] 1.1 在 VaultUploader 中新增 `isUploadPending(fileName: String) -> Bool` 方法，遍历 pendingUploads 匹配 fileName
- [x] 1.2 在 VaultUploader 中新增 `retryUpload(fileName: String)` 方法，将指定文件重新加入上传队列
- [x] 1.3 确保 VaultUploader.pendingUploads 标记为 `@Published private(set)`，以触发 UI 自动更新
- [x] 1.4 测试 isUploadPending 方法：文件在队列中返回 true，不在队列中返回 false

## 2. RecordingViewModel 状态查询封装

- [x] 2.1 在 RecordingViewModel 中新增 `isRecordingUploaded(_ recording: Recording) -> Bool` 方法
- [x] 2.2 实现逻辑：调用 `!VaultUploader.shared.isUploadPending(fileName: recording.fileName)`
- [x] 2.3 在 RecordingViewModel 中新增 `retryUpload(for recording: Recording)` 方法，调用 VaultUploader.retryUpload

## 3. 录音列表上传状态显示

- [x] 3.1 在 MemoryGroupRow 中订阅 VaultUploader：`@ObservedObject var uploader = VaultUploader.shared`
- [x] 3.2 在 MemoryGroupRow 中计算录音组上传进度：遍历 group.allRecordings，统计不在 pendingUploads 中的子录音数量，计算进度值（已上传数 / 总数）
- [x] 3.3 在列表行右侧添加上传状态指示器：
  - 进度 = 1.0：显示 `checkmark.circle.fill`（`.green`）
  - 0 < 进度 < 1.0：显示圆形进度条（`.blue`，直径约 20pt）
  - 进度 = 0：显示 `arrow.up.circle`（`.orange`）
  - 有失败：显示 `exclamationmark.circle.fill`（`.red`）
- [x] 3.4 实现圆形进度条组件：使用 `Circle().trim(from: 0, to: progress)` + `stroke` 绘制
- [x] 3.5 测试上传状态实时更新：上传完成后进度条自动更新，全部完成后切换为绿色对勾

## 4. 播放详情页切换按钮修复

- [x] 4.1 检查 AuraPlaybackDetailView 中 canGoPrevious 和 canGoNext 的计算逻辑是否正确
- [x] 4.2 检查 AuraPlaybackControls 中上一个/下一个按钮的 `.disabled()` 绑定是否正确传递 canGoPrevious/canGoNext
- [x] 4.3 测试边界情况：第一个子录音时上一个按钮禁用，最后一个子录音时下一个按钮禁用，单个子录音时两个按钮均禁用

## 5. 切换子录音自动播放

- [x] 5.1 修改 AuraPlaybackDetailView 的 onPreviousSegment 闭包：保存 wasPlaying 状态，切换后根据状态决定是否播放
- [x] 5.2 修改 AuraPlaybackDetailView 的 onNextSegment 闭包：保存 wasPlaying 状态，切换后根据状态决定是否播放
- [x] 5.3 确保切换时 currentRecordingURL 在 player.play() 前已更新
- [x] 5.4 测试播放中切换自动播放，暂停状态切换保持暂停

## 6. 详情页右下角上传状态显示

- [x] 6.1 在 AuraPlaybackDetailView 中订阅 VaultUploader：`@ObservedObject var uploader = VaultUploader.shared`
- [x] 6.2 在 AuraPlaybackDetailView 中计算当前录音组上传进度：遍历 group.allRecordings，统计已上传数量
- [x] 6.3 在详情页右下角添加上传状态指示器（与左下角删除按钮对称，使用 AuraCornerButton 样式）：
  - 进度 = 1.0：显示 `checkmark.circle.fill`（`.green`），可点击查看详情
  - 0 < 进度 < 1.0：显示圆形进度条（`.blue`，直径约 24pt），可点击查看详情
  - 进度 = 0：显示 `arrow.up.circle`（`.orange`），可点击查看详情
  - 有失败：显示 `exclamationmark.circle.fill`（`.red`），可点击查看详情
- [x] 6.4 实现待上传状态点击事件：点击任何状态都打开 UploadStatusView 查看详情，用户可在详情页手动重传
- [x] 6.5 测试右下角状态显示：切换子录音时进度条正确更新，点击打开详情页

## 7. 测试与验证

- [x] 7.1 测试录音列表：所有录音正确显示上传状态（绿色对勾/蓝色进度条/橙色上传图标），上传完成后进度条自动更新
- [x] 7.2 测试详情页切换按钮：边界情况下按钮状态正确，切换响应即时（<100ms）
- [x] 7.3 测试自动播放：播放中切换自动播放新子录音，暂停状态切换保持暂停
- [x] 7.4 测试手动重传：点击待上传状态触发整组重传，重复点击不会重复入队
- [x] 7.5 测试实时更新：VaultUploader 队列变化时 UI 自动刷新，进度条平滑更新
- [x] 7.6 测试进度计算准确性：验证进度值 = 已上传子录音数 / 总子录音数，边界情况（0%, 50%, 100%）正确显示
