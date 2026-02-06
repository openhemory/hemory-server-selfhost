# spec.domain.agent.chat

> AI Agent 对话

## Actors

| 端 | 职责 |
|----|------|
| **iosapp** | 发起对话、接收 SSE 流、展示结果 |
| **router** | Agent 配置、LLM 调用(OpenRouter)、流式响应 |

## API Contract

| 接口 | 方法 |
|------|------|
| `/api/v1/agents` | GET |
| `/api/v1/agents/{id}` | GET |
| `/api/v1/agents/{id}/chat` | POST |
| `/api/v1/agents/{id}/generate_image` | POST |

## Requirements

### Requirement: [TODO]

#### Scenario: [TODO]
- **GIVEN** [TODO]
- **WHEN** [TODO]
- **THEN** [TODO]
