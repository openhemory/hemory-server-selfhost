## MODIFIED Requirements

### Requirement: 录音列表不显示同步状态
录音列表 MUST NOT 显示任何与 iPhone 同步相关的状态图标或文字，但 MUST 显示 Vault 上传状态指示器。

#### Scenario: 列表条目无同步图标但有上传状态
- **WHEN** 用户查看录音列表
- **THEN** 每条录音显示时间、时长、子录音数量、上传状态指示器
- **THEN** MUST NOT 显示与 iPhone 同步相关的 checkmark 或 arrow 图标
