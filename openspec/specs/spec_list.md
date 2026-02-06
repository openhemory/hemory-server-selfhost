# Hemory Spec 清单

> 版本: 1.1 | 更新: 2026-02-06 | 状态: Spec 阶段

---

## 1. 划分规则

### 1.1 范围划分

| 类型 | 命名格式 | 文件路径 | 说明 |
|------|----------|----------|------|
| **Local Spec** | `spec.local.<endpoint>.<layer>.<capability>` | `local/<endpoint>/<layer>/<capability>/spec.md` | 单端改动，endpoint ∈ {iosapp, watchapp, router, worker} |
| **Domain Spec** | `spec.domain.<domain>.<capability>` | `domain/<domain>/<capability>/spec.md` | 跨端协作，必含 Actors + 状态语义 + API 契约 |

### 1.2 层级分类 (layer)

| 层级 | 说明 |
|------|------|
| **ui** | UI 展示、交互、视觉反馈 |
| **app** | 业务流程编排、用例协调 |
| **dom** | 核心业务逻辑、领域模型 |
| **inf** | 基础设施：存储、网络、认证 |
| **int** | 外部系统集成 |
| **ops** | 运维可观测：健康检查、日志、监控 |

---

## 2. Local Spec（单端）

### 2.1 iosapp

| Spec ID | 层级 | 定义 | 依赖 |
|---------|------|------|------|
| `spec.local.iosapp.ui.conversation` | ui | 会话工作台展示：SRT 解析、说话人映射、时间轴播放 | - |
| `spec.local.iosapp.app.task-queue` | app | 本地任务队列：后台上传/下载恢复、断点续传、失败重试 | - |
| `spec.local.iosapp.inf.local-first` | inf | Local First 存储：目录结构、meta.json、iCloud 同步 | - |
| `spec.local.iosapp.int.calendar-link` | int | 日历与会话联动：导入外部日历(CalDAV/ICS)、会话关联日程事件 | - |

### 2.2 watchapp

| Spec ID | 层级 | 定义 | 依赖 |
|---------|------|------|------|
| `spec.local.watchapp.ui.aura` | ui | 录音界面：呼吸光环、长按停止、时长显示 | - |
| `spec.local.watchapp.ui.playback` | ui | 播放功能：进度环、播放控制、分段导航、自动连播 | - |
| `spec.local.watchapp.app.background-recording` | app | 后台录音：ExtendedRuntimeSession、55分钟自动切分、安全监控 | - |
| `spec.local.watchapp.inf.file-management` | inf | 存储管理：文件命名规范、临时文件恢复、目录结构 | - |

### 2.3 router

| Spec ID | 层级 | 定义 | 依赖 |
|---------|------|------|------|
| `spec.local.router.inf.token-management` | inf | Token 管理：HMAC-SHA256 签名、24h 滑动过期、白名单开关 | - |
| `spec.local.router.inf.sas-generation` | inf | SAS 凭证生成：Azure Blob 临时凭证、路径限制、15分钟过期 | - |
| `spec.local.router.ops.health` | ops | 健康检查与可观测：/health 端点、日志、指标 | - |

### 2.4 worker

| Spec ID | 层级 | 定义 | 依赖 |
|---------|------|------|------|
| `spec.local.worker.dom.preprocess` | dom | 音频预处理：FFmpeg 转码、降噪、VAD 切割、格式标准化(16kHz/mono) | - |
| `spec.local.worker.dom.transcribe` | dom | 语音转写：Whisper 推理、SRT 生成、时间戳对齐 | dom.preprocess |
| `spec.local.worker.dom.voiceprint` | dom | 声纹处理：WeSpeaker 推理、embedding 提取、说话人分离 | dom.preprocess |
| `spec.local.worker.app.batch` | app | 批处理治理：任务队列、并发控制、失败重试 | - |

---

## 3. Local Spec 分层总览

| 端 | ui | app | dom | inf | int | ops |
|----|-----|-----|-----|-----|-----|-----|
| **iosapp** | conversation | task-queue | - | local-first | calendar-link | - |
| **watchapp** | aura, playback | background-recording | - | file-management | - | - |
| **router** | - | - | - | token-management, sas-generation | - | health |
| **worker** | - | batch | preprocess, transcribe, voiceprint | - | - | - |

---

## 4. Domain Spec（跨端）

### 4.1 spec.domain.transcription.audio-upload-and-transcribe

**核心域能力：上传音频并转写**

#### Actors
| 端 | 职责 |
|----|------|
| **iosapp** | 发起会话、获取凭证、直传音频、轮询状态、下载结果 |
| **router** | 会话管理、凭证分发、任务调度、状态查询 |
| **worker** | 音频处理、语音识别、SRT 生成（当前由 Azure Speech 承担） |

#### 状态语义
```
created → uploading → uploaded → processing → completed | failed
   │          │           │           │
   └──────────┴───────────┴───────────┴──→ expired (23h 无活动)
```

| 状态 | 触发条件 | 允许操作 |
|------|----------|----------|
| created | POST /sessions | upload-token |
| uploading | 客户端开始上传 | - |
| uploaded | POST /upload-complete | transcribe-status |
| processing | Azure Speech 处理中 | transcribe-status |
| completed | 转写完成 | download-token |
| failed | 转写失败 | 重试(新会话) |

#### API 契约

| 接口 | 方法 | 幂等 | 说明 |
|------|------|------|------|
| `/api/v1/sessions` | POST | 否 | 创建会话，返回 session_id |
| `/api/v1/sessions/{id}/upload-token` | POST | 是 | 获取上传 SAS，同 session_id+segment_type 幂等 |
| `/api/v1/sessions/{id}/upload-complete` | POST | 是 | 通知上传完成，触发转写 |
| `/api/v1/sessions/{id}/transcribe-status/{segment}` | GET | 是 | 查询转写状态 |
| `/api/v1/sessions/{id}/download-token` | POST | 是 | 获取下载 SAS |

#### 错误基线

| 错误码 | 场景 | 客户端处理 |
|--------|------|------------|
| 401 | Token 无效/过期 | 重新登录 |
| 404 | 会话不存在/已过期 | 创建新会话 |
| 409 | 状态冲突(如重复 upload-complete) | 忽略，查询状态 |
| 429 | 请求过频 | 指数退避重试 |
| 500 | 服务端错误 | 重试 3 次后放弃 |

#### 幂等键
- **upload-token**: `session_id + segment_type`
- **upload-complete**: `session_id + segment_type + file_hash`
- **download-token**: `session_id + segment_type`

---

### 4.2 spec.domain.sync.watch-phone-transfer

**Watch → iPhone 文件传输**

#### Actors
| 端 | 职责 |
|----|------|
| **watchapp** | 录音、入队、transferFile、等待 ACK |
| **iosapp** | 接收文件、校验 CRC32、发送 ACK、入库 |

#### 状态语义
```
pending → queued → transferring → waitingAck → synced
                        │                │
                        └── failed ──────┘ (重试 ≤5 次)
                                         │
                                         └── permanentFailure
```

#### 契约基线

| 字段 | 类型 | 说明 |
|------|------|------|
| recordingID | UUID | 主键，幂等依据 |
| fileName | String | 文件名 |
| fileSize | Int64 | 字节数 |
| crc32 | UInt32 | 校验值 |
| createdAt | Double | 时间戳 |
| duration | Double | 时长(秒) |

**ACK 消息**:
```json
{"action": "syncAck", "recordingID": "uuid", "success": true}
```

**幂等规则**: 同 recordingID 重复传输不重复入库/展示

---

### 4.3 spec.domain.voiceprint.recognition

**声纹注册与识别**

#### Actors
| 端 | 职责 |
|----|------|
| **iosapp** | 调用注册/检索 API、展示匹配结果 |
| **router** | embedding 存储(pgvector)、1:N 检索、阈值判定 |
| **worker** | WeSpeaker 推理、embedding 提取 |

#### 状态语义
- 声纹档案: `active | disabled | deleted`
- 匹配结果: `MATCH | NO_MATCH | UNCERTAIN`

#### API 契约

| 接口 | 方法 | 说明 |
|------|------|------|
| `/api/v1/voiceprint/voiceprints` | POST | 创建声纹档案 |
| `/api/v1/voiceprint/voiceprints/{id}` | GET/PUT/DELETE | 档案 CRUD |
| `/api/v1/voiceprint/voiceprints/{id}/enroll_embedding` | POST | 注册 embedding |
| `/api/v1/voiceprint/search_embedding` | POST | 1:N 检索 |

#### 检索参数
| 参数 | 默认值 | 说明 |
|------|--------|------|
| threshold | 0.68 | 匹配阈值 |
| margin | 0.05 | 第一第二差距 |
| top_k | 5 | 返回候选数 |

---

### 4.4 spec.domain.agent.chat

**AI Agent 对话**

#### Actors
| 端 | 职责 |
|----|------|
| **iosapp** | 发起对话、接收 SSE 流、展示结果 |
| **router** | Agent 配置、LLM 调用(OpenRouter)、流式响应 |

#### API 契约

| 接口 | 方法 | 说明 |
|------|------|------|
| `/api/v1/agents` | GET | Agent 列表 |
| `/api/v1/agents/{id}` | GET | Agent 详情 |
| `/api/v1/agents/{id}/chat` | POST | 对话(支持 stream=true) |
| `/api/v1/agents/{id}/generate_image` | POST | 图片生成 |

---

### 4.5 spec.domain.agent.summary

**摘要生成**

#### Actors
| 端 | 职责 |
|----|------|
| **iosapp** | 提交转写文本、接收摘要 |
| **router** | LLM 调用、摘要生成(≤200字) |

#### API 契约

| 接口 | 方法 | 说明 |
|------|------|------|
| `/api/v1/summary` | POST | 生成摘要，自动添加分类标签 |

---

### 4.6 spec.domain.auth.identity-session

**身份认证**

#### Actors
| 端 | 职责 |
|----|------|
| **iosapp** | Apple ID 登录、Token 存储(Keychain) |
| **router** | 白名单验证、Token 签发、滑动过期 |

#### API 契约

| 接口 | 方法 | 说明 |
|------|------|------|
| `/api/v1/auth/apple-login` | POST | Apple ID 登录 |

---

## 5. Spec 依赖关系

```
spec.domain.auth.identity-session
         │
         ▼
spec.domain.transcription.audio-upload-and-transcribe
         │
         ├──► spec.domain.voiceprint.recognition
         │
         ├──► spec.domain.agent.summary
         │
         └──► spec.domain.agent.chat

spec.domain.sync.watch-phone-transfer
         │
         └──► spec.domain.transcription.audio-upload-and-transcribe
```

---

## 6. 开发指引

### 6.1 判断流程
1. 确定改动影响哪些端
2. 单端 → 找对应 `spec.local.<endpoint>.<layer>.*`
3. 跨端 → 找对应 `spec.domain.*`，先改契约再拆端内任务

### 6.2 层级选择指引

| 改动类型 | 选择层级 |
|----------|----------|
| UI/交互/视觉 | ui |
| 流程编排/任务调度 | app |
| 核心算法/业务规则 | dom |
| 存储/网络/认证 | inf |
| 外部系统对接 | int |
| 监控/日志/健康检查 | ops |

### 6.3 Domain Spec 变更流程
1. 更新 API 契约（接口、状态、错误码）
2. 各端 agent 按契约独立实现
3. 集成测试验证端到端语义

### 6.4 幂等性要求
- 所有写操作必须定义幂等键
- 客户端重试时携带相同幂等键
- 服务端检测重复请求返回已有结果
