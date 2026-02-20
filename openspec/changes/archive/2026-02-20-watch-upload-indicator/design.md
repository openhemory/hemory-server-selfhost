## Context

Watch 主界面（BreathingAuraView）当前只显示录音状态和时长，用户无法直观了解录音文件的上传状态。现有的上传状态显示分散在录音列表（MemoriesListView）和详情页（UploadStatusView），用户需要导航到这些页面才能查看。

本设计在主界面左下角添加一个轻量级的 3 方块指示器，提供上传状态的即时可见性，无需离开主界面。

**Current State**:
- `UploadIndicatorView.swift` 已创建基础组件（3 方块布局 + 颜色逻辑）
- `VaultUploader.shared` 提供实时上传状态（`pendingSegments`, `uploadedSegments`, `currentUploadFileName`）
- `RecordingViewModel` 管理录音组和上传失败状态

**Constraints**:
- Watch 屏幕空间有限，指示器必须小巧且不干扰主界面
- 不能影响现有的录音交互（长按停止、Digital Crown 旋转）
- 必须与 Aura 主题视觉风格一致

## Goals / Non-Goals

**Goals:**
- 在主界面提供上传状态的即时可见性（成功/失败/进度）
- 使用 3 方块红绿灯设计，简洁直观
- 实时响应上传状态变化，无需手动刷新
- 与现有 Aura 主题视觉风格融合

**Non-Goals:**
- 不提供详细的上传进度百分比或速度（详情页已有）
- 不支持点击交互（仅作为状态指示器）
- 不替代录音列表和详情页的完整上传状态显示

## Decisions

### Decision 1: 叠加层位置 - 左下角固定定位

**Rationale**: 
- 左下角是 Watch 界面的"安全区"，不会与中央的 Aura 动画或顶部状态点冲突
- 底部已有时长显示，左下角可以与之形成视觉平衡
- 用户视线自然从中央向下扫描，左下角容易被注意到

**Alternatives Considered**:
- 右下角：与未来可能的其他控件冲突（如设置按钮）
- 顶部：与状态点冲突，且用户注意力集中在中央 Aura
- 中央叠加：干扰主要录音界面

### Decision 2: 3 方块映射逻辑 - 基于总任务进度

**Rationale**:
- 3 个方块代表整体进度的三等分（0-33%, 34-66%, 67-100%）
- 使用 `ceil(progress * 3)` 确保有任何进度时至少显示 1 个绿块
- 无任务时显示 3 个绿块（表示"一切正常"）

**Implementation**:
```swift
let total = uploader.pendingSegments + uploader.uploadedSegments
guard total > 0 else { return 3 } // 无任务时全绿
let progress = Double(uploader.uploadedSegments) / Double(total)
return Int(ceil(progress * 3))
```

**Alternatives Considered**:
- 每个方块代表固定数量的任务：不灵活，任务数量变化时不适用
- 显示精确百分比：占用空间大，与简洁设计理念冲突

### Decision 3: 失败状态优先级 - 全红覆盖

**Rationale**:
- 失败状态是最需要用户注意的，必须立即可见
- 当任何录音组有失败状态时，3 个方块全部显示红色
- 用户看到红色后会进入录音列表查看详情并重试

**Implementation**:
```swift
private var hasFailed: Bool {
    viewModel.recordingGroups.contains { group in
        group.allRecordings.contains { $0.uploadStatus == .failed }
    }
}
```

### Decision 4: 集成方式 - ZStack 叠加在 BreathingAuraView

**Rationale**:
- 使用 ZStack 在 BreathingAuraView 内部叠加，避免修改 WatchMainView 的复杂导航逻辑
- 指示器只在主界面（currentPage == .main）显示，切换到录音列表时自动隐藏
- 使用 `.overlay()` 或 ZStack 底层叠加，确保不影响现有手势识别

**Integration Point**:
在 `BreathingAuraView.swift` 的 `body` 中，在最外层 ZStack 添加：
```swift
// Upload indicator at bottom-left
VStack {
    Spacer()
    HStack {
        UploadIndicatorView(viewModel: viewModel)
            .padding(.leading, 12)
            .padding(.bottom, 8)
        Spacer()
    }
}
```

**Alternatives Considered**:
- 在 WatchMainView 添加：需要处理页面切换逻辑，增加复杂度
- 作为独立悬浮窗：Watch 不支持系统级悬浮窗

### Decision 5: 动画效果 - 上传中方块闪烁

**Rationale**:
- 当前正在上传时，对应进度的方块降低透明度（0.6）表示"进行中"
- 简单的透明度变化，不增加 GPU 负担
- 与 Aura 主题的呼吸动画风格一致

**Implementation**:
```swift
private func blockOpacity(for index: Int) -> Double {
    if hasFailed { return 0.9 }
    if isUploading && index == progressBlocks - 1 {
        return 0.6 // 当前上传中的方块
    }
    if index < progressBlocks { return 0.9 }
    return 0.3 // 未完成的方块
}
```

## Risks / Trade-offs

**[Risk] 指示器可能被底部时长文字遮挡**
→ **Mitigation**: 将指示器放在时长文字左侧，保持足够间距（padding: 12pt）

**[Risk] 3 方块粒度不够精确，用户可能误解进度**
→ **Mitigation**: 这是设计取舍，主界面只提供粗略状态，详细进度在录音列表查看。文档中明确说明这是"状态指示器"而非"进度条"

**[Risk] 失败状态全红可能过于激进，用户焦虑**
→ **Mitigation**: 失败是需要立即处理的异常状态，红色警示是合理的。用户可以进入详情页重试

**[Risk] 无任务时显示全绿可能让用户困惑（"什么是绿色？"）**
→ **Mitigation**: 无任务时全绿表示"系统正常"，这是常见的状态指示器设计模式（如网络连接指示灯）

**[Trade-off] 不支持点击交互**
- **Why**: 保持组件简单，避免与现有手势冲突。用户可以通过上滑进入录音列表查看详情
- **Impact**: 用户需要额外一步操作才能查看详细状态，但这符合"主界面简洁，详情页完整"的设计原则

## Migration Plan

**Phase 1: 组件集成**
1. 在 `BreathingAuraView.swift` 添加 `UploadIndicatorView` 叠加层
2. 确保指示器在录音和非录音状态下都正确显示
3. 测试与现有手势（长按、Digital Crown、上滑）的兼容性

**Phase 2: 视觉调优**
1. 调整指示器位置和大小，确保不遮挡时长文字
2. 验证在不同录音状态下的视觉效果（录音中、暂停、停止）
3. 确认与 Aura 主题颜色的一致性

**Phase 3: 状态测试**
1. 测试无任务、部分上传、全部上传、失败等各种状态
2. 验证实时更新（VaultUploader 状态变化时自动刷新）
3. 测试边界情况（网络中断、快速切换状态）

**Rollback Strategy**:
- 如果指示器影响主界面交互，可以快速移除叠加层代码
- `UploadIndicatorView.swift` 是独立组件，移除不影响其他功能

## Open Questions

- **Q**: 是否需要在录音列表页面也显示相同的指示器？
  - **A**: 暂不需要，录音列表已有详细的上传状态显示

- **Q**: 是否需要支持点击指示器跳转到上传详情？
  - **A**: 暂不支持，保持组件简单。用户可以通过上滑进入录音列表
