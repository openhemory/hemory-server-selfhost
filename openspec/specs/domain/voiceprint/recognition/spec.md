# spec.domain.voiceprint.recognition

> 声纹注册与识别

## Actors

| 端 | 职责 |
|----|------|
| **iosapp** | 调用注册/检索 API、展示匹配结果 |
| **router** | embedding 存储(pgvector)、1:N 检索、阈值判定 |
| **worker** | WeSpeaker 推理、embedding 提取 |

## State Machine

- 声纹档案: `active | disabled | deleted`
- 匹配结果: `MATCH | NO_MATCH | UNCERTAIN`

## API Contract

| 接口 | 方法 |
|------|------|
| `/api/v1/voiceprint/voiceprints` | POST |
| `/api/v1/voiceprint/voiceprints/{id}` | GET/PUT/DELETE |
| `/api/v1/voiceprint/voiceprints/{id}/enroll_embedding` | POST |
| `/api/v1/voiceprint/search_embedding` | POST |

## Requirements

### Requirement: [TODO]

#### Scenario: [TODO]
- **GIVEN** [TODO]
- **WHEN** [TODO]
- **THEN** [TODO]
