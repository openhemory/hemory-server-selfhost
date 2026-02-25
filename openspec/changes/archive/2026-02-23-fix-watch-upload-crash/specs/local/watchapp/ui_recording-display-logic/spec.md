# Recording Display Logic — Delta Spec

> spec.local.watchapp.ui_recording-display-logic

## ADDED Requirements

### Requirement: 录音列表懒加载
录音列表 MUST 支持分页懒加载，首次仅渲染最近的 N 条录音组，避免一次性渲染大量条目导致性能问题。

#### Scenario: 首次加载显示最近 10 条
- **WHEN** 用户打开 MemoriesListView
- **THEN** MUST 仅渲染最近的 10 条录音组
- **THEN** MUST 在列表底部显示剩余未加载的录音数量

#### Scenario: 点击"加载更多"按钮
- **WHEN** 用户点击列表底部的 "Load More" 按钮
- **THEN** MUST 额外加载 10 条录音组
- **THEN** MUST 更新剩余未加载数量
- **THEN** 如果所有录音已加载完毕，MUST 隐藏 "Load More" 按钮

#### Scenario: 删除录音后保持当前显示数量
- **WHEN** 用户删除某个录音组
- **THEN** 显示的录音数量 MUST 保持不变（如果总数允许）
- **THEN** 自动从未加载的录音中补充显示

#### Scenario: 每页加载数量可配置
- **WHEN** 系统初始化 MemoriesListView
- **THEN** 首次加载数量默认为 10 条
- **THEN** 每次"加载更多"的增量默认为 10 条
- **THEN** 这些数值 SHOULD 可通过常量配置调整
