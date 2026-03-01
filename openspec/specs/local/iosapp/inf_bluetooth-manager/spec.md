# Bluetooth Manager

> spec.local.iosapp.inf.bluetooth-manager

## Purpose

管理录音卡蓝牙连接、自动重连、文件下载，防止重复扫描和内存泄漏导致 OOM。

## Requirements

### Requirement: 自动重连防重入
BluetoothManager.tryAutoReconnect() MUST 保证同一时刻只有一个重连流程在执行。

#### Scenario: 首次调用正常执行
- **WHEN** tryAutoReconnect() 被调用且当前没有重连任务在运行
- **WHEN** 存在已保存的设备且当前未连接
- **THEN** MUST 创建结构化 Task 执行重连流程
- **THEN** MUST 最多重试 3 次，每次扫描 10 秒，重试间隔 5 秒
- **THEN** MUST 在重连成功或全部失败后清理 autoReconnectTask

#### Scenario: 并发调用被跳过
- **WHEN** tryAutoReconnect() 被调用但已有重连任务在运行（autoReconnectTask != nil）
- **THEN** MUST 立即返回，不启动新的重连流程
- **THEN** MUST 记录 debug 日志 "Auto-reconnect already in progress, skipping"

#### Scenario: 已连接时跳过
- **WHEN** tryAutoReconnect() 被调用但设备已连接（connectedDevice != nil）
- **THEN** MUST 立即返回
- **THEN** MUST 记录 debug 日志 "Already connected, skipping auto-reconnect"

#### Scenario: 断开连接时取消重连
- **WHEN** 用户主动调用 disconnect()
- **THEN** MUST 取消正在进行的 autoReconnectTask
- **THEN** MUST 设置 isAutoReconnecting = false

### Requirement: 蓝牙扫描防重复
BluetoothManager.startScanning() MUST 防止重复扫描。

#### Scenario: 已在扫描时跳过
- **WHEN** startScanning() 被调用但 isScanning == true
- **THEN** MUST 立即返回，不发起新的扫描
- **THEN** MUST 记录 debug 日志 "Already scanning, skipping"

#### Scenario: 扫描超时自动停止
- **WHEN** 扫描启动后经过 10 秒
- **THEN** MUST 自动调用 stopScanning()
- **THEN** 超时 Task MUST 使用 [weak self] 防止循环引用

### Requirement: 文件下载内存管理
BluetoothManager 的文件下载 MUST 在所有退出路径释放 downloadBuffer。

#### Scenario: 下载成功后释放
- **WHEN** 文件下载完成并保存到磁盘
- **THEN** MUST 在 saveDownloadedFile() 返回后将 downloadBuffer 置为空 Data()

#### Scenario: 下载失败时释放
- **WHEN** 文件下载因文件不存在（0x04 0x00）而失败
- **THEN** MUST 将 downloadBuffer 置为空 Data()
- **THEN** MUST resume continuation 抛出 BluetoothError.fileNotFound

#### Scenario: 下载取消时释放
- **WHEN** 用户取消下载或 shouldCancelDownload == true
- **THEN** MUST 将 downloadBuffer 置为空 Data()
- **THEN** MUST resume continuation 抛出 BluetoothError.transferInterrupted

#### Scenario: 下载超时时释放
- **WHEN** 文件下载超过 300 秒无数据接收
- **THEN** MUST 将 downloadBuffer 置为空 Data()
- **THEN** MUST resume continuation 抛出 BluetoothError.connectionTimeout

#### Scenario: 断开连接时释放
- **WHEN** 调用 disconnect()
- **THEN** MUST 将 downloadBuffer 置为空 Data()

### Requirement: 文件数据接收单一路径
handleFileData() MUST 仅通过 fileDataHandler 回调处理数据，避免双重累积。

#### Scenario: 有 handler 时走回调
- **WHEN** handleFileData() 收到数据且 fileDataHandler 不为 nil
- **THEN** MUST 将数据传递给 fileDataHandler
- **THEN** MUST NOT 同时向 downloadBuffer 追加数据

#### Scenario: 无 handler 时忽略
- **WHEN** handleFileData() 收到数据但 fileDataHandler 为 nil
- **THEN** MUST NOT 向 downloadBuffer 追加数据
- **THEN** 数据被静默丢弃（无活跃下载任务时的正常情况）
