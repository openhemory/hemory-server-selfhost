## Context

当前 Watch App 录音浏览界面存在三个问题：
1. 录音列表无上传状态展示，用户无法判断哪些录音已上传到 Vault
2. 播放详情页的子录音切换按钮状态逻辑有 bug（`canGoPrevious`/`canGoNext` 计算错误），且切换时不会自动播放新子录音
3. 播放详情页右下角原本预留给 iPhone 同步功能的位置空置，无法展示上传状态或手动触发重传

现有架构：
- `VaultUploader.shared` 管理上传队列，`pendingUploads: [PendingUpload]` 存储待上传文件
- `RecordingViewModel` 管理录音分组（`RecordingGroup`），每个 group 包含主录音 + 子录音数组
- `MemoriesListView` 展示录音列表，`AuraPlaybackDetailView` 展示播放详情
- `VaultUploader` 已是 `ObservableObject`，有 `@Published` 属性可触发 UI 更新

## Goals / Non-Goals

**Goals:**
- 在录音列表和详情页展示 Vault 上传状态（已上传/待上传）
- 修复子录音切换按钮的 disabled 状态判断逻辑
- 切换子录音时，如果正在播放则自动播放新子录音
- 详情页右下角支持手动触发重传（待上传状态下）
- 上传状态实时更新，无需手动刷新

**Non-Goals:**
- 不改变上传队列的核心逻辑（重试、指数退避等）
- 不涉及 iPhone 同步功能（已移除）
- 不改变录音分组逻辑（主录音 + 子录音聚合）

## Decisions

### Decision 1: VaultUploader 新增公开 API 查询上传状态

**选择**: 在 `VaultUploader` 中新增两个公开方法：
```swift
func isUploadPending(fileName: String) -> Bool
func retryUpload(fileName: String)
```

**理由**:
- `pendingUploads` 是私有数组，UI 层无法直接访问
- 通过 fileName 查询比暴露整个队列更安全
- `isUploadPending` 遍历 `pendingUploads`，匹配 `fileName` 即可
- `retryUpload` 将文件重新加入队列（幂等去重已有保障）

**替代方案**: 暴露 `pendingUploads` 为 `@Published` 属性
- 缺点：UI 层需要理解 `PendingUpload` 结构和 `deduplicationKey` 逻辑，耦合度高

### Decision 2: RecordingViewModel 暴露上传状态查询方法

**选择**: 在 `RecordingViewModel` 中新增：
```swift
func isRecordingUploaded(_ recording: Recording) -> Bool {
    !VaultUploader.shared.isUploadPending(fileName: recording.fileName)
}
```

**理由**:
- ViewModel 是 UI 和业务逻辑的桥梁，适合封装状态查询
- 列表和详情页都通过 `RecordingViewModel` 访问数据，统一入口
- 未来如果上传状态逻辑变复杂（如增加"上传中"状态），只需改 ViewModel

**替代方案**: View 直接调用 `VaultUploader.shared.isUploadPending`
- 缺点：View 层直接依赖 VaultUploader，违反 MVVM 分层

### Decision 3: 列表行上传状态用圆形进度条 + SF Symbol 图标

**选择**: 
- 上传中：圆形进度条显示当前录音下所有子录音的上传总进度（已上传子录音数 / 总子录音数）
- 已上传：`checkmark.circle.fill`（绿色）
- 待上传（队列中但未开始）：`arrow.up.circle`（橙色）

**理由**:
- 圆形进度条直观展示上传进度，用户可清晰了解完成度
- 进度计算基于子录音粒度：遍历 `group.allRecordings`，统计不在 `pendingUploads` 中的数量
- 已上传用绿色对勾，符合用户对"完成"的视觉预期
- SF Symbol 与 Watch UI 风格一致，颜色区分增强识别度

**替代方案**: 只用图标不显示进度
- 缺点：用户无法了解上传进度，只能看到"待上传"或"已上传"二元状态

### Decision 4: 修复切换按钮状态逻辑

**当前 bug**:
```swift
var canGoPrevious: Bool {
    currentSegmentIndex > 0
}
var canGoNext: Bool {
    currentSegmentIndex < allRecordings.count - 1
}
```
这个逻辑是正确的，但 UI 层可能没有正确绑定 `disabled` 状态。

**修复方案**: 确保按钮的 `.disabled()` modifier 正确绑定：
```swift
.disabled(!canGoPrevious)
.disabled(!canGoNext)
```

**理由**:
- 逻辑本身没问题，问题在于 UI 绑定
- 检查 `AuraPlaybackControls` 的按钮定义，确保 `disabled` 参数传递正确

### Decision 5: 切换子录音时自动播放

**选择**: 在 `onPreviousSegment` 和 `onNextSegment` 闭包中：
```swift
onPreviousSegment: {
    if canGoPrevious {
        let wasPlaying = player.isPlaying
        player.stop()
        currentSegmentIndex -= 1
        if wasPlaying {
            player.play(url: currentRecordingURL)
        }
    }
}
```

**理由**:
- 保存切换前的播放状态（`wasPlaying`）
- 切换后根据状态决定是否自动播放
- 用户体验更流畅，无需重新点击播放按钮

**替代方案**: 切换后总是自动播放
- 缺点：用户在暂停状态下切换会被强制播放，体验不佳

### Decision 6: 详情页右下角上传状态交互

**选择**: 
- 上传中：显示圆形进度条 + 当前子录音上传进度百分比，不可点击
- 已上传：显示 `checkmark.circle.fill`（绿色），不可点击
- 待上传：显示 `arrow.up.circle` + "Pending"，点击触发 `VaultUploader.shared.retryUpload(fileName)`

**理由**:
- 右下角原本是删除按钮的对称位置，适合放置状态指示器
- 圆形进度条显示当前录音组的上传总进度（与列表行一致的计算逻辑）
- 已上传用绿色对勾，视觉上明确表示完成状态
- 待上传状态可点击，给用户手动控制权（网络问题时有用）

**替代方案**: 右下角只显示状态，不支持点击
- 缺点：用户无法手动触发重传，遇到上传卡住时只能等待

## Risks / Trade-offs

### Risk 1: VaultUploader 队列变化时 UI 不更新
**风险**: `VaultUploader.pendingUploads` 变化时，列表和详情页的上传状态图标不刷新

**缓解**: 
- `VaultUploader` 已是 `ObservableObject`，确保 `pendingUploads` 标记为 `@Published`
- 如果当前是私有数组，改为 `@Published private(set) var pendingUploads`
- View 层通过 `@ObservedObject var uploader = VaultUploader.shared` 订阅变化

### Risk 2: 频繁查询 pendingUploads 影响性能
**风险**: 列表每一行都调用 `isUploadPending`，遍历队列可能影响滚动性能

**缓解**:
- `pendingUploads` 通常只有几十条，遍历开销可忽略
- 如果未来队列变大，可在 VaultUploader 中维护 `Set<String>` 缓存 fileName，O(1) 查询

### Risk 3: 切换子录音时播放器状态不一致
**风险**: 切换时 `player.stop()` 和 `player.play()` 之间有延迟，UI 显示播放但实际未播放

**缓解**:
- 在 `player.play()` 前确保 `currentRecordingURL` 已更新
- 使用 `DispatchQueue.main.async` 确保 UI 更新在主线程完成

### Risk 4: 手动重传可能重复入队
**风险**: 用户多次点击"Pending"状态，导致同一文件多次入队

**缓解**:
- `VaultUploader.enqueueUpload` 已有幂等去重逻辑（基于 `deduplicationKey`）
- 重复调用只会更新已有条目，不会重复入队

## Open Questions

1. **上传状态颜色值**：
   - 已上传：`.green`（系统绿色，符合"完成"的通用视觉语言）
   - 待上传：`.orange`（系统橙色）
   - 进度条：`.blue`（系统蓝色，表示进行中）

2. **详情页右下角布局**：上传状态指示器的具体位置和大小？
   - 建议：与左下角删除按钮对称，使用 `AuraCornerButton` 样式保持一致
   - 进度条直径约 24pt，与按钮图标大小一致

3. **"Pending" 状态点击后的视觉反馈**：是否需要 loading 动画或 toast 提示？
   - 建议：点击后显示短暂的触觉反馈（`WKInterfaceDevice.current().play(.click)`），无需额外 UI

4. **进度条更新频率**：VaultUploader 队列变化时是否需要节流？
   - 建议：依赖 `@Published` 自动更新，SwiftUI 已有内置优化，无需额外节流
