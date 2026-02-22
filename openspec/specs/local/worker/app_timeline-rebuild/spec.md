# spec.local.worker.app_timeline-rebuild

> Worker 提供时间线重构能力，触发 Vault 重构指定用户某日或全部时间线

## Dependencies

- `spec.domain.sync.timeline-data-model`

## ADDED Requirements

### Requirement: 重构指定日期的时间线
Worker SHALL 提供 API 触发 Vault 重构指定用户某日的时间线数据。

#### Scenario: 重构某日时间线
- **WHEN** 调用 `POST /timeline/rebuild/{user_id}/{date}`（date 格式 YYYY-MM-DD）
- **THEN** Worker MUST 调用 Vault 的 `POST /timeline/rebuild` API，传入 user_id 和 date
- **THEN** Vault 扫描该日的 audio metadata 和 conversations 数据，重新生成 `{MMDD}.json`
- **THEN** 返回 202 Accepted，重建异步执行

#### Scenario: 指定日期无数据
- **WHEN** 指定日期没有任何音频或 conversation 数据
- **THEN** MUST 删除该日的时间线文件（如存在）
- **THEN** 返回 200，message 说明该日无数据

#### Scenario: 日期格式校验
- **WHEN** date 参数格式不合法（非 YYYY-MM-DD）
- **THEN** MUST 返回 422

### Requirement: 重构全部时间线
Worker SHALL 提供 API 触发 Vault 重构指定用户的全部时间线数据。

#### Scenario: 重构全部时间线
- **WHEN** 调用 `POST /timeline/rebuild/{user_id}`
- **THEN** Worker MUST 调用 Vault 的 `POST /timeline/rebuild` API，传入 user_id，不传 date
- **THEN** Vault 扫描该用户全部 audio 目录和 conversations 目录，重建所有时间线文件
- **THEN** 返回 202 Accepted，重建异步执行

#### Scenario: 清理孤立时间线文件
- **WHEN** 全量重建过程中发现时间线文件对应的日期已无音频或 conversation 数据
- **THEN** MUST 删除该孤立的时间线文件

#### Scenario: 重建进度
- **WHEN** 全量重建正在执行
- **THEN** Worker MUST 记录日志：已处理日期数 / 总日期数

### Requirement: 重构认证
时间线重构 API SHALL 仅接受可信请求。

#### Scenario: 认证校验
- **WHEN** 调用重构 API
- **THEN** MUST 通过共享密钥或 JWT 验证请求身份

#### Scenario: 无认证请求
- **WHEN** 请求未携带有效认证信息
- **THEN** MUST 返回 401
