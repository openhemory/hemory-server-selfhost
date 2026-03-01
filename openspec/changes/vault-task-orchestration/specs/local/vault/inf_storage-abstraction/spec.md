# spec.local.vault.inf_storage-abstraction

> 统一 Artifact URI 与存储抽象层，支持 Worker 直读直写

## ADDED Requirements

### Requirement: Vault SHALL 定义统一 Artifact URI 规范
所有步骤间的数据传递 MUST 使用 artifact URI，不传文件内容。

#### Scenario: fs:// URI（Phase 1）
- **WHEN** 使用共享文件存储
- **THEN** URI 格式 MUST 为 `fs:///vault_data/{user_id}/audio/{year}/{mmdd}/{file}`
- **THEN** Worker MUST 通过本地文件系统直接读写该路径

#### Scenario: s3:// URI（Phase 2）
- **WHEN** 使用 S3 兼容对象存储
- **THEN** URI 格式 MUST 为 `s3://{bucket}/{user_id}/audio/{year}/{mmdd}/{file}`
- **THEN** Worker MUST 通过 S3 API 读写

#### Scenario: URI 不可变
- **WHEN** artifact 创建后
- **THEN** URI MUST 不可变，内容 MUST 不可覆盖（append-only）

### Requirement: Worker SHALL 通过 StorageClient 访问存储
Worker MUST 使用统一的 StorageClient 抽象层，按 URI scheme 自动路由。

#### Scenario: 读取
- **WHEN** Worker 调用 `storage.read(uri)`
- **THEN** MUST 根据 URI scheme 选择 fs 或 s3 后端读取

#### Scenario: 写入
- **WHEN** Worker 调用 `storage.write(uri, data)`
- **THEN** MUST 写入对应后端，返回最终 URI

#### Scenario: 存在性检查
- **WHEN** Worker 调用 `storage.exists(uri)`
- **THEN** MUST 返回 bool

#### Scenario: 本地缓存
- **WHEN** Worker 读取远程 URI（s3://）
- **THEN** SHOULD 按 content_hash 缓存到本地，避免重复下载
- **THEN** 缓存 MUST 有 TTL 和大小上限

### Requirement: Vault SHALL 不再中转二进制文件
Vault 控制面 MUST 只处理元数据和 artifact URI。

#### Scenario: 任务创建
- **WHEN** 客户端创建 job
- **THEN** Vault MUST 只记录原始音频的 artifact_uri，MUST NOT 读取或传输音频内容

#### Scenario: 步骤分配
- **WHEN** Worker lease 步骤
- **THEN** 响应 MUST 只包含 input_artifacts 的 URI 列表，MUST NOT 包含文件内容

#### Scenario: 结果回报
- **WHEN** Worker 完成步骤
- **THEN** 请求 MUST 只包含 output_artifacts 的 URI 列表，MUST NOT 上传文件到 Vault
