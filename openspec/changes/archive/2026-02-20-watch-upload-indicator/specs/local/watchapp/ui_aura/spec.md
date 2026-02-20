# Aura 主界面 - 上传指示器集成

> spec.local.watchapp.ui_aura (delta)

## ADDED Requirements

### Requirement: BreathingAuraView 集成上传状态指示器
BreathingAuraView MUST 在左下角叠加 UploadIndicatorView 组件，显示录音上传状态。

#### Scenario: 非录音状态显示指示器
- **WHEN** 用户在主界面且未录音
- **THEN** 左下角显示 UploadIndicatorView
- **AND** 指示器不遮挡底部 "HEMORY" 品牌文字

#### Scenario: 录音状态显示指示器
- **WHEN** 用户在主界面且正在录音
- **THEN** 左下角仍然显示 UploadIndicatorView
- **AND** 指示器不遮挡底部时长文字和 "Hold 2s to stop" 提示

#### Scenario: 指示器不干扰现有手势
- **WHEN** 用户在主界面执行长按（停止录音）、上滑（进入列表）或 Digital Crown 旋转
- **THEN** 指示器不拦截这些手势
- **AND** 所有现有交互行为保持不变

### Requirement: 指示器仅在主界面显示
UploadIndicatorView MUST 仅在 BreathingAuraView（主界面）显示，切换到其他页面时自动隐藏。

#### Scenario: 切换到录音列表时隐藏
- **WHEN** 用户上滑从主界面切换到录音列表（MemoriesListView）
- **THEN** 指示器随 BreathingAuraView 一起消失
- **AND** 返回主界面时指示器重新显示
