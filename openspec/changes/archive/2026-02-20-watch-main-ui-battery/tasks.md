## 1. 移除呼吸灯组件

- [x] 1.1 从 BreathingAuraView.swift 中删除 AuraStatusDot 组件定义
- [x] 1.2 从 BreathingAuraView body 中移除 AuraStatusDot 的调用和布局代码
- [x] 1.3 验证移除后主界面顶部空间已释放

## 2. 创建电池容量指示器组件

- [x] 2.1 创建 BatteryIndicatorView.swift 文件
- [x] 2.2 实现电量获取逻辑（WKInterfaceDevice.current().batteryLevel）
- [x] 2.3 实现剩余时长计算逻辑（当前电量 × 满电录音时长 / 100）
- [x] 2.4 实现分段式容量条 UI（每格代表 1 小时）
- [x] 2.5 实现颜色状态逻辑（>4h 绿色，2-4h 黄色，<2h 红色）
- [x] 2.6 实现响应式布局（每格宽度 screenSize × 0.08，格间距 2pt）
- [x] 2.7 添加每分钟自动更新电量的 Timer 逻辑

## 3. 集成电池指示器到主界面

- [x] 3.1 在 BreathingAuraView 顶部叠加 BatteryIndicatorView
- [x] 3.2 设置容量条位置（顶部居中，y 偏移 30pt）
- [x] 3.3 验证容量条不遮挡时钟表盘和底部文字
- [x] 3.4 验证容量条不干扰现有手势（长按、上滑、Digital Crown）

## 4. 修改时钟显示逻辑

- [x] 4.1 修改 ClockFaceView.swift 中的 ClockFaceContent
- [x] 4.2 添加 isRecording 参数传递到 ClockFaceContent
- [x] 4.3 修改数字秒数显示条件（仅在 showSeconds && !isRecording 时显示）
- [x] 4.4 添加淡入淡出动画（0.3 秒过渡）

## 5. 测试与验证

- [x] 5.1 测试不同电量下容量条显示正确（绿/黄/红色）
- [x] 5.2 测试容量条在不同屏幕尺寸手表上显示正常
- [x] 5.3 测试录音时数字秒数隐藏，非录音时显示
- [x] 5.4 测试录音状态切换时动画平滑
- [x] 5.5 测试切换到录音列表时容量条隐藏
- [x] 5.6 测试电量更新逻辑每分钟刷新一次
