## Why

用户在 Watch 主界面无法快速了解录音上传状态，需要进入录音列表或详情页才能查看。在主界面左下角添加一个简洁的 3 方块指示器，让用户一眼看到上传进度和状态（成功/失败），提升状态可见性。

## What Changes

- 在 WatchMainView 主界面左下角添加 3 个横向排列的方块状态指示器
- 方块颜色根据上传状态动态变化：绿色表示成功，红色表示失败，灰色表示待上传
- 指示器显示整体上传进度（已上传任务数 / 总任务数），映射到 3 个方块的填充数量
- 正在上传时，当前进度对应的方块显示闪烁效果
- 指示器从 VaultUploader 和 RecordingViewModel 获取实时状态数据

## Capabilities

### New Capabilities
- `ui_main-upload-indicator`: 主界面上传状态指示器组件，显示 3 方块进度和状态

### Modified Capabilities
- `ui_aura`: 在 Breathing Aura 主界面集成上传指示器（左下角叠加层）

## Impact

**Affected Code**:
- `WatchMainView.swift`: 添加 UploadIndicatorView 叠加层
- `UploadIndicatorView.swift`: 新建 3 方块指示器组件（已创建）
- `BreathingAuraView.swift`: 可能需要调整布局以容纳指示器

**Dependencies**:
- 依赖 `VaultUploader.shared` 的 `pendingSegments`, `uploadedSegments`, `currentUploadFileName` 状态
- 依赖 `RecordingViewModel` 的 `recordingGroups` 判断失败状态

**User Experience**:
- 用户无需离开主界面即可了解上传状态
- 失败状态（红色）立即可见，提示用户采取行动
