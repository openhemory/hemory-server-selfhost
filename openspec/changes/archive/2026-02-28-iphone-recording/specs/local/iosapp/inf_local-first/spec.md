## MODIFIED Requirements

### Requirement: 本地数据按用户隔离
iOS App SHALL 将本地数据按 Apple User ID 隔离存储，确保不同用户的数据互不干扰。

#### Scenario: 用户数据目录结构
- **WHEN** 用户登录成功（在线或离线）
- **THEN** App MUST 使用 SHA-256(apple_user_id) 的前 16 位 hex 作为用户目录名
- **THEN** 用户数据 MUST 存储在 `Documents/Hemory/users/<hashed_user_id>/` 下
- **THEN** 目录结构 MUST 为：
  ```
  Documents/Hemory/users/<hashed_user_id>/
  ├── conversations/YYYY/MM/DD/session_*/
  ├── audio/
  │   ├── iphone/          # iPhone 本机录音 + 导入音频
  │   └── <device_id>/     # 录音卡设备音频（按设备 ID 分目录）
  ├── cache/search_index.db
  ├── voiceprints/
  ├── timeline/
  └── task_queue.json
  ```
- **THEN** `audio/iphone/` 目录 MUST 同时存储 iPhone 本机录音文件（`yyyyMMdd_HHmmss.aac` 格式）和导入音频文件
- **THEN** 录音文件使用 ADTS 格式（`.aac`），导入文件使用 M4A 格式（`.m4a`），通过扩展名和文件名格式区分
- **THEN** 每个会话的元数据 JSON MUST 包含 `source` 字段：录制为 `"recorded"`，导入为 `"imported"`
- **THEN** 统一录音列表 MUST 优先使用 `source` 字段判断来源，兼容无 `source` 的旧数据（回退到 `originalFileName`/`processingStatus` 检测）

#### Scenario: 用户目录自动创建
- **WHEN** 用户首次登录（在线或离线）
- **THEN** App MUST 检查 `Documents/Hemory/users/<hashed_user_id>/` 是否存在
- **THEN** 如果不存在 MUST 创建该目录及子目录（conversations、audio、cache、voiceprints、timeline）
- **THEN** 创建失败时 MUST 记录错误日志并阻止进入主界面

#### Scenario: 切换用户时加载对应数据
- **WHEN** 用户登出后重新登录，且新的 Apple User ID 与上次不同
- **THEN** App MUST 切换到新用户的数据目录
- **THEN** FileSystemService.baseDirectory MUST 返回 `Documents/Hemory/users/<new_hashed_user_id>/`
- **THEN** 所有数据读写操作 MUST 自动使用新用户的目录

#### Scenario: 用户数据隔离验证
- **WHEN** 用户 A 登录后查看录音列表
- **THEN** App MUST 仅显示 `Documents/Hemory/users/<hash_A>/conversations/` 下的录音
- **THEN** MUST NOT 显示其他用户目录下的录音
