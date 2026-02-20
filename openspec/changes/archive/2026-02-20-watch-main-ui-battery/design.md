## Context

当前 BreathingAuraView 在顶部显示 AuraStatusDot 呼吸灯，用于指示录音状态。ClockFaceView 在录音时显示数字秒数（HH:MM:SS 格式）。这两个设计在实际使用中存在问题：

1. 呼吸灯占据顶部空间但信息价值有限（录音状态已通过光晕和底部文字体现）
2. 用户无法直观了解手表电池还能支持多久录音
3. 录音时数字秒数与模拟秒针重复，增加视觉干扰

现有架构：
- BreathingAuraView 是主界面容器，包含 ClockFaceView 和 AuraGlowOverlay
- ClockFaceView 使用 TimelineView 每秒/每分钟刷新，根据 isRecording 参数控制显示内容
- RecordingViewModel 持有录音状态和时长数据

## Goals / Non-Goals

**Goals:**
- 移除顶部呼吸灯，释放空间用于电池信息显示
- 新增电池容量条组件，按小时刻度显示剩余可录音时长
- 实现电量消耗动态计算逻辑，基于历史录音数据估算每小时消耗
- 录音时隐藏数字秒数显示，保留模拟秒针和时分针

**Non-Goals:**
- 不改变现有录音逻辑和状态管理
- 不修改 ClockFaceView 的模拟表盘设计（仅调整数字显示）
- 不实现精确的电池电量监控（使用估算逻辑即可）
- 不改变底部时长显示和操作提示

## Decisions

### Decision 1: 电池容量条设计为独立组件
**选择**: 创建 BatteryIndicatorView 作为独立 SwiftUI 组件，在 BreathingAuraView 顶部叠加显示

**理由**:
- 职责分离：电池显示逻辑与录音界面解耦
- 可复用：未来可在其他界面使用
- 易测试：独立组件便于预览和调试

**备选方案**: 直接在 BreathingAuraView 内部实现
- 缺点：代码耦合度高，难以维护

### Decision 2: 电量消耗采用简化估算模型
**选择**: 基于 WKInterfaceDevice.current().batteryLevel 和固定的录音功耗系数估算剩余时长

**理由**:
- 简单可行：避免复杂的机器学习或历史数据分析
- 足够准确：录音功耗相对稳定，固定系数可提供合理估算
- 快速实现：无需额外数据存储和计算框架

**备选方案**: 基于历史录音数据动态学习功耗
- 缺点：需要持久化存储、复杂计算逻辑、冷启动问题

**估算公式**:
```
剩余录音时长(小时) = 当前电量百分比 × 满电录音时长 / 100
满电录音时长 = 假设值（如 8 小时，可根据实测调整）
```

### Decision 3: 容量条采用分段式设计
**选择**: 容量条分为多个小格，每格代表 1 小时录音时长，用颜色区分电量状态

**理由**:
- 直观易读：用户一眼看出还能录几小时
- 视觉清晰：分段设计比连续进度条更易识别
- 状态提示：颜色变化（绿→黄→红）提供电量预警

**设计规格**:
- 每格宽度：screenSize * 0.08
- 格间距：2pt
- 颜色规则：>4h 绿色，2-4h 黄色，<2h 红色
- 位置：顶部居中，y 偏移 30pt（原呼吸灯位置）

### Decision 4: 数字秒数仅在非录音时显示
**选择**: 修改 ClockFaceContent，当 showSeconds=true 且非录音时才显示数字秒数

**理由**:
- 减少干扰：录音时用户关注底部时长，不需要重复的秒数显示
- 保留功能：非录音时仍可查看完整时间（包括秒数）
- 最小改动：仅调整条件判断，不影响其他逻辑

**实现**:
```swift
// ClockFaceContent 中
if showSeconds && !isRecording {
    Text(String(format: "%02d", second))
        .font(.system(size: screenSize * 0.08, weight: .light, design: .monospaced))
        .foregroundColor(AuraTheme.lavender.opacity(0.5))
}
```

## Risks / Trade-offs

**[Risk]** 电量估算不准确，用户实际录音时长与显示不符
→ **Mitigation**: 提供设置项允许用户校准"满电录音时长"参数，初始值保守估计（如 6 小时）

**[Risk]** 容量条在小屏幕手表上显示过于拥挤
→ **Mitigation**: 使用响应式设计，根据 screenSize 动态调整格数和尺寸，最小显示 4 格

**[Risk]** 移除呼吸灯后录音状态不够明显
→ **Mitigation**: 保留现有光晕动画和底部文字提示，录音状态仍有多重视觉反馈

**[Trade-off]** 简化估算模型牺牲精度换取实现速度
→ 可接受：用户需要的是大致时长（够不够录 1 小时），不需要精确到分钟
