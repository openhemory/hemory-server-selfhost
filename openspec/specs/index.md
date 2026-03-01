# Hemory Spec 清单

> 版本: 1.3 | 更新: 2026-02-06

---

## 1. Spec 类型

| 类型 | 路径格式 | 说明 |
|------|----------|------|
| **Arch** | `arch/<endpoint>/spec.md` | 技术架构约束 |
| **Local** | `local/<endpoint>/<layer>_<capability>/spec.md` | 单端改动 |
| **Domain** | `domain/<domain>/<capability>/spec.md` | 跨端协作 |

**端点 (endpoint)**: iosapp, watchapp, router, worker, vault

**层级 (layer)**:
| 层级 | 说明 |
|------|------|
| **ui** | UI 展示、交互、视觉反馈 |
| **app** | 业务流程编排、用例协调 |
| **dom** | 核心业务逻辑、领域模型 |
| **inf** | 基础设施：存储、网络、认证 |
| **int** | 外部系统集成 |
| **ops** | 运维可观测：健康检查、日志、监控 |

---

## 2. Arch Spec

| ID | 说明 |
|----|------|
| `spec.arch.global` | 全局约束：错误处理、日志、命名、安全、幂等 |
| `spec.arch.iosapp` | Swift 5.9+, Clean Architecture, DIContainer |
| `spec.arch.watchapp` | watchOS 资源限制, ExtendedRuntimeSession |
| `spec.arch.router` | FastAPI, DDD 子域, Pydantic 2.x |
| `spec.arch.worker` | 处理流水线, faster-whisper, SRT 输出 |
| `spec.arch.vault` | 用户数据管理, filesystem-first, SQLite index, Storage Backend 抽象 |

---

## 3. Local Spec

### iosapp
| ID | 层级 | 说明 |
|----|------|------|
| `ui_conversation` | ui | 会话工作台、SRT 解析、时间轴播放 |
| `app_task-queue` | app | 后台任务队列、断点续传 |
| `inf_local-first` | inf | Local First 存储、iCloud 同步 |
| `inf_bluetooth-manager` | inf | 蓝牙录音卡连接、自动重连防重入、文件下载内存管理 |
| `int_calendar-link` | int | 日历联动、日程关联 |

### watchapp
| ID | 层级 | 说明 |
|----|------|------|
| `ui_aura` | ui | 录音界面、呼吸光环 |
| `ui_playback` | ui | 播放控制、分段导航、子录音切换、上传状态 |
| `ui_recording-display-logic` | ui | 录音列表聚合展示、子录音切换播放、上传状态指示 |
| `ui_upload-status-display` | ui | 上传状态指示器、实时进度、手动重传 |
| `app_background-recording` | app | 后台录音、30 分钟切分、ADTS 格式、强制中断恢复 |
| `inf_file-management` | inf | 文件命名、目录结构 |
| `inf_vault-audio-upload` | inf | Vault 音频上传、JWT 认证、离线队列、ADTS/M4A 兼容 |

### router
| ID | 层级 | 说明 |
|----|------|------|
| `inf_token-management` | inf | JWT RS256 签发与验证、Refresh Token Rotation、RSA 密钥管理 |
| `inf_sas-generation` | inf | Azure SAS 凭证、15分钟过期 |
| `ops_health` | ops | 健康检查、日志、指标 |

### worker
| ID | 层级 | 依赖 | 说明 |
|----|------|------|------|
| `dom_preprocess` | dom | - | FFmpeg 转码、VAD 切割 |
| `dom_transcribe` | dom | preprocess | Whisper 推理、SRT 生成 |
| `dom_voiceprint` | dom | preprocess | WeSpeaker、说话人分离 |
| `app_batch` | app | - | 任务队列、并发控制 |

### vault
| ID | 层级 | 说明 |
|----|------|------|
| `inf_storage` | inf | Storage Backend 抽象、多用户隔离、index.db、FTS5、ADTS/M4A 音频存储 |
| `dom_core-data` | dom | Conversation/Utterance/Speaker 查询、全文搜索、数据保留 |
| `dom_voiceprint` | dom | 声纹档案管理、说话人识别 |
| `dom_summarize` | dom | LLM 摘要生成、上下文生成 |
| `app_ingest` | app | 数据摄入 API、JWT 认证、后处理链编排、ADTS/M4A 音频接收 |

---

## 4. Domain Spec

| ID | Actors | 说明 |
|----|--------|------|
| `transcription.audio-upload-and-transcribe` | iosapp, router, worker | 上传音频并转写 |
| `sync.watch-phone-transfer` | watchapp, iosapp | Watch→iPhone 文件传输 |
| `voiceprint.recognition` | iosapp, router, worker | 声纹注册与识别 |
| `agent.chat` | iosapp, router | AI Agent 对话 |
| `agent.summary` | iosapp, router | 摘要生成 |
| `auth.identity-session` | iosapp, router, vault, worker | 身份认证与会话管理 |
| `auth.apple-id-login` | iosapp, router | Apple ID 登录、身份映射、Token 签发 |
| `auth.token-refresh` | iosapp, router | Token 刷新、Rotation、安全防护 |
| `auth.session-management` | iosapp, router | Auth Session 创建、查询、销毁 |
| `auth.auth-middleware` | router, vault, worker | JWT 认证中间件、user_id 注入 |

---

## 5. 依赖关系

```
auth.identity-session
    └─► transcription.audio-upload-and-transcribe
            ├─► voiceprint.recognition
            ├─► agent.summary
            └─► agent.chat

sync.watch-phone-transfer
    └─► transcription.audio-upload-and-transcribe
```

---

## 6. 端点引用

| 端点 | Arch | Local | Domain |
|------|------|-------|--------|
| **iosapp** | iosapp | ui_conversation, app_task-queue, app_iphone-recording, app_auth-lifecycle, inf_local-first, inf_bluetooth-manager, int_calendar-link | transcription, sync, voiceprint, agent.*, auth |
| **watchapp** | watchapp | ui_aura, ui_playback, ui_recording-display-logic, ui_upload-status-display, app_background-recording, inf_file-management | sync |
| **router** | router | inf_token-management, inf_sas-generation, ops_health | transcription, voiceprint, agent.*, auth |
| **worker** | worker | dom_preprocess, dom_transcribe, dom_voiceprint, app_batch | transcription, voiceprint |
| **vault** | vault | inf_storage, dom_core-data, dom_voiceprint, dom_summarize, app_ingest | - |
