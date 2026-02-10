# spec.local.watchapp.ui_aura (delta)

> 录音时长始终可见

## ADDED Requirements

### Requirement: 录音时始终显示录音时长
录音进行时（isRecording && !isPaused），界面底部区域 MUST 始终显示当前录音时长，替代 "HEMORY" 品牌名。

#### Scenario: 单分段录音时显示时长
- **WHEN** 用户开始录音且当前为第一个分段（currentSegmentIndex == 0）
- **THEN** 底部区域显示格式为 MM:SS 的录音时长（超过1小时显示 H:MM:SS），替代 "HEMORY" 品牌名

#### Scenario: 多分段录音时显示总时长和分段信息
- **WHEN** 用户正在录音且当前分段索引大于 0（currentSegmentIndex > 0）
- **THEN** 底部区域显示总录音时长（较大字体）和当前分段编号及时长（较小字体）

#### Scenario: 录音停止后恢复品牌名
- **WHEN** 用户停止录音
- **THEN** 底部区域恢复显示 "HEMORY" 品牌名

### Requirement: 长按停止时叠加提示
录音中长按准备停止时，MUST 在时长显示下方叠加 "Hold 2s to stop" 提示。

#### Scenario: 长按时显示停止提示
- **WHEN** 用户在录音中长按屏幕触发 isPreparingToStop
- **THEN** 底部区域显示录音时长，并在下方显示 "Hold 2s to stop" 提示文字

#### Scenario: 短按后仅显示时长
- **WHEN** 用户在录音中短按屏幕后松手
- **THEN** 底部区域继续显示录音时长，短暂显示 "Hold 2s to stop" 提示后隐藏提示，但时长保持可见
