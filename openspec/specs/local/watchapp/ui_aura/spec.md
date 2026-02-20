# Aura 主界面

> spec.local.watchapp.ui_aura

## Purpose

定义 BreathingAuraView 主界面的布局与集成规范，包括顶部电池指示器、底部上传指示器的叠加显示。

## Requirements

### Requirement: BreathingAuraView 集成电池指示器
BreathingAuraView MUST 在顶部中间位置叠加 BatteryIndicatorView 组件，显示电池电量状态。

#### Scenario: 非录音状态显示电池指示器
- **WHEN** 用户在主界面且未录音
- **THEN** 顶部中间显示 BatteryIndicatorView（距顶部 22pt）
- **AND** 指示器不遮挡时钟表盘和底部文字

#### Scenario: 录音状态显示电池指示器
- **WHEN** 用户在主界面且正在录音
- **THEN** 顶部中间仍然显示 BatteryIndicatorView
- **AND** 指示器不干扰光晕动画和录音交互

#### Scenario: 指示器不干扰现有手势
- **WHEN** 用户在主界面执行长按（停止录音）、上滑（进入列表）或 Digital Crown 旋转
- **THEN** 指示器不拦截这些手势
- **AND** 所有现有交互行为保持不变

### Requirement: BreathingAuraView 集成上传状态指示器
BreathingAuraView MUST 在底部居中叠加 UploadIndicatorView 组件，显示录音上传状态，与顶部电池指示器形成对称布局。

#### Scenario: 非录音状态显示上传指示器
- **WHEN** 用户在主界面且未录音
- **THEN** 底部居中显示 UploadIndicatorView（距底部 8pt）
- **AND** 指示器不遮挡底部 "HEMORY" 品牌文字

#### Scenario: 录音状态显示上传指示器
- **WHEN** 用户在主界面且正在录音
- **THEN** 底部居中仍然显示 UploadIndicatorView
- **AND** 指示器不遮挡底部时长文字和 "Hold 2s to stop" 提示

#### Scenario: 上传指示器不干扰现有手势
- **WHEN** 用户在主界面执行长按（停止录音）、上滑（进入列表）或 Digital Crown 旋转
- **THEN** 指示器不拦截这些手势
- **AND** 所有现有交互行为保持不变

### Requirement: 指示器仅在主界面显示
BatteryIndicatorView 和 UploadIndicatorView MUST 仅在 BreathingAuraView（主界面）显示，切换到其他页面时自动隐藏。

#### Scenario: 切换到录音列表时隐藏
- **WHEN** 用户上滑从主界面切换到录音列表（MemoriesListView）
- **THEN** 两个指示器随 BreathingAuraView 一起消失
- **AND** 返回主界面时指示器重新显示
