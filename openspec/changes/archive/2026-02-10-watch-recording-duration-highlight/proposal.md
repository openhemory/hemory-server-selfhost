## Why

当前 Watch App 主界面在录音时，录音时长仅在用户点击或长按准备停止时才显示。用户无法直观地看到当前录音已经进行了多长时间，需要主动交互才能查看。这降低了录音过程中的信息可见性，用户难以掌握录音进度。

## What Changes

- **修改 BreathingAuraView**：录音进行时，始终在界面上突出显示当前录音时长（包括总时长和当前分段时长）
- **优化显示逻辑**：
  - 录音中：始终显示时长，替代 "HEMORY" 品牌名
  - 未录音时：显示 "HEMORY" 品牌名
  - 长按停止时：保持时长显示，叠加 "Hold 2s to stop" 提示
- **保持现有交互**：不改变长按停止、点击开始等现有交互逻辑

## Capabilities

### New Capabilities
<!-- 无新增 capability -->

### Modified Capabilities
- `ui_aura`：修改录音时长显示逻辑，从"仅在交互时显示"改为"录音时始终显示"

## Impact

- **代码影响**：仅修改 `app/Hemory Watch App/Views/BreathingAuraView.swift` 中的显示逻辑
- **UI 影响**：录音时底部区域始终显示时长信息，提升信息可见性
- **用户体验**：用户可以随时看到录音进度，无需额外交互
- **无破坏性变更**：不影响现有录音、停止、暂停等核心功能
