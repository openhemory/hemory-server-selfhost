## Why

录音浏览界面存在三个问题：
1. 录音列表没有上传状态，用户无法知道哪些录音已上传、哪些还在等待上传
2. 播放详情页的上一/下一子录音切换按钮状态逻辑有 bug——按钮可用状态不正确，且切换时如果正在播放不会自动播放新子录音
3. 播放详情页没有上传状态展示，也无法手动触发重新上传

## What Changes

- 录音列表每一行增加上传状态指示：
  - 全部已上传：绿色对勾 ✓
  - 部分已上传：蓝色圆形进度条（显示已上传子录音数 / 总子录音数）
  - 全部待上传：橙色上传图标 ↑
  - 有失败：红色感叹号
- 修复详情页子录音切换按钮的 disabled 状态判断逻辑
- 切换子录音时，如果当前正在播放，自动播放切换后的子录音
- 详情页右下角增加上传状态显示（与列表行一致的进度条/图标），点击可查看详情
- VaultUploader 已有按 fileName 查询上传状态的公开 API
- RecordingViewModel 增加录音组整组重传方法

## Capabilities

### New Capabilities
- `ui_upload-status-display`: 录音列表和详情页的上传状态展示与交互（状态查询、手动重传触发）

### Modified Capabilities
- `ui_recording-display-logic`: 列表行增加上传状态指示器的显示要求
- `ui_playback`: 子录音切换按钮状态修复 + 切换时自动播放 + 右下角上传状态交互

## Impact

- `MemoriesListView.swift` — 列表行增加上传状态图标
- `AuraPlaybackDetailView.swift` — 修复切换按钮逻辑 + 增加上传状态角标
- `RecordingViewModel.swift` — 可能需要暴露上传状态查询方法
- `VaultUploader.swift` — 增加按 fileName 查询是否 pending 的公开方法 + 手动重传 API
