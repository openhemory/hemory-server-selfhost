# Aura 主界面 - 电池指示器集成

> spec.local.watchapp.ui_aura (delta)

## ADDED Requirements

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

### Requirement: 上传指示器保持底部居中
UploadIndicatorView MUST 保持在底部居中位置，与顶部电池指示器形成对称布局。

#### Scenario: 上传指示器居中显示
- **WHEN** 系统渲染主界面
- **THEN** UploadIndicatorView 位于底部水平居中
- **AND** 距离底部 8pt

## REMOVED Requirements

### Requirement: 顶部显示呼吸灯状态指示器
**Reason**: 呼吸灯信息价值有限，录音状态已通过光晕和底部文字体现，顶部空间用于显示更实用的电池信息
**Migration**: 移除 AuraStatusDot 组件及其在 BreathingAuraView 中的调用代码
