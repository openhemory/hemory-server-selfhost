# spec.local.watchapp.ui_binding-check (delta)

> Watch 登录时检查绑定状态，未绑定时显示提示引导到 iPhone 完成设置

## ADDED Requirements

### Requirement: 绑定状态检查
Watch App SHALL 在登录时检查用户的 Vault 绑定状态。

#### Scenario: Token 同步后检查
- **WHEN** Watch 通过 iPhone 同步收到 token（`handleTokenSync`）
- **THEN** Watch MUST 检查同步数据中是否包含 `bound` 字段
- **THEN** `bound: false` 时 MUST 标记为未绑定状态

#### Scenario: 自主登录后检查
- **WHEN** Watch 通过自身 Apple Sign-In 登录成功
- **THEN** Watch MUST 检查 Router 登录响应中的 `bound` 字段
- **THEN** `bound: false` 时 MUST 标记为未绑定状态

#### Scenario: Token 刷新时更新
- **WHEN** Watch 刷新 token 成功
- **THEN** Watch MUST 检查刷新响应中的 `bound` 字段
- **THEN** 如果 `bound` 从 `false` 变为 `true`，MUST 更新绑定状态并解除上传阻塞

### Requirement: 未绑定提示 UI
Watch App SHALL 在未绑定时显示提示引导用户到 iPhone 完成设置。

#### Scenario: 提示页面展示
- **WHEN** 用户已登录但未绑定 Vault
- **THEN** Watch MUST 在主界面显示提示卡片
- **THEN** 提示内容 MUST 为："请先在 iPhone 上完成首次设置 — 打开 Hemory App 完成 Vault 连接"
- **THEN** 提示 MUST 使用醒目但不阻塞的样式（卡片，非全屏遮罩）

#### Scenario: 录音功能不受影响
- **WHEN** 用户未绑定 Vault
- **THEN** Watch MUST 仍允许本地录音（Tier 1 功能不受影响）
- **THEN** 录音文件 MUST 正常保存到本地存储

#### Scenario: 上传阻塞
- **WHEN** 用户未绑定 Vault 且有待上传的录音
- **THEN** Watch MUST NOT 尝试上传到 Vault
- **THEN** 上传队列 MUST 保持暂停状态
- **THEN** 上传状态指示器 MUST 显示"等待 Vault 连接"

#### Scenario: 绑定完成后恢复
- **WHEN** 绑定状态从 `false` 变为 `true`（通过 token 刷新或 iPhone 同步）
- **THEN** Watch MUST 隐藏未绑定提示卡片
- **THEN** Watch MUST 恢复上传队列
- **THEN** Watch MUST 使用新的 vault_endpoint 进行上传
