# spec.local.watchapp.ui_playback

> 播放功能：进度环、播放控制、分段导航、自动连播

## ADDED Requirements

### Requirement: 子录音切换按钮状态正确反映可用性
上一个/下一个子录音切换按钮 MUST 根据当前子录音索引和总子录音数量正确设置 disabled 状态。

#### Scenario: 第一个子录音时上一个按钮禁用
- **WHEN** 用户在详情页查看第一个子录音（索引 0）
- **THEN** 上一个按钮 MUST 处于 disabled 状态
- **THEN** 下一个按钮 MUST 处于 enabled 状态（如果存在多个子录音）

#### Scenario: 最后一个子录音时下一个按钮禁用
- **WHEN** 用户在详情页查看最后一个子录音
- **THEN** 下一个按钮 MUST 处于 disabled 状态
- **THEN** 上一个按钮 MUST 处于 enabled 状态

#### Scenario: 只有一个子录音时两个按钮均禁用
- **WHEN** 录音组仅包含一个子录音
- **THEN** 上一个和下一个按钮 MUST 均处于 disabled 状态

### Requirement: 切换子录音时自动播放
当用户切换到上一个或下一个子录音时，如果当前正在播放，系统 MUST 自动播放切换后的子录音。

#### Scenario: 播放中切换到下一个子录音自动播放
- **WHEN** 用户正在播放某子录音且点击下一个按钮
- **THEN** 系统停止当前播放，切换到下一个子录音，并自动开始播放

#### Scenario: 暂停状态切换子录音不自动播放
- **WHEN** 用户在暂停状态下点击上一个或下一个按钮
- **THEN** 系统切换到对应子录音但保持暂停状态

### Requirement: 切换按钮响应即时
用户点击上一个或下一个按钮后，系统 MUST 立即响应，无明显延迟。

#### Scenario: 点击切换按钮立即更新 UI
- **WHEN** 用户点击下一个按钮
- **THEN** 详情页的子录音索引、文件名、时长等信息 MUST 在 100ms 内更新

### Requirement: 详情页右下角显示上传状态
播放详情页右下角 MUST 显示当前子录音的 Vault 上传状态，替代原有的 iPhone 同步相关 UI。

#### Scenario: 右下角显示当前子录音上传状态
- **WHEN** 用户在详情页查看某子录音
- **THEN** 右下角显示该子录音的上传状态（已上传或待上传）
- **THEN** MUST NOT 显示同步按钮或同步进度环

#### Scenario: 待上传状态可点击触发重传
- **WHEN** 右下角显示待上传状态且用户点击该区域
- **THEN** 系统触发该子录音的重新上传
