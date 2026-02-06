# spec.domain.sync.watch-phone-transfer

> Watch → iPhone 文件传输

## Actors

| 端 | 职责 |
|----|------|
| **watchapp** | 录音、入队、transferFile、等待 ACK |
| **iosapp** | 接收文件、校验 CRC32、发送 ACK、入库 |

## State Machine

```
pending → queued → transferring → waitingAck → synced
                        │                │
                        └── failed ──────┘ (重试 ≤5 次)
                                         → permanentFailure
```

## Contract

| 字段 | 类型 | 说明 |
|------|------|------|
| recordingID | UUID | 主键，幂等依据 |
| fileName | String | 文件名 |
| fileSize | Int64 | 字节数 |
| crc32 | UInt32 | 校验值 |
| createdAt | Double | 时间戳 |
| duration | Double | 时长(秒) |

## Requirements

### Requirement: [TODO]

#### Scenario: [TODO]
- **GIVEN** [TODO]
- **WHEN** [TODO]
- **THEN** [TODO]
