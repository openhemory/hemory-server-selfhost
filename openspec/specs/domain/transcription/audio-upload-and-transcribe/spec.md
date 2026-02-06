# spec.domain.transcription.audio-upload-and-transcribe

> 核心域能力：上传音频并转写

## Actors

| 端 | 职责 |
|----|------|
| **iosapp** | 发起会话、获取凭证、直传音频、轮询状态、下载结果 |
| **router** | 会话管理、凭证分发、任务调度、状态查询 |
| **worker** | 音频处理、语音识别、SRT 生成 |

## State Machine

```
created → uploading → uploaded → processing → completed | failed
                                                       → expired (23h)
```

## API Contract

| 接口 | 方法 | 幂等 |
|------|------|------|
| `/api/v1/sessions` | POST | 否 |
| `/api/v1/sessions/{id}/upload-token` | POST | 是 |
| `/api/v1/sessions/{id}/upload-complete` | POST | 是 |
| `/api/v1/sessions/{id}/transcribe-status/{segment}` | GET | 是 |
| `/api/v1/sessions/{id}/download-token` | POST | 是 |

## Requirements

### Requirement: [TODO]

#### Scenario: [TODO]
- **GIVEN** [TODO]
- **WHEN** [TODO]
- **THEN** [TODO]
