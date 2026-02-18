## ADDED Requirements

### Requirement: 30 分钟自动分段录音
Watch App MUST 每 30 分钟自动切分录音，生成独立的子录音文件。

#### Scenario: 30 分钟自动切分
- **WHEN** 录音持续时间达到 30 分钟（1800 秒）
- **THEN** MUST 停止当前录音并保存文件
- **THEN** MUST 将已完成的文件加入上传队列
- **THEN** MUST 在 0.5 秒内新建下一个子录音继续录制
- **THEN** 用户感知不到切分中断

#### Scenario: 文件命名规则
- **WHEN** 新录音会话开始
- **THEN** 主文件命名为 `yyyyMMdd_HHmmss.m4a`（不带后缀）
- **THEN** 后续子录音命名为 `yyyyMMdd_HHmmss_01.m4a`、`yyyyMMdd_HHmmss_02.m4a`，依次递增

#### Scenario: 累计时长显示
- **WHEN** 录音进行中发生自动切分
- **THEN** UI 显示的录音时长 MUST 为所有分段的累计时长（`previousSegmentsDuration + elapsedSeconds`）
- **THEN** MUST NOT 在切分时重置显示时长

### Requirement: 异常中断时立即保存
所有异常中断 MUST 立即保存当前录音文件。

#### Scenario: 音频中断时保存
- **WHEN** 录音因音频中断（Siri、电话、闹钟等）被打断
- **THEN** MUST 立即停止录音并保存当前文件
- **THEN** MUST 将文件加入上传队列
- **THEN** MUST 保留会话状态（sessionBaseFileName、sessionSegmentIndex）

#### Scenario: 低电量时保存
- **WHEN** 电池电量降至临界值（≤ 1%）
- **THEN** MUST 立即停止录音并保存当前文件
- **THEN** MUST 将文件加入上传队列

#### Scenario: ExtendedRuntimeSession 过期时保存
- **WHEN** ExtendedRuntimeSession 即将过期
- **THEN** MUST 立即保存当前录音
- **THEN** MUST 将文件加入上传队列
- **THEN** MUST 新建子录音并重新启动 ExtendedRuntimeSession

### Requirement: 中断恢复时新建子录音
异常中断恢复后 MUST 新建下一个子录音继续录制，不覆盖已保存的文件。

#### Scenario: 音频中断恢复
- **WHEN** 音频中断结束且麦克风可用
- **THEN** MUST 递增 sessionSegmentIndex
- **THEN** MUST 新建子录音文件继续录制
- **THEN** MUST 累加 previousSegmentsDuration

#### Scenario: 用户手动恢复
- **WHEN** 用户通过通知或 UI 手动恢复录音
- **THEN** MUST 递增 sessionSegmentIndex
- **THEN** MUST 新建子录音文件继续录制

## MODIFIED Requirements

### Requirement: [TODO]

> 注：原 `app_background-recording` spec 内容为 TODO 占位符，无实际 requirement 需要修改。
> 以上 ADDED Requirements 定义了完整的 30 分钟分段录音行为，替代原有的 55 分钟切分逻辑。
