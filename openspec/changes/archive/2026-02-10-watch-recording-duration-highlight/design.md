## Context

Watch App 主界面 (`BreathingAuraView`) 采用月球呼吸光环设计，中心是时钟表盘 (`ClockFaceView`)，底部显示品牌名 "HEMORY"。

当前录音时长的显示逻辑：
- **未录音**：底部显示 "HEMORY"
- **录音中 + 用户点击**：底部短暂显示时长 + "Hold 2s to stop"，2秒后隐藏回 "HEMORY"
- **录音中 + 长按准备停止**：底部显示时长 + "Hold 2s to stop"

问题：录音进行时，用户无法直观看到录音时长，必须主动点击才能查看。

## Goals / Non-Goals

**Goals:**
- 录音进行时，始终在界面上突出显示当前录音时长
- 保持现有的视觉风格和交互逻辑
- 多分段录音时同时显示总时长和当前分段信息

**Non-Goals:**
- 不修改 ClockFaceView 时钟表盘本身
- 不改变长按停止、点击开始等交互逻辑
- 不修改录音功能本身

## Decisions

### 决策 1：录音时长显示位置 — 底部区域替代品牌名

**选择**：录音时，底部区域从 "HEMORY" 切换为时长显示

**理由**：
- 底部区域已有时长显示的代码（仅在交互时触发），改动最小
- 不遮挡时钟表盘，保持界面整洁
- 与现有 "Hold 2s to stop" 提示的位置一致，视觉连贯

**替代方案**：
- 在时钟表盘内部显示 → 会遮挡时间信息，视觉冲突
- 在顶部状态点旁边显示 → 空间太小，不够突出

### 决策 2：显示状态简化

**选择**：修改 `BreathingAuraView` 底部区域的条件逻辑

当前逻辑（3 个状态）：
1. `showTooShortHint` → 显示 "Too short, discarded"
2. `isActive && (showStopHint || isPreparingToStop)` → 显示时长 + "Hold 2s to stop"
3. 其他 → 显示 "HEMORY"

修改后逻辑（3 个状态）：
1. `showTooShortHint` → 显示 "Too short, discarded"（不变）
2. `isActive && isPreparingToStop` → 显示时长 + "Hold 2s to stop"（不变）
3. `isActive`（录音中）→ **始终显示时长**（新增）
4. 其他 → 显示 "HEMORY"（不变）

### 决策 3：移除 showStopHint 延迟隐藏逻辑

**选择**：`showStopHint` 状态变量和相关的 `hideHintTask` 延迟逻辑不再需要控制时长显示/隐藏，因为录音时时长始终可见。但保留 `showStopHint` 用于控制 "Hold 2s to stop" 提示文字的显示。

## Risks / Trade-offs

- **[风险] 底部信息过多** → 缓解：非长按状态下只显示时长，不显示 "Hold 2s to stop"，保持简洁
- **[风险] 时长与时钟视觉冲突** → 缓解：时长使用 monospaced 字体 + 较低透明度，与时钟主体区分
