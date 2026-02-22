## Context

当前 Watch App 的录音中断恢复流程依赖用户手动交互：

1. **中断发生**：Siri、电话、闹钟等触发 `AVAudioSession.interruptionNotification`
2. **保存当前录音**：调用 `stopRecordingForInterruption()` 保存文件并保留会话状态
3. **显示警告弹窗**：`showInterruptionWarning = true`，UI 显示 `SciFiWarningOverlay`
4. **麦克风检测**：启动 `micCheckTimer`，每秒检查麦克风是否可用
5. **等待用户操作**：
   - 麦克风空闲 5 秒后，调用 `handleMicBecameAvailable()`
   - 检查 `showInterruptionWarning` 为 true 才恢复
   - 用户必须点击弹窗的"Resume"按钮或通知才能触发 `dismissWarningAndResume()`
6. **失败回退**：如果自动恢复失败 3 次，发送通知等待用户点击

**问题**：
- 弹窗阻塞自动恢复流程，用户必须手动点击
- 5 秒空闲检测时间已验证稳定，但配合手动点击导致用户感知延迟
- 通知回退功能失效：当自动恢复彻底失败时，用户无法收到通知来手动恢复
- 当前代码已有 `handleMicBecameAvailable()` 检查 `showInterruptionWarning` 并调用 `dismissWarningAndResume()`，但需要确保逻辑正确

**约束**：
- watchOS ExtendedRuntimeSession 有时间限制（通常 30 分钟）
- AVAudioSession 激活可能失败（错误码 560557684），需要重试
- 必须保留用户可配置的自动恢复开关（`autoResumeAfterInterruption`）
- 不可恢复的中断（低电量、存储满）仍需显示警告

## Goals / Non-Goals

**Goals:**
- 中断后显示弹窗，但麦克风可用后自动触发恢复（等同于用户点击恢复按钮）
- 失败后持续重试，提高恢复成功率
- 修复通知回退功能：重试超过阈值后确保通知发送，作为最后保障
- 保持后台 ExtendedRuntimeSession 活跃，确保检测和重试正常工作
- 保留用户可配置的自动恢复开关
- 保持 5 秒麦克风空闲检测时间，确保稳定性

**Non-Goals:**
- 不修改录音文件格式或存储逻辑
- 不改变不可恢复中断（低电量、存储满）的处理方式
- 不移除 `SciFiWarningOverlay` UI 组件（保留用于不可恢复中断）
- 不修改上传队列或 Vault 集成逻辑

## Decisions

### Decision 1: 保留弹窗，麦克风可用后自动触发恢复

**选择**：中断发生后显示 `showInterruptionWarning` 弹窗，麦克风可用后自动调用 `dismissWarningAndResume()`。

**理由**：
- 保留弹窗让用户知道中断发生，提供视觉反馈
- 自动调用 `dismissWarningAndResume()` 等同于用户点击恢复按钮，无需用户手动交互
- 当前代码已有 `handleMicBecameAvailable()` 检查 `showInterruptionWarning` 并调用 `dismissWarningAndResume()`，逻辑基本正确
- 只需确保该流程正常工作，并修复通知回退功能

**替代方案**：
- 完全移除弹窗：用户无法感知中断发生，可能造成困惑
- 保留弹窗但不自动恢复：当前实现，需要用户手动点击

**实现**：
- 保留 `handleAudioInterruption()` 中设置 `showInterruptionWarning = true`
- 保留 `handleMicBecameAvailable()` 中检查 `showInterruptionWarning` 并调用 `dismissWarningAndResume()`
- 确保 `dismissWarningAndResume()` 正确调用 `startRecording()` 恢复录音
- 保留 `SciFiWarningOverlay` UI 组件

### Decision 2: 保持麦克风空闲检测时间 5 秒

**选择**：保持 `micIdleRequiredSeconds` 为 5.0 不变。

**理由**：
- 5 秒空闲检测已经过验证，能有效避免误判
- Siri/电话/闹钟结束后，麦克风释放时间不确定，5 秒提供足够安全边际
- 配合自动恢复（无需用户交互），5 秒延迟用户几乎无感知

**替代方案**：
- 2 秒：可能误判导致频繁失败重试，增加不必要的电量消耗
- 3 秒：折中方案，但安全边际不如 5 秒

### Decision 3: 失败后持续重试，超过阈值后发送通知

**选择**：`startRecording()` 失败后持续重试（每次间隔 1 秒），重试超过阈值（如 30 次）后发送通知。

**理由**：
- 大多数失败是临时的（音频会话激活失败 560557684），重试即可成功
- 持续重试提高自动恢复成功率，减少用户干预
- 通知作为最后保障：如果自动恢复彻底失败（如麦克风被长期占用），通知用户手动处理

**实现**：
- 在 `checkMicAvailability()` 或 `startRecording()` 中增加重试计数器
- 重试超过阈值（如 30 次，约 30 秒）后调用 `NotificationHelper.sendResumeNotification()`
- 保留 `wasInterrupted` 标志，用于判断是否需要发送通知
- 修复当前通知发送逻辑的 bug（确保 `wasInterrupted` 正确传递）

**风险**：
- 如果麦克风被长期占用，30 次重试后仍会失败
- **缓解**：通知用户手动处理，用户可选择关闭自动恢复开关

**替代方案**：
- 无限重试不发通知：如果自动恢复彻底失败，用户无提示，体验更差
- 重试 3 次后立即发通知：当前实现，但成功率低，通知过于频繁

### Decision 4: 保持 ExtendedRuntimeSession 活跃

**选择**：麦克风检测期间，保持 `ExtendedRuntimeSession` 运行，确保后台 Timer 正常工作。

**理由**：
- `micCheckTimer` 是 `Timer.scheduledTimer`，需要 RunLoop 活跃
- watchOS 后台会暂停 RunLoop，导致 Timer 停止
- ExtendedRuntimeSession 保持 App 在后台运行，Timer 正常触发

**实现**：
- `startMicAvailabilityCheck()` 中调用 `extendedRuntimeManager.startSession()`
- `stopMicAvailabilityCheck()` 中，如果不在录音，调用 `extendedRuntimeManager.stopSession()`
- 当前代码已实现，无需修改

**风险**：
- ExtendedRuntimeSession 有 30 分钟限制，超时后 Timer 停止
- **缓解**：30 分钟足够完成恢复，超时后用户需手动重启 App

### Decision 5: 保留用户可配置的自动恢复开关

**选择**：保留 `autoResumeAfterInterruption` UserDefaults 开关，默认开启。

**理由**：
- 部分用户可能不希望自动恢复（如录音内容敏感，中断后需确认）
- 提供用户控制权，符合隐私和用户体验最佳实践

**实现**：
- 保留 `autoResumeAfterInterruption` 属性和 UserDefaults 存储
- `handleAudioInterruption()` 中检查该开关，决定是否启动麦克风检测
- 在设置界面（`AuraSettingsView`）中提供开关 UI

## Risks / Trade-offs

### Risk 1: 麦克风长期被占用导致持续重试

**风险**：如果用户在中断后打开音乐或其他音频应用，麦克风会被长期占用，导致持续重试消耗电量。

**缓解**：
- 保留 `autoResumeAfterInterruption` 开关，用户可关闭自动恢复
- 重试间隔 1 秒，单次重试耗电极低
- 重试超过 30 次后发送通知，提醒用户手动处理
- ExtendedRuntimeSession 有 30 分钟限制，超时后自动停止
- 日志记录重试次数，便于调试和监控

### Risk 2: 5 秒空闲检测延迟用户感知

**风险**：5 秒等待时间可能让用户感觉恢复较慢。

**缓解**：
- 配合自动恢复（无需用户点击），5 秒延迟用户几乎无感知
- 相比手动点击弹窗或通知，自动恢复体验已大幅提升
- 5 秒提供足够安全边际，避免误判导致的失败重试

### Risk 3: 弹窗显示后自动恢复可能让用户困惑

**风险**：用户看到弹窗后，录音在 5 秒内自动恢复，弹窗消失，可能造成困惑。

**缓解**：
- 弹窗提供视觉反馈，让用户知道中断发生
- 5 秒后自动恢复，用户体验流畅
- 录音界面显示累计时长和分段信息，用户可看到录音继续
- 日志记录中断和恢复事件，便于调试

### Trade-off: 简化代码 vs 保留通知回退

**选择**：保留通知机制作为最后保障，但提高触发阈值（30 次重试）。

**权衡**：
- 优点：自动恢复失败时用户仍有通知提示，可靠性更高
- 缺点：代码稍复杂，需要维护重试计数器
- **判断**：大多数场景下自动恢复会成功，通知仅在极端情况下触发，不会打扰用户

## Migration Plan

**部署步骤**：
1. 验证 `handleMicBecameAvailable()` 正确调用 `dismissWarningAndResume()`
2. 增加重试计数器，超过阈值后发送通知
3. 修复通知发送逻辑的 bug（确保 `wasInterrupted` 正确传递）
4. 测试各种中断场景（Siri、电话、闹钟、音乐）
5. 测试通知回退功能（模拟长期占用麦克风）
6. 发布到 TestFlight 进行用户测试
7. 收集日志和反馈

**回滚策略**：
- 如果自动恢复失败率过高，可回滚到通知机制
- 通过 UserDefaults 开关控制，无需重新发布

**兼容性**：
- 无数据迁移需求
- 现有录音文件和元数据不受影响

## Open Questions

1. **是否需要添加轻量级恢复提示？**
   - 如短暂的 Toast 或触觉反馈，告知用户录音已恢复
   - 需要 UI/UX 评审

2. **5 秒空闲检测是否需要优化？**
   - 未来可考虑根据中断类型动态调整（如 Siri 可能更快释放）
   - 当前保持 5 秒确保稳定性

3. **是否需要限制最大重试次数？**
   - 当前设计为重试 30 次后发送通知
   - 如果发现耗电问题，可考虑降低阈值（如 20 次）

4. **是否需要保留通知作为最后回退？**
   - 当前设计保留通知，重试超过阈值后触发
   - 需要权衡用户体验和可靠性
