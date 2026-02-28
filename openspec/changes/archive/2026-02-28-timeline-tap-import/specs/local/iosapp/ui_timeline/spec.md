# spec.local.iosapp.ui_timeline

> Delta spec: 为时间线视图增加点击/拖动交互支持，CurrentTimeIndicator 全日期显示

## MODIFIED Requirements

### Requirement: 时间线图层叠加顺序
iOS App 时间线视图 SHALL 按固定顺序叠加各图层（ZStack 从底到顶），并在顶部增加点击交互层和内联操作菜单。

#### Scenario: 图层顺序
- **WHEN** 时间线视图渲染
- **THEN** 第 1 层（最底）MUST 为 Hour Grid（24 小时网格行）
- **THEN** 第 2 层 MUST 为 Sleep Overlay（睡眠块，红色透明）
- **THEN** 第 3 层 MUST 为 Segment Color Blocks（录音段色块）
- **THEN** 第 4 层 MUST 为 Cross-Midnight Blocks（前一天跨夜录音块）
- **THEN** 第 5 层 MUST 为 Calendar Overlay（日历事件叠加）
- **THEN** 第 6 层 MUST 为 Tap Interaction Overlay（透明点击交互层，捕获用户点击并移动 indicator）
- **THEN** 第 7 层 MUST 为 Current Time Indicator（时间指针，所有日期均显示，可拖动，zIndex=10）
- **THEN** 第 8 层（最顶）MUST 为 TimelineActionMenu（内联操作菜单，仅在触发时显示，zIndex=20）

### Requirement: CurrentTimeIndicator 全日期显示
iOS App 时间线视图 SHALL 在所有日期显示 CurrentTimeIndicator，不再限于当天。

#### Scenario: 当天显示
- **WHEN** 查看当天时间线
- **THEN** CurrentTimeIndicator MUST 默认定位在当前实时时间

#### Scenario: 非当天显示
- **WHEN** 查看非当天时间线
- **THEN** CurrentTimeIndicator MUST 默认定位在 10:00

#### Scenario: 切换日期重置
- **WHEN** 用户切换日期
- **THEN** indicator 位置 MUST 重置为该日期的默认位置

### Requirement: Segment 交互
iOS App 时间线视图 SHALL 支持点击 segment 查看详情。

#### Scenario: 点击已处理的 segment
- **WHEN** 用户点击 status=processed 的 segment
- **THEN** MUST 导航到对应的 conversation 详情页（通过 conv_id）

#### Scenario: 点击未处理的 segment
- **WHEN** 用户点击 status=uploaded 的 segment
- **THEN** MUST 显示提示"录音正在处理中，请稍后查看"

#### Scenario: 点击失败的 segment
- **WHEN** 用户点击 status=failed 的 segment
- **THEN** MUST 显示错误信息和"重试"按钮

#### Scenario: 点击空白时间区域
- **WHEN** 用户点击时间线上未被对话块或日程块覆盖的空白区域
- **THEN** CurrentTimeIndicator MUST 先跳转到该位置
- **THEN** MUST 在 indicator 附近弹出内联操作菜单（导入录音 / 导入对话字幕）

#### Scenario: 点击日程块区域
- **WHEN** 用户点击时间线上被日历事件覆盖的区域
- **THEN** CurrentTimeIndicator MUST 先跳转到该位置
- **THEN** MUST 弹出日程相关的提示菜单
