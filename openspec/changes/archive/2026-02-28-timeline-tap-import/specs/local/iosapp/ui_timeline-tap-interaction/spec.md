# spec.local.iosapp.ui_timeline-tap-interaction

> Timeline 点击/拖动交互逻辑 — CurrentTimeIndicator 作为可移动游标，点击跳转 + 拖动定位 + 弹出内联操作菜单

## Dependencies

- `spec.local.iosapp.ui_timeline`
- `spec.local.iosapp.inf_calendar-reader`

## ADDED Requirements

### Requirement: CurrentTimeIndicator 可交互定位
iOS App Timeline SHALL 支持通过点击和拖动 CurrentTimeIndicator 来定位时间点。

#### Scenario: 点击时间线跳转 indicator
- **WHEN** 用户点击时间线任意位置
- **THEN** CurrentTimeIndicator MUST 以动画（easeOut 0.2s）跳转到点击位置
- **THEN** 跳转完成后 MUST 根据命中检测结果触发对应操作

#### Scenario: 拖动 indicator 定位
- **WHEN** 用户在 CurrentTimeIndicator 上发起拖动手势（minimumDistance: 4pt）
- **THEN** indicator MUST 实时跟随手指移动，更新显示的时间
- **THEN** 拖动过程中 indicator MUST 显示拖动态视觉反馈（badge 微放大 1.15x，红线加粗为 2px）
- **THEN** indicator 位置 MUST 限制在 0:00 到 23:59 范围内

#### Scenario: 拖动结束弹出菜单
- **WHEN** 用户松手结束拖动
- **THEN** indicator MUST 停留在松手位置
- **THEN** MUST 在该位置弹出内联操作菜单

#### Scenario: indicator 位置保持
- **WHEN** indicator 被点击或拖动到新位置后
- **THEN** indicator MUST 保持在该位置，不自动回弹到当前时间
- **WHEN** 用户切换日期
- **THEN** indicator 位置 MUST 重置（当天回到实时时间，非当天回到 10:00 默认位置）

#### Scenario: 拖动手势优先级
- **WHEN** indicator 的拖动手势与 ScrollView 滚动手势冲突
- **THEN** indicator 的拖动手势 MUST 使用 highPriorityGesture 优先响应
- **THEN** indicator 的触摸热区 MUST 为 44pt 高度（满足 Apple HIG 最小触摸目标）

### Requirement: 时间线点击命中检测
iOS App Timeline SHALL 支持点击交互，通过透明覆盖层捕获点击事件，根据 y 坐标换算时间点并按优先级判断命中目标。

#### Scenario: 坐标到时间的换算
- **WHEN** 用户点击时间线区域
- **THEN** MUST 根据点击的 y 坐标和 `pixelsPerMinute` 换算出对应的时间点（分钟精度）

#### Scenario: 命中优先级判断
- **WHEN** 换算出点击时间点后
- **THEN** MUST 按以下优先级依次检测命中：
  1. 对话块（`segments` 中 `convId != nil` 且时间范围包含该时间点）
  2. 日程块（`calendarEvents` 中时间范围包含该时间点）
  3. 时间块（以上均未命中，即空白区域）
- **THEN** 命中第一个匹配后 MUST 立即停止检测，不继续向下查找

#### Scenario: 健康数据块和录音块不响应
- **WHEN** 点击位置在心率、步数、睡眠覆盖层或录音色块区域
- **THEN** 这些图层 MUST 保持 `allowsHitTesting(false)`，不参与命中检测
- **THEN** 点击 MUST 穿透到透明覆盖层进行命中判断

### Requirement: 对话块点击响应
iOS App Timeline SHALL 在点击对话块时触发对应操作（本次为 TODO 占位）。

#### Scenario: 点击对话块
- **WHEN** 命中检测结果为对话块（segment 的 convId 不为空）
- **THEN** 本次版本 MUST 不做任何响应（TODO，未来实现）

### Requirement: 日程块点击响应
iOS App Timeline SHALL 在点击日程块时弹出 mock 提示菜单。

#### Scenario: 点击日程块
- **WHEN** 命中检测结果为日程块（CalendarEvent）
- **THEN** MUST 弹出提示菜单，显示日程标题和"日程详情 - 即将支持"的 mock 提示
- **THEN** 菜单 MUST 可通过点击外部区域或取消按钮关闭

### Requirement: 时间块点击响应 — 内联操作菜单
iOS App Timeline SHALL 在点击空白时间区域时弹出内联操作菜单（TimelineActionMenu）。

#### Scenario: 点击空白时间区域
- **WHEN** 命中检测结果为时间块（空白区域）
- **THEN** MUST 在 CurrentTimeIndicator 附近弹出内联操作菜单（非系统 confirmationDialog）
- **THEN** 菜单 MUST 包含两个选项："导入录音"和"导入对话字幕"

#### Scenario: 菜单位置自适应
- **WHEN** indicator 位于时间线上半区（0:00-12:00）
- **THEN** 菜单 MUST 显示在 indicator 下方
- **WHEN** indicator 位于时间线下半区（12:00-23:59）
- **THEN** 菜单 MUST 显示在 indicator 上方

#### Scenario: 菜单弹出动画
- **WHEN** 菜单弹出
- **THEN** MUST 使用 spring 动画（response 0.25, dampingFraction 0.8）
- **THEN** MUST 带 scale（0.85）+ opacity 过渡效果
- **THEN** scale 锚点 MUST 根据菜单方向自适应（上方展开用 .bottom，下方展开用 .top）

#### Scenario: 菜单样式
- **THEN** 菜单 MUST 为竖排列表样式，宽度 200pt
- **THEN** 每行 MUST 包含 16pt 蓝色图标 + 16pt 白色文字，行内 padding 14pt
- **THEN** 背景 MUST 使用 ultraThinMaterial 毛玻璃效果 + 阴影

#### Scenario: 菜单关闭
- **WHEN** 用户点击菜单外区域
- **THEN** 菜单 MUST 以 easeOut 0.2s 动画关闭
- **WHEN** 用户选择菜单选项
- **THEN** 菜单 MUST 以 easeOut 0.15s 动画关闭，然后触发对应操作

#### Scenario: 选择导入录音
- **WHEN** 用户在操作菜单中选择"导入录音"
- **THEN** MUST 弹出导入录音 sheet，开始时间默认为 indicator 位置对应的取整时间

#### Scenario: 选择导入对话字幕
- **WHEN** 用户在操作菜单中选择"导入对话字幕"
- **THEN** MUST 弹出导入对话字幕 sheet，开始时间默认为 indicator 位置对应的取整时间

### Requirement: 点击时间取整
iOS App Timeline SHALL 将点击位置换算的时间取整到最近的整点或半点。

#### Scenario: 时间取整规则
- **WHEN** 点击位置换算出的时间为 HH:00 到 HH:29
- **THEN** 默认开始时间 MUST 取整为 HH:00
- **WHEN** 点击位置换算出的时间为 HH:30 到 HH:59
- **THEN** 默认开始时间 MUST 取整为 HH:30
