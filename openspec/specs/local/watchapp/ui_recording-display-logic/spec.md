# Recording Display Logic

> spec.local.watchapp.ui_recording-display-logic

## Purpose

定义录音列表与详情页的显示逻辑，包括主录音聚合展示、子录音切换播放等交互规范。

## Requirements

### Requirement: 列表仅显示主录音并聚合展示
录音列表 MUST 仅展示主录音条目，并将其对应的子录音时长与数量聚合显示为主录音的总时长与子录音数量。

#### Scenario: 主录音存在多个子录音时聚合显示
- **WHEN** 系统检测到某主录音关联 3 个子录音
- **THEN** 列表中仅显示 1 条主录音记录，且总时长为 3 个子录音时长之和、子录音数量显示为 3

### Requirement: 断点恢复录音以子录音方式计入聚合
当录音中断后恢复时，系统 MUST 将恢复部分视为该主录音的新增子录音，并在列表聚合时计入时长与数量。

#### Scenario: 录音中断后恢复产生新的子录音
- **WHEN** 某主录音已有 2 个子录音且发生中断后恢复
- **THEN** 列表聚合显示子录音数量为 3，且总时长包含恢复后的子录音时长

### Requirement: 详情页支持子录音切换与播放
录音详情页 MUST 提供上一个/下一个按钮以切换当前子录音，并且播放按钮 MUST 播放当前子录音。

#### Scenario: 切换到上一个子录音并播放
- **WHEN** 用户在详情页点击"上一个"切换到前一子录音后点击播放
- **THEN** 系统播放被切换到的子录音文件

### Requirement: 子录音顺序一致且可确定
子录音在列表聚合与详情页切换中 MUST 使用一致且可确定的顺序（例如基于子录音序号或时间顺序）。

#### Scenario: 列表与详情页使用相同顺序
- **WHEN** 某主录音有 3 个子录音并在详情页依次切换
- **THEN** 详情页的子录音顺序与列表聚合所依据的顺序一致

## MODIFIED Requirements

### Requirement: 录音列表不显示同步状态
录音列表 MUST NOT 显示任何与 iPhone 同步相关的状态图标或文字，但 MUST 显示 Vault 上传状态指示器。

#### Scenario: 列表条目无同步图标但有上传状态
- **WHEN** 用户查看录音列表
- **THEN** 每条录音显示时间、时长、子录音数量、上传状态指示器
- **THEN** MUST NOT 显示与 iPhone 同步相关的 checkmark 或 arrow 图标

### Requirement: 播放详情页无同步功能
播放详情页 MUST NOT 包含同步按钮、同步进度环或任何与 iPhone 同步相关的 UI 元素。

#### Scenario: 详情页中心按钮为纯播放
- **WHEN** 用户打开录音详情页
- **THEN** 中心按钮 MUST 仅用于播放/暂停当前子录音
- **THEN** MUST NOT 显示同步进度环或同步状态文字

### Requirement: 录音时隐藏数字秒数显示
ClockFaceView MUST 在录音工作状态时隐藏数字秒数文本，仅保留时分针和模拟秒针。

#### Scenario: 录音时不显示数字秒数
- **WHEN** 用户正在录音且 ClockFaceView 的 isRecording 参数为 true
- **THEN** ClockFaceContent 不渲染数字秒数文本（HH:MM:SS 中的秒数部分）
- **AND** 保留数字时分显示和模拟秒针

#### Scenario: 非录音时显示完整时间
- **WHEN** 用户未录音且 ClockFaceView 的 isRecording 参数为 false
- **THEN** ClockFaceContent 显示完整数字时间（包括秒数）
- **AND** 所有指针正常显示

#### Scenario: 录音状态切换时平滑过渡
- **WHEN** 用户开始或停止录音导致 isRecording 状态变化
- **THEN** 数字秒数的显示/隐藏使用淡入淡出动画
- **AND** 过渡时长为 0.3 秒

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
