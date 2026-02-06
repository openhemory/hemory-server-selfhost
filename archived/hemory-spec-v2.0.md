# Hemory 系统完整技术规格说明书 v2.0

**版本**: 2.0  
**日期**: 2025-12-30  
**状态**: 整合验证完成

---

## 目录

1. [系统概述](#1-系统概述)
2. [信息架构](#2-信息架构)
3. [架构分拆原则](#3-架构分拆原则)
4. [API 边界定义](#4-api-边界定义)
5. [功能需求清单](#5-功能需求清单)
6. [数据模型](#6-数据模型)
7. [技术规格](#7-技术规格)
8. [部署架构](#8-部署架构)
9. [日程管理与集成](#9-日程管理与集成)
10. [附录](#10-附录)

---

## 1. 系统概述

### 1.1 产品定位

Hemory 是一套**智能音频管理与分析系统**，由三个核心组件构成：

| 组件 | 定位 | 技术栈 |
|------|------|--------|
| **iOS App** | 客户端应用 | Swift/SwiftUI, CoreML |
| **Router** | 后端服务网关 | Python/FastAPI |
| **Watch App** | 伴侣应用 | SwiftUI/WatchKit |

### 1.2 核心能力矩阵

| 能力域 | 功能 | 处理位置 |
|--------|------|----------|
| **音频采集** | 蓝牙同步、本地录音、Watch 录音 | iOS/Watch 端 |
| **音频处理** | 格式转换、降噪、VAD 切割 | iOS 端 |
| **语音识别** | 云端转录、本地识别 | iOS 端 + 云端 |
| **声纹识别** | Embedding 提取、1:N 检索 | iOS 端 + Router |
| **AI 智能** | 摘要生成、对话、图片生成 | Router + LLM |
| **数据存储** | 音频文件、转录结果 | 云存储 (Azure Blob/Cloudflare R2) |

### 1.3 设计原则

1. **零信任架构**: Router 不接触音频数据，仅分发临时凭证
2. **端侧优先**: 音频处理、声纹推理在设备端完成，保护隐私
3. **云服务选型**: 优先 Azure，备选 Cloudflare R2（S3 兼容）
4. **异步解耦**: 长时任务采用异步模式，避免阻塞

---

## 2. 信息架构

### 2.1 系统拓扑图

```
┌─────────────────────────────────────────────────────────────────────────┐
│                           用户层 (User Layer)                            │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│   ┌──────────────┐    ┌──────────────┐    ┌──────────────┐              │
│   │   iOS App    │    │  Watch App   │    │ 蓝牙录音设备  │              │
│   │  (Hemory)    │◄──►│  (Hemory)    │    │              │              │
│   └──────┬───────┘    └──────────────┘    └──────┬───────┘              │
│          │                                        │                      │
│          │ WatchConnectivity                      │ BLE/WiFi             │
│          │                                        │                      │
│          └────────────────┬───────────────────────┘                      │
│                           │                                              │
└───────────────────────────┼──────────────────────────────────────────────┘
                            │
┌───────────────────────────┼──────────────────────────────────────────────┐
│                      网关层 (Gateway Layer)                               │
├───────────────────────────┼──────────────────────────────────────────────┤
│                           ▼                                              │
│                  ┌─────────────────┐                                     │
│                  │  HearMe Router  │                                     │
│                  │   (FastAPI)     │                                     │
│                  └────────┬────────┘                                     │
│                           │                                              │
│     ┌─────────────────────┼─────────────────────┐                        │
│     │                     │                     │                        │
│     ▼                     ▼                     ▼                        │
│ ┌────────┐          ┌──────────┐          ┌──────────┐                   │
│ │ 认证   │          │ 凭证生成  │          │ 任务调度  │                   │
│ │ 模块   │          │ 模块     │          │ 模块     │                   │
│ └────────┘          └──────────┘          └──────────┘                   │
│                                                                          │
└──────────────────────────────────────────────────────────────────────────┘
                            │
┌───────────────────────────┼──────────────────────────────────────────────┐
│                      服务层 (Service Layer)                               │
├───────────────────────────┼──────────────────────────────────────────────┤
│                           │                                              │
│   ┌───────────────────────┼───────────────────────┐                      │
│   │                       │                       │                      │
│   ▼                       ▼                       ▼                      │
│ ┌──────────┐        ┌──────────┐           ┌──────────┐                  │
│ │  Redis   │        │ Supabase │           │OpenRouter│                  │
│ │ (Upstash)│        │ (Vector) │           │  (LLM)   │                  │
│ └──────────┘        └──────────┘           └──────────┘                  │
│                                                                          │
└──────────────────────────────────────────────────────────────────────────┘
                            │
┌───────────────────────────┼──────────────────────────────────────────────┐
│                      存储层 (Storage Layer)                               │
├───────────────────────────┼──────────────────────────────────────────────┤
│                           │                                              │
│         ┌─────────────────┴─────────────────┐                            │
│         │                                   │                            │
│         ▼                                   ▼                            │
│   ┌───────────┐                      ┌───────────┐                       │
│   │Cloudflare │                      │Azure Blob │                       │
│   │    R2     │                      │ Storage   │                       │
│   └───────────┘                      └─────┬─────┘                       │
│                                            │                             │
│                                            ▼                             │
│                                      ┌───────────┐                       │
│                                      │  Azure    │                       │
│                                      │  Speech   │                       │
│                                      └───────────┘                       │
│                                                                          │
└──────────────────────────────────────────────────────────────────────────┘
```

### 2.2 数据流向图

```
┌─────────────────────────────────────────────────────────────────────────┐
│                        音频转录数据流                                     │
└─────────────────────────────────────────────────────────────────────────┘

iOS App                    Router                    Cloud Storage
   │                         │                            │
   │ 1. POST /sessions       │                            │
   │────────────────────────►│                            │
   │                         │                            │
   │ 2. 返回 sessionId       │                            │
   │◄────────────────────────│                            │
   │                         │                            │
   │ 3. POST /upload-token   │                            │
   │────────────────────────►│                            │
   │                         │ 4. 生成 SAS Token          │
   │                         │───────────────────────────►│
   │                         │                            │
   │ 5. 返回临时凭证         │                            │
   │◄────────────────────────│                            │
   │                         │                            │
   │ 6. 直接上传音频 (零信任) │                            │
   │─────────────────────────────────────────────────────►│
   │                         │                            │
   │ 7. POST /upload-complete│                            │
   │────────────────────────►│                            │
   │                         │ 8. 触发转录任务            │
   │                         │───────────────────────────►│
   │                         │                            │
   │ 9. GET /transcribe-status (轮询)                     │
   │────────────────────────►│                            │
   │                         │                            │
   │ 10. POST /download-token│                            │
   │────────────────────────►│                            │
   │                         │                            │
   │ 11. 直接下载结果        │                            │
   │◄─────────────────────────────────────────────────────│
   │                         │                            │
```

### 2.3 模块依赖关系

```
┌─────────────────────────────────────────────────────────────────────────┐
│                        iOS App 模块依赖                                  │
└─────────────────────────────────────────────────────────────────────────┘

Presentation Layer
    │
    ├── Views (SwiftUI)
    │   ├── MainView
    │   ├── TalkToStoryView
    │   ├── VoiceprintView
    │   └── AudioSplitView
    │
    └── ViewModels (@Observable)
        ├── HomeViewModel
        ├── TalkToStoryViewModel
        └── VoiceprintViewModel
            │
            ▼
Domain Layer
    │
    ├── Entities
    │   ├── AudioRecord
    │   ├── Conversation
    │   ├── VoiceprintProfile
    │   └── StoryChat
    │
    └── Repository Protocols
            │
            ▼
Data Layer
    │
    ├── Services (Actor)
    │   ├── AuthManager
    │   ├── VoiceprintService
    │   ├── VoiceprintSearchService
    │   ├── AgentService
    │   ├── WeSpeakerInference
    │   └── SummaryService
    │
    ├── DataSources
    │   ├── BluetoothManager
    │   ├── WiFiTransferManager
    │   └── LocalSpeechRecognizer
    │
    └── Network
        ├── AzureTranscriptionClient
        └── R2StorageClient
            │
            ▼
Core Layer
    │
    ├── DIContainer
    ├── Configuration
    └── Utilities
```

---

## 3. 架构分拆原则

### 3.1 职责分离原则

| 组件 | 职责范围 | 禁止职责 |
|------|----------|----------|
| **iOS App** | 音频采集、本地处理、UI 展示、CoreML 推理 | 存储用户凭证、直接访问云服务 |
| **Router** | 认证授权、凭证分发、任务调度、API 网关 | 处理音频数据、存储音频文件 |
| **Cloud Storage** | 音频存储、转录结果存储 | 业务逻辑处理 |
| **Supabase** | 声纹向量存储、用户数据持久化 | 音频处理 |

### 3.2 数据处理边界

```
┌─────────────────────────────────────────────────────────────────────────┐
│                        数据处理位置决策树                                 │
└─────────────────────────────────────────────────────────────────────────┘

数据类型判断
    │
    ├─ 音频原始数据 ──────────────► iOS 端处理（隐私保护）
    │   ├─ 格式转换
    │   ├─ 降噪处理
    │   ├─ VAD 切割
    │   └─ Embedding 提取
    │
    ├─ 认证凭证 ──────────────────► Router 生成（安全控制）
    │   ├─ JWT Token
    │   ├─ STS 临时凭证
    │   └─ SAS Token
    │
    ├─ 转录任务 ──────────────────► 云端处理（算力需求）
    │   └─ Azure Speech Services
    │
    ├─ 声纹检索 ──────────────────► Router + Supabase（向量计算）
    │   ├─ 1:N 匹配
    │   └─ Open-set 判定
    │
    └─ AI 生成 ───────────────────► Router + LLM（模型调用）
        ├─ 摘要生成
        ├─ 对话响应
        └─ 图片生成
```

### 3.3 安全边界原则

| 原则 | 实现方式 |
|------|----------|
| **最小权限** | STS 凭证仅允许访问特定路径，15 分钟过期 |
| **零信任** | Router 不接触音频数据，仅分发凭证 |
| **端侧推理** | WeSpeaker 在 iOS 端运行，Embedding 不含原始音频 |
| **传输加密** | 强制 HTTPS/TLS 1.3 |
| **存储加密** | Azure Encryption / R2 Encryption |
| **Token 隔离** | Keychain 存储，滑动过期机制 |

### 3.4 扩展性设计

```
┌─────────────────────────────────────────────────────────────────────────┐
│                        抽象层设计                                        │
└─────────────────────────────────────────────────────────────────────────┘

1. 云服务抽象层 (Provider Pattern)
   ┌─────────────────┐
   │ CloudProvider   │ ◄─── 抽象接口
   │ (Protocol/ABC)  │
   └────────┬────────┘
            │
    ┌───────┴───────┐
    │               │
    ▼               ▼
┌────────┐    ┌────────┐
│ Azure  │    │   R2   │ ◄─── 具体实现
│Provider│    │Provider│
└────────┘    └────────┘

2. 向量服务抽象层
   ┌─────────────────┐
   │ VectorService   │ ◄─── 抽象接口
   │ (Protocol/ABC)  │
   └────────┬────────┘
            │
    ┌───────┴───────┐
    │               │
    ▼               ▼
┌────────┐    ┌────────┐
│ Redis  │    │Supabase│ ◄─── 具体实现
│ Vector │    │pgvector│
└────────┘    └────────┘

3. 转录客户端抽象层 (iOS)
   ┌─────────────────────┐
   │TranscriptionClient  │ ◄─── Protocol
   └────────┬────────────┘
            │
    ┌───────┴───────┐
    │               │
    ▼               ▼
┌────────┐    ┌────────┐
│ Azure  │    │ Local  │ ◄─── 具体实现
│ Client │    │ Client │
└────────┘    └────────┘
```

---

## 4. API 边界定义

### 4.1 API 分类总览

| 类别 | 端点前缀 | 认证要求 | 职责 |
|------|----------|----------|------|
| **认证 API** | `/api/v1/auth` | 无 | Apple ID 登录 |
| **会话 API** | `/api/v1/sessions` | Bearer Token | 转录会话管理 |
| **凭证 API** | `/api/v1/sessions/{id}/*-token` | Bearer Token | 上传/下载凭证 |
| **声纹 API** | `/api/v1/voiceprint/*` | Bearer Token | 声纹管理和检索 |
| **Agent API** | `/api/v1/agents/*` | Bearer Token | AI 智能处理 |
| **摘要 API** | `/api/v1/summary` | Bearer Token | 文本摘要生成 |
| **管理 API** | `/api/v1/admin/*` | Admin Token | 系统管理 |

### 4.2 认证 API

#### POST /api/v1/auth/apple-login

**职责**: Apple ID 白名单认证，生成访问 Token

**请求**:
```json
{
  "appleUserId": "001234.abcdef...",
  "deviceInfo": {"platform": "iOS", "version": "17.0"},
  "language": "zh-CN",
  "apiVersion": "2.0"
}
```

**响应**:
```json
{
  "token": "base64_encoded_token",
  "userId": "001234.abcdef...",
  "expiresAt": "2099-12-31T23:59:59Z"
}
```

**边界约束**:
- Apple User ID 必须以 `00` 开头
- Token 有效期 24 小时，滑动过期
- 可配置白名单开关

### 4.3 会话 API

#### POST /api/v1/sessions

**职责**: 创建转录会话

**请求**:
```json
{
  "duration": 3600,
  "startTime": 1703900000,
  "metadata": {},
  "language": "zh-CN"
}
```

**响应**:
```json
{
  "sessionId": "sess_xxx",
  "status": "created",
  "requiresPreview": true,
  "expiresAt": "1703986400"
}
```

**边界约束**:
- duration 最大 18360 秒（5.1 小时）
- duration >= 1500 秒时启用预览模式
- 会话 23 小时滑动过期

#### GET /api/v1/sessions/{session_id}/transcribe-status/{segment_type}

**职责**: 查询转录任务状态

**响应**:
```json
{
  "sessionId": "sess_xxx",
  "segmentType": "full",
  "transcribeJobId": "job_xxx",
  "status": "COMPLETED",
  "progress": 100,
  "languageCode": "zh-CN"
}
```

### 4.4 凭证 API

#### POST /api/v1/sessions/{session_id}/upload-token

**职责**: 生成上传临时凭证（零信任核心）

**请求**:
```json
{
  "segmentType": "full",
  "filename": "recording.m4a",
  "contentType": "audio/m4a",
  "size": 10485760,
  "conversationHash": "abc123def456"
}
```

**响应**:
```json
{
  "sessionId": "sess_xxx",
  "provider": "azure",
  "credentials": {
    "accessKeyId": "<TEMPORARY_ACCESS_KEY>",
    "secretAccessKey": "<TEMPORARY_SECRET>",
    "sessionToken": "<SESSION_TOKEN>",
    "expiration": "2025-01-01T12:15:00Z"
  },
  "storage": {
    "provider": "azure",
    "bucket": "hemory-audio-bucket",
    "key": "user_id/conversation_hash/full.m4a",
    "uploadUrl": "https://presigned-url..."
  }
}
```

**边界约束**:
- 凭证有效期 15 分钟
- 路径限制: `uploads/{user_id}/{session_id}/*`
- 强制 SSE-KMS 加密
- 最大文件 500MB

#### POST /api/v1/sessions/{session_id}/download-token

**职责**: 生成下载临时凭证

**边界约束**:
- 凭证有效期 15 分钟
- 路径限制: `transcripts/{user_id}/{session_id}/*`

### 4.5 声纹 API

#### POST /api/v1/voiceprint/users

**职责**: 创建声纹用户

**请求**:
```json
{
  "tenant_id": "default",
  "external_user_id": "apple_user_123",
  "name": "张三"
}
```

#### POST /api/v1/voiceprint/voiceprints/{voiceprint_id}/enroll_embedding

**职责**: 注册 Embedding 到声纹

**请求**:
```json
{
  "tenant_id": "default",
  "embedding": [0.1, 0.2, ...],
  "update_mode": "append"
}
```

**边界约束**:
- Embedding 必须 256 维
- 不允许 NaN/Inf 值
- update_mode: append | replace

#### POST /api/v1/voiceprint/search_embedding

**职责**: 1:N 声纹检索

**请求**:
```json
{
  "tenant_id": "default",
  "embedding": [0.1, 0.2, ...],
  "top_k": 5,
  "threshold": 0.78,
  "margin": 0.05,
  "return_candidates": true
}
```

**响应**:
```json
{
  "tenant_id": "default",
  "result": {
    "decision": "MATCH",
    "voiceprint_id": "vp_xxx",
    "label": "He_abc1",
    "score": 0.85,
    "second_score": 0.72
  },
  "candidates": [...]
}
```

**边界约束**:
- Open-set 判定: threshold + margin + min_samples
- 过滤 disabled/deleted 的声纹和用户

### 4.6 Agent API

#### POST /api/v1/agents/{agent_id}/chat

**职责**: 执行 AI 对话（支持流式）

**请求**:
```json
{
  "conversation_id": "conv_xxx",
  "messages": [{"role": "user", "content": "..."}],
  "stream": true
}
```

**流式响应** (SSE):
```text
data: {"type": "start", "execution_id": "xxx"}
data: {"type": "token", "content": "Meeting"}
data: {"type": "done", "result_url": "https://..."}
```

#### POST /api/v1/agents/{agent_id}/generate_image

**职责**: 异步图片生成

**响应**:
```json
{
  "task_id": "task_xxx",
  "status": "pending"
}
```

### 4.7 摘要 API

#### POST /api/v1/summary

**职责**: 生成文本摘要

**请求**:
```json
{
  "text": "转录文本内容...",
  "segment_duration_seconds": 180
}
```

**响应**:
```json
{
  "summary": "[会议] 张三和李四讨论了...",
  "model": "google/gemini-3-flash-preview"
}
```

**边界约束**:
- 摘要不超过 200 字
- 自动添加分类标签
- 长文本自动截取首尾

---

## 5. 功能需求清单

### 5.1 功能分类与优先级定义

| 优先级 | 定义 | 交付要求 |
|--------|------|----------|
| **P0** | 核心功能，MVP 必需 | 首版必须交付 |
| **P1** | 重要功能，显著提升体验 | 首版尽量交付 |
| **P2** | 增强功能，锦上添花 | 后续版本交付 |

### 5.2 iOS App 功能需求

#### 5.2.1 蓝牙音频同步模块

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| BT-001 | 设备扫描 | P0 | 自动扫描附近的蓝牙录音设备 | ✅ |
| BT-002 | 设备配对 | P0 | 通过蓝牙 LE 进行安全配对 | ✅ |
| BT-003 | 文件列表获取 | P0 | 获取设备上的音频文件列表 | ✅ |
| BT-004 | 音频下载 | P0 | 下载 Opus 格式音频并转码为 WAV/MP3 | ✅ |
| BT-005 | 进度显示 | P1 | 显示同步进度（百分比、文件数） | ✅ |
| BT-006 | 断点续传 | P1 | 支持同步中断后续传 | ✅ |
| BT-007 | 设备状态监控 | P1 | 显示设备电量、存储空间、固件版本 | ✅ |
| BT-008 | WiFi 直连 | P2 | 通过 WiFi 直连实现更快传输 | ✅ |
| BT-009 | 自动同步 | P2 | 连接后自动开始同步新文件 | 🔲 |

#### 5.2.2 云转录模块

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| TR-001 | Apple ID 登录 | P0 | 使用 Sign in with Apple 进行认证 | ✅ |
| TR-002 | 录音功能 | P0 | 支持应用内录音（M4A 格式） | ✅ |
| TR-003 | 会话管理 | P0 | 创建转录会话并管理生命周期 | ✅ |
| TR-004 | 音频分段 | P0 | 长音频（>25分钟）自动分段处理 | ✅ |
| TR-005 | 直连上传 | P0 | 使用临时凭证直接上传到 Azure Blob/R2 | ✅ |
| TR-006 | 进度轮询 | P0 | 定期查询转录进度 | ✅ |
| TR-007 | 结果下载 | P0 | 直接从 Azure Blob/R2 下载转录结果 | ✅ |
| TR-008 | 字幕显示 | P1 | 展示带时间戳的转录文本 | ✅ |
| TR-009 | 云存储支持 | P1 | 支持 Azure Blob 和 Cloudflare R2 | ✅ |
| TR-010 | 离线缓存 | P1 | 转录结果本地缓存 | ✅ |
| TR-011 | 预览模式 | P2 | 长音频先转录头尾5分钟预览 | ✅ |

#### 5.2.3 本地音频处理模块

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| LP-001 | TTS 朗读 | P0 | 使用 AVSpeechSynthesizer 文本朗读 | ✅ |
| LP-002 | 后台播放 | P0 | 支持锁屏和后台继续播放 | ✅ |
| LP-003 | VAD 切割 | P0 | 基于 WebRTC VAD 自动分割长音频 | ✅ |
| LP-004 | 本地语音识别 | P0 | 使用 iOS Speech Framework 离线识别 | ✅ |
| LP-005 | 播放控制 | P1 | 支持播放、暂停、停止、跳转 | ✅ |
| LP-006 | 进度保存 | P1 | 记录播放位置，支持断点续播 | ✅ |
| LP-007 | 声音选择 | P1 | 支持多语言、多音色选择 | ✅ |
| LP-008 | 会话持久化 | P1 | 保存处理进度，支持断点续传 | ✅ |

#### 5.2.4 声纹识别模块

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| VP-001 | 声纹档案创建 | P0 | 为每个人创建声纹档案（支持性别标签） | ✅ |
| VP-002 | 多样本注册 | P0 | 批量注册多个音频样本（最少20秒） | ✅ |
| VP-003 | 1:N 检索 | P0 | 从音频中提取 Embedding 并匹配最相似的人 | ✅ |
| VP-004 | SRT 解析 | P0 | 解析转录结果中的说话人标签 | ✅ |
| VP-005 | 性别检测 | P1 | 基于基频（F0）分析判断性别 | ✅ |
| VP-006 | 智能片段选择 | P1 | 自动选择最佳注册样本（时间分布） | ✅ |
| VP-007 | 声纹档案管理 | P1 | 增删改查声纹档案和标签 | ✅ |
| VP-008 | 匹配可信度 | P1 | 显示匹配分数和阈值 | ✅ |
| VP-009 | 模型管理 | P2 | CoreML 模型加载和版本管理 | 🔲 |

#### 5.2.5 AI 智能对话模块

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| AI-001 | Agent 配置 | P0 | 获取可用的 AI Agent 列表和参数 | ✅ |
| AI-002 | 流式对话 | P0 | 支持 SSE 流式响应 | ✅ |
| AI-003 | 上下文管理 | P0 | 维护对话历史和会话 ID | ✅ |
| AI-004 | 摘要生成 | P0 | 生成不超过 200 字的智能摘要 | ✅ |
| AI-005 | 图片生成 | P1 | 根据对话生成插图 | ✅ |
| AI-006 | 建议提示词 | P1 | 显示智能提示词引导用户 | 🔲 |
| AI-007 | 成本估算 | P1 | 估算 Token 消耗和费用 | 🔲 |
| AI-008 | 语音输入 | P1 | 支持语音输入问题 | ✅ |
| AI-009 | 消息编辑 | P1 | 编辑和重新发送消息 | 🔲 |
| AI-010 | 缓存优化 | P2 | 基于 Session 的缓存提升性能 | ✅ |

### 5.3 Watch App 功能需求

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| WA-001 | 独立录音 | P0 | Watch 上直接录音（M4A格式） | ✅ |
| WA-002 | 波形显示 | P0 | 实时波形可视化 | ✅ |
| WA-003 | 文件列表 | P0 | 显示 Watch 本地文件 | ✅ |
| WA-004 | 音频播放 | P0 | 播放本地音频文件 | ✅ |
| WA-005 | 速度控制 | P1 | 播放速度 0.5×-2.0× | ✅ |
| WA-006 | 跳转控制 | P1 | 前进/后退 15 秒 | ✅ |
| WA-007 | iOS 同步 | P1 | 通过 WatchConnectivity 同步文件 | ✅ |
| WA-008 | Siri Shortcuts | P2 | 快捷指令支持 | 🔲 |
| WA-009 | Complications | P2 | Watch 表盘复杂功能 | 🔲 |

### 5.4 Router 后端功能需求

#### 5.4.1 认证与授权模块

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| AU-001 | Apple ID 认证 | P0 | Apple User ID 白名单认证 | ✅ |
| AU-002 | Token 生成 | P0 | HMAC-SHA256 签名 Token | ✅ |
| AU-003 | 滑动过期 | P0 | 每次验证延长 24 小时 | ✅ |
| AU-004 | 白名单开关 | P1 | 可配置白名单启用/禁用 | ✅ |

#### 5.4.2 会话管理模块

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| SM-001 | 会话创建 | P0 | 创建转录会话 | ✅ |
| SM-002 | 状态管理 | P0 | 会话生命周期状态机 | ✅ |
| SM-003 | 预览机制 | P0 | 长音频预览模式 | ✅ |
| SM-004 | 滑动过期 | P0 | 会话 23 小时滑动过期 | ✅ |

#### 5.4.3 凭证生成模块

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| CR-001 | 上传凭证 | P0 | Azure SAS / R2 Presigned URL 临时凭证 | ✅ |
| CR-002 | 下载凭证 | P0 | 转录结果下载凭证 | ✅ |
| CR-003 | 路径限制 | P0 | 内联策略限制访问路径 | ✅ |
| CR-004 | 存储加密 | P0 | 强制服务端加密 | ✅ |

#### 5.4.4 转写调度模块

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| TS-001 | Azure Speech | P0 | Azure 批量转写任务调度 | ✅ |
| TS-002 | 本地转录 | P1 | iOS Speech Framework 离线识别 | ✅ |
| TS-003 | 状态查询 | P0 | 转写任务状态轮询 | ✅ |
| TS-004 | R2 存储支持 | P1 | Cloudflare R2 存储支持 | ✅ |

#### 5.4.5 声纹检索模块

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| VR-001 | 用户管理 | P0 | 声纹用户 CRUD | ✅ |
| VR-002 | 声纹管理 | P0 | 声纹档案 CRUD | ✅ |
| VR-003 | Embedding 注册 | P0 | 注册 256 维向量 | ✅ |
| VR-004 | 1:N 检索 | P0 | 向量相似度检索 | ✅ |
| VR-005 | Open-set 判定 | P0 | threshold + margin 判定 | ✅ |
| VR-006 | 租户配置 | P1 | 多租户参数配置 | ✅ |

#### 5.4.6 AI Agent 模块

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| AG-001 | Agent 配置 | P0 | YAML + Markdown 配置 | ✅ |
| AG-002 | 流式响应 | P0 | SSE 流式文本生成 | ✅ |
| AG-003 | 多步骤 Agent | P1 | 复杂多步骤处理流程 | ✅ |
| AG-004 | 图片生成 | P1 | Gemini 图像生成 | ✅ |
| AG-005 | 结果缓存 | P1 | 7 天缓存机制 | ✅ |
| AG-006 | 国际化 | P1 | 多语言 Prompt 支持 | ✅ |

#### 5.4.7 摘要生成模块

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| SU-001 | 文本摘要 | P0 | 生成 ≤200 字摘要 | ✅ |
| SU-002 | 分类标签 | P0 | 自动识别对话类型 | ✅ |
| SU-003 | 长文本处理 | P1 | 智能截取首尾内容 | ✅ |

### 5.5 功能统计

| 模块 | P0 | P1 | P2 | 已完成 | 完成率 |
|------|----|----|----|----|--------|
| 蓝牙同步 | 4 | 3 | 2 | 8 | 89% |
| 云转录 | 7 | 3 | 1 | 11 | 100% |
| 本地处理 | 4 | 4 | 0 | 8 | 100% |
| 声纹识别 | 4 | 4 | 1 | 8 | 89% |
| AI 对话 | 4 | 5 | 1 | 6 | 60% |
| Watch App | 4 | 3 | 2 | 7 | 78% |
| Router 认证 | 3 | 1 | 0 | 4 | 100% |
| Router 会话 | 4 | 0 | 0 | 4 | 100% |
| Router 凭证 | 4 | 0 | 0 | 4 | 100% |
| Router 转写 | 2 | 2 | 0 | 4 | 100% |
| Router 声纹 | 5 | 1 | 0 | 6 | 100% |
| Router Agent | 2 | 4 | 0 | 6 | 100% |
| Router 摘要 | 2 | 1 | 0 | 3 | 100% |
| **总计** | **49** | **31** | **7** | **79** | **91%** |

---

## 6. 数据模型

### 6.0 Local First 设计原则

**核心理念**：数据以目录和纯文件形式存储，确保可移植性、可读性和长期兼容性。

| 原则 | 说明 |
|------|------|
| **文件即数据** | 所有数据以 JSON/iCal/SRT/纯文本文件存储，无私有格式 |
| **目录即结构** | 目录层级反映数据关系，无需数据库索引 |
| **时间戳命名** | 文件名包含 ISO8601 时间戳，天然有序 |
| **元数据伴随** | 每个资源目录包含 `meta.json` 描述文件 |
| **增量同步** | 基于文件修改时间和哈希的增量同步 |
| **最小数据库** | 仅向量检索（pgvector）和临时状态（Redis）使用数据库 |

### 6.1 iOS 端文件系统结构

```
~/Documents/Hemory/
├── config.json                          # 全局配置
├── user.json                            # 用户信息（Apple ID 等）
│
├── conversations/                       # 会话目录（按日期分组）
│   ├── 2025/
│   │   ├── 12/
│   │   │   ├── 30/
│   │   │   │   ├── 2025-12-30T14-00-00_sess_abc123/
│   │   │   │   │   ├── meta.json        # 会话元数据
│   │   │   │   │   ├── audio/
│   │   │   │   │   │   ├── full.m4a     # 完整音频
│   │   │   │   │   │   ├── header.m4a   # 预览头部
│   │   │   │   │   │   └── footer.m4a   # 预览尾部
│   │   │   │   │   ├── transcript/
│   │   │   │   │   │   ├── full.srt     # 完整字幕
│   │   │   │   │   │   ├── full.json    # 结构化转录
│   │   │   │   │   │   └── speakers.json # 说话人标注
│   │   │   │   │   ├── summary.md       # AI 摘要
│   │   │   │   │   ├── schedule.ics     # 关联日程
│   │   │   │   │   └── agents/          # Agent 生成结果
│   │   │   │   │       ├── 2025-12-30_story_001.json
│   │   │   │   │       ├── 2025-12-30_story_001.md
│   │   │   │   │       ├── 2025-12-30_story_001.html
│   │   │   │   │       ├── 2025-12-30_story_001_cover.png
│   │   │   │   │       ├── 2025-12-30_illustrator_001.png
│   │   │   │   │       └── 2025-12-30_summary_001.md
│   │   │   │   └── index.json           # 当日会话索引
│   │   │   └── index.json               # 当月会话索引
│   │   └── index.json                   # 当年会话索引
│   └── index.json                       # 全局会话索引
│
├── voiceprints/                         # 声纹档案
│   ├── index.json                       # 声纹索引
│   ├── vp_001_张三/
│   │   ├── meta.json                    # 档案元数据
│   │   ├── samples/                     # 音频样本
│   │   │   ├── sample_001.wav
│   │   │   └── sample_002.wav
│   │   └── embeddings.json              # 本地 embedding 缓存
│   └── vp_002_李四/
│       └── ...
│
├── calendars/                           # 日历数据
│   ├── sources.json                     # 日历源配置
│   ├── imported/                        # 导入的外部日历
│   │   ├── icloud_work.ics
│   │   └── google_personal.ics
│   ├── local/                           # 本地会话日程
│   │   └── hemory_sessions.ics
│   └── cache/                           # 同步缓存
│       └── sync_state.json
│
├── recordings/                          # 本地录音（未处理）
│   └── 2025-12-30T14-30-00.m4a
│
├── bluetooth/                           # 蓝牙设备同步
│   ├── devices.json                     # 已配对设备
│   └── pending/                         # 待同步文件
│       └── device_001/
│           └── ...
│
└── cache/                               # 临时缓存
    ├── thumbnails/
    └── search_index.json                # 本地搜索索引
```

### 6.2 核心元数据文件格式

#### 6.2.1 会话元数据 (meta.json)

```json
{
  "version": "2.0",
  "id": "sess_abc123",
  "created_at": "2025-12-30T14:00:00+08:00",
  "updated_at": "2025-12-30T15:30:00+08:00",
  "duration_seconds": 3600,
  "status": "completed",
  "language": "zh-CN",
  
  "audio": {
    "format": "m4a",
    "sample_rate": 44100,
    "channels": 1,
    "files": ["full.m4a"]
  },
  
  "transcript": {
    "provider": "azure",
    "job_id": "job_xxx",
    "completed_at": "2025-12-30T14:45:00+08:00"
  },
  
  "schedule": {
    "linked_event_id": "evt_xxx",
    "title": "项目周会",
    "attendees": ["张三", "李四"],
    "category": "工作/项目A"
  },
  
  "speakers": [
    {"label": "Speaker_1", "voiceprint_id": "vp_001", "name": "张三"},
    {"label": "Speaker_2", "voiceprint_id": null, "name": null}
  ],
  
  "tags": ["会议", "项目A"],
  "summary_generated": true,
  "cloud_synced": true,
  "cloud_path": "user_xxx/conversations/2025/12/30/sess_abc123/"
}
```

#### 6.2.2 声纹档案元数据 (meta.json)

```json
{
  "version": "2.0",
  "id": "vp_001",
  "created_at": "2025-12-01T10:00:00+08:00",
  "updated_at": "2025-12-30T14:00:00+08:00",
  
  "profile": {
    "label": "He_张三",
    "name": "张三",
    "gender": "male",
    "description": "项目组成员"
  },
  
  "avatar": {
    "photo": "photo.jpg",
    "persona": "male_elder",
    "custom_reference": "reference.jpg"
  },
  
  "samples": {
    "count": 5,
    "total_duration_seconds": 45,
    "files": [
      {"name": "sample_001.wav", "duration": 10, "created_at": "2025-12-01T10:00:00+08:00"},
      {"name": "sample_002.wav", "duration": 8, "created_at": "2025-12-15T14:00:00+08:00"}
    ]
  },
  
  "embedding": {
    "model": "wespeaker_v2",
    "dimension": 256,
    "centroid_updated_at": "2025-12-30T14:00:00+08:00"
  },
  
  "status": "active",
  "cloud_synced": true
}
```

**avatar.persona 可选值（用于 AI 生图时的默认参考人像）**：

| 类别 | persona 值 | 说明 |
|------|------------|------|
| **男性** | `male_elder` | 男长辈（父亲/叔伯辈） |
| | `male_leader` | 男领导/上司 |
| | `male_colleague` | 男同事 |
| | `male_friend` | 男性朋友 |
| | `male_youth` | 男青年 |
| | `male_child` | 男孩 |
| **女性** | `female_elder` | 女长辈（母亲/阿姨辈） |
| | `female_leader` | 女领导/上司 |
| | `female_colleague` | 女同事 |
| | `female_girlfriend` | 女朋友 |
| | `female_friend` | 女性朋友 |
| | `female_youth` | 女青年 |
| | `female_child` | 女孩 |
| **通用** | `neutral` | 中性/未指定 |

#### 6.2.4 Agent 生成结果文件命名规范

**文件命名格式**: `{YYYY-MM-DD}_{agent_name}_{sequence}.{ext}`

| 组成部分 | 说明 | 示例 |
|----------|------|------|
| `YYYY-MM-DD` | 生成日期 | `2025-12-30` |
| `agent_name` | Agent 名称 | `story`, `illustrator`, `summary` |
| `sequence` | 序号（同日同 Agent 多次生成） | `001`, `002` |
| `ext` | 文件扩展名 | `json`, `md`, `html`, `png` |

**Agent 结果元数据 (JSON 文件内容)**:

```json
{
  "version": "2.0",
  "id": "result_xxx",
  "agent_id": "story",
  "agent_name": "故事生成器",
  "created_at": "2025-12-30T14:30:00+08:00",
  
  "input": {
    "conversation_id": "sess_abc123",
    "prompt": "把这段对话改编成一个温馨的故事",
    "context_length": 2048
  },
  
  "output": {
    "text_file": "2025-12-30_story_001.md",
    "html_file": "2025-12-30_story_001.html",
    "images": [
      "2025-12-30_story_001_cover.png",
      "2025-12-30_story_001_scene1.png"
    ]
  },
  
  "metadata": {
    "model": "google/gemini-2.0-flash",
    "tokens_used": 1500,
    "generation_time_ms": 3200,
    "image_model": "gemini-imagen"
  },
  
  "speakers_referenced": [
    {"voiceprint_id": "vp_001", "name": "张三", "persona": "male_elder"},
    {"voiceprint_id": "vp_002", "name": "李四", "persona": "male_colleague"}
  ]
}
```

**支持的 Agent 类型与输出格式**:

| Agent | 输出格式 | 说明 |
|-------|----------|------|
| `story` | JSON + MD + HTML + PNG | 故事生成（含插图） |
| `illustrator` | JSON + PNG | 场景插图生成 |
| `summary` | JSON + MD | 会议摘要 |
| `mindmap` | JSON + MD + HTML | 思维导图 |
| `action_items` | JSON + MD | 待办事项提取 |
| `transcript_polish` | JSON + MD | 转录文本润色 |

#### 6.2.3 日历源配置 (sources.json)

```json
{
  "version": "2.0",
  "sources": [
    {
      "id": "src_001",
      "type": "caldav",
      "name": "iCloud 工作日历",
      "url": "https://caldav.icloud.com/xxx/calendars/work/",
      "auth_type": "app_password",
      "enabled": true,
      "sync_range_days": {"past": 30, "future": 365},
      "last_sync": "2025-12-30T12:00:00+08:00",
      "sync_token": "xxx"
    },
    {
      "id": "src_002",
      "type": "ics_url",
      "name": "Google 个人日历",
      "url": "https://calendar.google.com/xxx.ics",
      "enabled": true,
      "last_sync": "2025-12-30T08:00:00+08:00",
      "etag": "xxx"
    }
  ],
  "feed": {
    "enabled": true,
    "token": "random_secure_token",
    "url": "https://api.hemory.app/calendar/feed/{token}"
  }
}
```

### 6.3 Watch 端文件系统结构

```
~/Documents/Hemory/                      # Watch 独立存储
├── config.json                          # Watch 配置
├── recordings/                          # Watch 录音
│   ├── 2025-12-30T14-30-00.m4a
│   └── 2025-12-30T16-00-00.m4a
├── pending_sync/                        # 待同步到 iOS
│   └── manifest.json                    # 同步清单
└── cache/
    └── recent_sessions.json             # 最近会话缓存（从 iOS 同步）
```

#### Watch 同步清单 (manifest.json)

```json
{
  "version": "2.0",
  "device_id": "watch_xxx",
  "last_sync": "2025-12-30T12:00:00+08:00",
  "pending_files": [
    {
      "path": "recordings/2025-12-30T14-30-00.m4a",
      "size_bytes": 1048576,
      "created_at": "2025-12-30T14:30:00+08:00",
      "checksum": "sha256:xxx"
    }
  ],
  "sync_status": "pending"
}
```

### 6.4 iOS 端核心实体（映射文件结构）

```swift
// 会话实体 - 映射到 conversations/{date}/{session_id}/
struct Conversation: Codable {
    let id: String
    let createdAt: Date
    let updatedAt: Date
    let durationSeconds: Int
    let status: ConversationStatus
    let language: String
    
    // 文件路径（相对于会话目录）
    let audioFiles: [String]
    let transcriptFile: String?
    let summaryFile: String?
    let scheduleFile: String?
    
    // 关联数据
    let schedule: ScheduleLink?
    let speakers: [SpeakerMapping]
    let tags: [String]
    
    // 同步状态
    let cloudSynced: Bool
    let cloudPath: String?
    
    // 计算属性：本地目录路径
    var localDirectory: URL { ... }
}

// 声纹档案 - 映射到 voiceprints/{vp_id}/
struct VoiceprintProfile: Codable {
    let id: String
    let label: String
    let name: String?
    let gender: Gender?
    let description: String?
    
    // 头像与人物图标
    let avatar: AvatarInfo?
    
    let sampleCount: Int
    let totalDurationSeconds: Int
    
    let status: ProfileStatus
    let cloudSynced: Bool
    
    var localDirectory: URL { ... }
}

// 头像信息
struct AvatarInfo: Codable {
    let photo: String?              // 照片文件名
    let persona: PersonaType        // 人物图标类型
    let customReference: String?    // 自定义参考图片（用于 AI 生图）
}

// 人物图标类型（用于 AI 生图时的默认参考人像）
enum PersonaType: String, Codable {
    // 男性
    case maleElder = "male_elder"           // 男长辈
    case maleLeader = "male_leader"         // 男领导
    case maleColleague = "male_colleague"   // 男同事
    case maleFriend = "male_friend"         // 男性朋友
    case maleYouth = "male_youth"           // 男青年
    case maleChild = "male_child"           // 男孩
    
    // 女性
    case femaleElder = "female_elder"       // 女长辈
    case femaleLeader = "female_leader"     // 女领导
    case femaleColleague = "female_colleague" // 女同事
    case femaleGirlfriend = "female_girlfriend" // 女朋友
    case femaleFriend = "female_friend"     // 女性朋友
    case femaleYouth = "female_youth"       // 女青年
    case femaleChild = "female_child"       // 女孩
    
    // 通用
    case neutral = "neutral"                // 中性/未指定
}

// 日程关联
struct ScheduleLink: Codable {
    let linkedEventId: String?
    let title: String
    let attendees: [String]?
    let category: String?
    let startTime: Date
    let endTime: Date
}

// 说话人映射
struct SpeakerMapping: Codable {
    let label: String           // SRT 中的标签
    let voiceprintId: String?   // 关联的声纹 ID
    let name: String?           // 显示名称
}
```

### 6.5 服务端文件系统结构（云存储）

**设计原则**：服务端采用与客户端镜像的目录结构，便于双向同步和数据迁移。

```
azure-blob://hemory-data/{user_id}/       # 或 r2://hemory-data/{user_id}/
├── manifest.json                        # 用户数据清单
├── sync_state.json                      # 同步状态
│
├── conversations/                       # 会话数据（镜像客户端结构）
│   └── 2025/12/30/
│       └── 2025-12-30T14-00-00_sess_abc123/
│           ├── meta.json
│           ├── audio/
│           │   └── full.m4a
│           ├── transcript/
│           │   ├── full.srt
│           │   └── full.json
│           └── summary.md
│
├── voiceprints/                         # 声纹数据
│   ├── index.json
│   └── vp_001_张三/
│       ├── meta.json
│       └── samples/
│           └── sample_001.wav
│
└── calendars/                           # 日历数据
    ├── sources.json
    └── local/
        └── hemory_sessions.ics
```

### 6.6 服务端数据模型（最小化数据库）

**数据库使用原则**：仅用于无法用文件高效实现的场景。

| 存储类型 | 用途 | 理由 |
|----------|------|------|
| **Redis** | 临时状态、Token、任务队列 | 高性能临时存储，无需持久化 |
| **pgvector** | 声纹向量检索 | 向量相似度搜索必须用数据库 |
| **Azure Blob/R2** | 所有持久化数据 | 文件形式，可导出、可迁移 |

#### 6.6.1 Redis 存储（仅临时状态）

```python
# Redis Key 设计 - 仅存储临时/易失数据
REDIS_KEYS = {
    # 认证（24h 过期）
    "auth_token:{token}": "user_id",
    "user_token:{user_id}": "token",
    
    # 转录任务状态（7d 过期，完成后写入文件）
    "transcribe:{job_id}": {
        "status": "processing",
        "progress": 50,
        "started_at": "...",
    },
    
    # 上传会话（23h 过期）
    "upload_session:{session_id}": {
        "user_id": "...",
        "expires_at": "...",
    },
}
# 注意：任务完成后，结果写入 Azure Blob/R2 文件，Redis 仅保留状态
```

#### 6.6.2 pgvector 存储（仅向量检索）

```sql
-- 最小化表结构：仅存储向量和引用
CREATE TABLE voiceprint_embeddings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id TEXT NOT NULL,              -- 用户 ID
    voiceprint_id TEXT NOT NULL,        -- 对应文件系统中的声纹 ID
    label TEXT NOT NULL,                -- 显示标签
    embedding VECTOR(256) NOT NULL,     -- 256 维向量
    created_at TIMESTAMPTZ DEFAULT NOW(),
    
    -- 元数据存储在文件系统，这里只存检索必需字段
    UNIQUE(user_id, voiceprint_id)
);

-- 向量索引
CREATE INDEX ON voiceprint_embeddings 
USING ivfflat (embedding vector_cosine_ops) WITH (lists = 100);

-- 租户配置（可选，也可存文件）
CREATE TABLE tenant_configs (
    tenant_id TEXT PRIMARY KEY,
    threshold FLOAT DEFAULT 0.78,
    margin FLOAT DEFAULT 0.05,
    top_k INT DEFAULT 5
);
```

### 6.7 同步协议设计

#### 6.7.1 同步清单 (manifest.json)

```json
{
  "version": "2.0",
  "user_id": "user_xxx",
  "last_full_sync": "2025-12-30T12:00:00+08:00",
  "sync_cursor": "2025-12-30T14:00:00+08:00",
  
  "statistics": {
    "total_conversations": 156,
    "total_voiceprints": 12,
    "total_storage_bytes": 5368709120
  },
  
  "recent_changes": [
    {
      "path": "conversations/2025/12/30/sess_abc123/",
      "action": "created",
      "timestamp": "2025-12-30T14:00:00+08:00",
      "checksum": "sha256:xxx"
    }
  ]
}
```

#### 6.7.2 增量同步流程

```
┌─────────────────────────────────────────────────────────────────────────┐
│                     Local First 增量同步流程                              │
└─────────────────────────────────────────────────────────────────────────┘

iOS App                         Router                      Cloud Storage
   │                              │                              │
   │ 1. GET /sync/manifest        │                              │
   │─────────────────────────────►│                              │
   │                              │ 2. 读取 manifest.json        │
   │                              │─────────────────────────────►│
   │                              │                              │
   │ 3. 返回 manifest + cursor    │                              │
   │◄─────────────────────────────│                              │
   │                              │                              │
   │ 4. 本地对比，计算差异         │                              │
   │                              │                              │
   │ 5. POST /sync/upload-batch   │                              │
   │   (变更文件列表 + checksum)   │                              │
   │─────────────────────────────►│                              │
   │                              │ 6. 生成批量上传凭证          │
   │                              │─────────────────────────────►│
   │                              │                              │
   │ 7. 返回 presigned URLs       │                              │
   │◄─────────────────────────────│                              │
   │                              │                              │
   │ 8. 并行上传变更文件          │                              │
   │─────────────────────────────────────────────────────────────►│
   │                              │                              │
   │ 9. POST /sync/complete       │                              │
   │─────────────────────────────►│                              │
   │                              │ 10. 更新 manifest.json       │
   │                              │─────────────────────────────►│
   │                              │                              │
```

### 6.8 文件格式规范

| 文件类型 | 格式 | 说明 |
|----------|------|------|
| 元数据 | JSON | UTF-8 编码，带 version 字段 |
| 音频 | M4A/WAV | M4A 用于存储，WAV 用于处理 |
| 转录 | SRT + JSON | SRT 通用字幕，JSON 结构化数据 |
| 日程 | iCalendar (.ics) | RFC 5545 标准 |
| 摘要 | Markdown | 纯文本，便于阅读和编辑 |
| 索引 | JSON | 加速本地查询 |

### 6.9 数据备份与恢复

#### 6.9.1 备份包结构

**备份文件格式**: `hemory_backup_{YYYY-MM-DD}_{device_name}.zip`

```
hemory_backup_2025-12-30_iPhone.zip
├── manifest.json                        # 备份清单（必需）
├── checksum.sha256                      # 完整性校验文件
│
├── conversations/                       # 会话数据
│   └── ... (完整目录结构)
├── voiceprints/                         # 声纹档案
│   └── ...
├── calendars/                           # 日历数据
│   └── ...
├── settings/                            # 用户设置
│   ├── preferences.json
│   ├── agents_config.json
│   └── sync_settings.json
└── cache/                               # 可选：缓存数据
    └── ...
```

#### 6.9.2 备份清单 (manifest.json)

```json
{
  "version": "2.0",
  "backup_id": "backup_xxx",
  "created_at": "2025-12-30T15:00:00+08:00",
  
  "source": {
    "device_id": "iphone_xxx",
    "device_name": "Bruce's iPhone 16 Pro",
    "device_type": "iphone",
    "os_version": "iOS 18.2",
    "app_version": "2.0.0"
  },
  
  "content": {
    "conversations": {
      "count": 156,
      "total_size_bytes": 524288000,
      "date_range": {
        "earliest": "2025-01-15T10:00:00+08:00",
        "latest": "2025-12-30T14:30:00+08:00"
      }
    },
    "voiceprints": {
      "count": 25,
      "total_size_bytes": 10485760
    },
    "calendars": {
      "sources_count": 3,
      "events_count": 450
    },
    "recordings": {
      "count": 12,
      "total_size_bytes": 104857600
    },
    "agents_results": {
      "count": 89,
      "total_size_bytes": 52428800
    }
  },
  
  "options": {
    "include_audio": true,
    "include_cache": false,
    "compression_level": "balanced",
    "encryption": {
      "enabled": true,
      "method": "AES-256-GCM",
      "key_derivation": "PBKDF2"
    }
  },
  
  "integrity": {
    "total_files": 1250,
    "total_size_bytes": 692060160,
    "checksum_algorithm": "SHA-256",
    "manifest_checksum": "sha256:abc123..."
  }
}
```

#### 6.9.3 备份选项

| 选项 | 说明 | 默认值 |
|------|------|--------|
| `include_audio` | 包含原始音频文件 | true |
| `include_transcripts` | 包含转录结果 | true |
| `include_voiceprints` | 包含声纹档案 | true |
| `include_agents_results` | 包含 Agent 生成结果 | true |
| `include_calendars` | 包含日历数据 | true |
| `include_settings` | 包含用户设置 | true |
| `include_cache` | 包含缓存数据 | false |
| `compression_level` | 压缩级别 (none/fast/balanced/max) | balanced |
| `encryption_enabled` | 启用加密 | true |
| `date_range` | 按日期范围筛选 | 全部 |

#### 6.9.4 Swift 备份/恢复接口

```swift
// 备份管理器
class BackupManager {
    
    // MARK: - 备份导出
    
    /// 创建完整备份
    func createFullBackup(
        options: BackupOptions,
        password: String?,
        progress: @escaping (BackupProgress) -> Void
    ) async throws -> URL
    
    /// 创建增量备份（基于上次备份）
    func createIncrementalBackup(
        basedOn lastBackupId: String,
        options: BackupOptions,
        progress: @escaping (BackupProgress) -> Void
    ) async throws -> URL
    
    /// 导出单个会话
    func exportConversation(
        id: String,
        includeAudio: Bool,
        destination: URL
    ) async throws
    
    /// 导出选定的会话
    func exportConversations(
        ids: [String],
        options: BackupOptions,
        destination: URL
    ) async throws
    
    // MARK: - 备份恢复
    
    /// 验证备份文件完整性
    func validateBackup(at url: URL, password: String?) async throws -> BackupValidationResult
    
    /// 预览备份内容（不实际恢复）
    func previewBackup(at url: URL, password: String?) async throws -> BackupManifest
    
    /// 完整恢复（覆盖现有数据）
    func restoreFullBackup(
        from url: URL,
        password: String?,
        progress: @escaping (RestoreProgress) -> Void
    ) async throws
    
    /// 选择性恢复
    func restoreSelective(
        from url: URL,
        password: String?,
        items: RestoreSelection,
        conflictStrategy: ConflictResolution,
        progress: @escaping (RestoreProgress) -> Void
    ) async throws
    
    /// 合并恢复（保留现有数据，合并备份数据）
    func restoreMerge(
        from url: URL,
        password: String?,
        conflictStrategy: ConflictResolution,
        progress: @escaping (RestoreProgress) -> Void
    ) async throws
    
    // MARK: - 备份管理
    
    /// 列出本地备份
    func listLocalBackups() -> [BackupInfo]
    
    /// 删除备份
    func deleteBackup(id: String) throws
    
    /// 获取备份存储位置
    func getBackupDirectory() -> URL
}

// 备份选项
struct BackupOptions {
    var includeAudio: Bool = true
    var includeTranscripts: Bool = true
    var includeVoiceprints: Bool = true
    var includeAgentsResults: Bool = true
    var includeCalendars: Bool = true
    var includeSettings: Bool = true
    var includeCache: Bool = false
    var compressionLevel: CompressionLevel = .balanced
    var encryptionEnabled: Bool = true
    var dateRange: DateRange? = nil
}

enum CompressionLevel: String, Codable {
    case none = "none"
    case fast = "fast"
    case balanced = "balanced"
    case max = "max"
}

// 备份进度
struct BackupProgress {
    let phase: BackupPhase
    let currentFile: String?
    let processedFiles: Int
    let totalFiles: Int
    let processedBytes: Int64
    let totalBytes: Int64
    var progress: Double { Double(processedFiles) / Double(totalFiles) }
}

enum BackupPhase {
    case preparing
    case collectingFiles
    case compressing
    case encrypting
    case finalizing
    case completed
}

// 恢复选择
struct RestoreSelection {
    var conversations: [String]?      // nil = 全部, [] = 不恢复
    var voiceprints: [String]?
    var calendars: Bool = true
    var settings: Bool = true
    var agentsResults: Bool = true
}

// 备份验证结果
struct BackupValidationResult {
    let isValid: Bool
    let manifest: BackupManifest?
    let errors: [BackupValidationError]
    let warnings: [String]
}

enum BackupValidationError {
    case corruptedFile(path: String)
    case checksumMismatch(path: String)
    case missingFile(path: String)
    case invalidManifest
    case unsupportedVersion(version: String)
    case decryptionFailed
}
```

#### 6.9.5 恢复策略

| 策略 | 说明 | 适用场景 |
|------|------|----------|
| `fullRestore` | 完全覆盖，清除现有数据后恢复 | 新设备、重置后恢复 |
| `mergeNewerWins` | 合并，冲突时备份版本优先 | 从旧备份恢复丢失数据 |
| `mergeLocalWins` | 合并，冲突时本地版本优先 | 补充缺失数据 |
| `selectiveRestore` | 用户选择恢复哪些数据 | 部分数据恢复 |

#### 6.9.6 恢复流程

```
┌─────────────────────────────────────────────────────────────────────────┐
│                          备份恢复流程                                     │
└─────────────────────────────────────────────────────────────────────────┘

用户                        App                         文件系统
 │                           │                              │
 │ 1. 选择备份文件           │                              │
 │──────────────────────────►│                              │
 │                           │ 2. 读取 manifest.json        │
 │                           │─────────────────────────────►│
 │                           │                              │
 │ 3. 显示备份预览           │                              │
 │◄──────────────────────────│                              │
 │                           │                              │
 │ 4. 选择恢复策略           │                              │
 │──────────────────────────►│                              │
 │                           │                              │
 │ 5. 输入密码（如加密）     │                              │
 │──────────────────────────►│                              │
 │                           │ 6. 验证完整性                │
 │                           │─────────────────────────────►│
 │                           │                              │
 │                           │ 7. 解压/解密                 │
 │                           │─────────────────────────────►│
 │                           │                              │
 │                           │ 8. 冲突检测                  │
 │                           │─────────────────────────────►│
 │                           │                              │
 │ 9. 显示冲突（如有）       │                              │
 │◄──────────────────────────│                              │
 │                           │                              │
 │ 10. 确认/解决冲突         │                              │
 │──────────────────────────►│                              │
 │                           │ 11. 写入文件                 │
 │                           │─────────────────────────────►│
 │                           │                              │
 │                           │ 12. 重建索引                 │
 │                           │─────────────────────────────►│
 │                           │                              │
 │ 13. 恢复完成              │                              │
 │◄──────────────────────────│                              │
```

#### 6.9.7 自动备份

```swift
// 自动备份配置
struct AutoBackupConfig: Codable {
    var enabled: Bool = true
    var frequency: BackupFrequency = .weekly
    var keepCount: Int = 3                    // 保留最近 N 个备份
    var backupOnWiFiOnly: Bool = true
    var backupWhenCharging: Bool = true
    var includeAudio: Bool = true
    var encryptionEnabled: Bool = true
    var backupToiCloud: Bool = true           // 备份文件存到 iCloud
}

enum BackupFrequency: String, Codable {
    case daily = "daily"
    case weekly = "weekly"
    case monthly = "monthly"
    case manual = "manual"
}
```

#### 6.9.8 功能需求

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| BK-001 | 完整备份 | P0 | 导出所有数据为 ZIP 包 | 🔲 |
| BK-002 | 加密备份 | P0 | AES-256 加密保护备份 | 🔲 |
| BK-003 | 备份验证 | P0 | SHA-256 校验完整性 | 🔲 |
| BK-004 | 完整恢复 | P0 | 从备份完全恢复数据 | 🔲 |
| BK-005 | 选择性恢复 | P1 | 选择恢复部分数据 | 🔲 |
| BK-006 | 合并恢复 | P1 | 合并备份与现有数据 | 🔲 |
| BK-007 | 增量备份 | P1 | 仅备份变更数据 | 🔲 |
| BK-008 | 自动备份 | P2 | 定时自动备份 | 🔲 |
| BK-009 | iCloud 备份 | P2 | 备份文件存储到 iCloud | 🔲 |
| BK-010 | 跨设备恢复 | P1 | 在新设备上恢复备份 | 🔲 |

### 6.10 iCloud 多设备同步

#### 6.10.1 设计原则

| 原则 | 说明 |
|------|------|
| **iCloud Drive 优先** | 使用 iCloud Drive 存储用户数据，自动同步到所有设备 |
| **离线优先** | 本地操作立即生效，后台异步同步 |
| **冲突检测** | 基于版本号和时间戳检测冲突 |
| **最终一致性** | 允许短暂不一致，保证最终数据一致 |
| **用户可控** | 冲突时提示用户选择保留版本 |

#### 6.10.2 iCloud 容器结构

```
iCloud Drive/Hemory/
├── .sync/                               # 同步元数据（隐藏）
│   ├── device_registry.json             # 设备注册表
│   ├── sync_log.json                    # 同步日志
│   └── conflicts/                       # 冲突文件暂存
│       └── {conflict_id}/
│           ├── local_version.json
│           └── remote_version.json
│
├── conversations/                       # 会话数据（与本地结构一致）
│   └── ...
├── voiceprints/                         # 声纹档案
│   └── ...
├── calendars/                           # 日历数据
│   └── ...
└── settings/                            # 用户设置
    └── preferences.json
```

#### 6.10.3 版本控制机制

**文件版本元数据**（嵌入每个 meta.json）：

```json
{
  "version_control": {
    "schema_version": "2.0",
    "revision": 15,
    "revision_id": "rev_abc123",
    "created_at": "2025-12-01T10:00:00+08:00",
    "updated_at": "2025-12-30T14:30:00+08:00",
    "updated_by": {
      "device_id": "iphone_xxx",
      "device_name": "Bruce's iPhone 16 Pro"
    },
    "checksum": "sha256:abc123...",
    "parent_revision_id": "rev_xyz789",
    "merge_history": [
      {
        "merged_at": "2025-12-28T10:00:00+08:00",
        "from_revision": "rev_def456",
        "strategy": "newer_wins"
      }
    ]
  }
}
```

**版本控制字段说明**：

| 字段 | 类型 | 说明 |
|------|------|------|
| `revision` | Int | 递增版本号，每次修改 +1 |
| `revision_id` | String | 唯一版本标识（UUID） |
| `updated_by.device_id` | String | 修改设备 ID |
| `checksum` | String | 文件内容 SHA256 哈希 |
| `parent_revision_id` | String | 父版本 ID（用于检测分叉） |
| `merge_history` | Array | 合并历史记录 |

#### 6.10.4 设备注册表 (device_registry.json)

```json
{
  "version": "2.0",
  "user_id": "user_xxx",
  "devices": [
    {
      "device_id": "iphone_xxx",
      "device_name": "Bruce's iPhone 16 Pro",
      "device_type": "iphone",
      "os_version": "iOS 18.2",
      "app_version": "2.0.0",
      "registered_at": "2025-12-01T10:00:00+08:00",
      "last_sync_at": "2025-12-30T14:30:00+08:00",
      "sync_cursor": "2025-12-30T14:30:00+08:00",
      "status": "active"
    },
    {
      "device_id": "ipad_xxx",
      "device_name": "Bruce's iPad Pro",
      "device_type": "ipad",
      "os_version": "iPadOS 18.2",
      "app_version": "2.0.0",
      "registered_at": "2025-12-15T08:00:00+08:00",
      "last_sync_at": "2025-12-30T12:00:00+08:00",
      "sync_cursor": "2025-12-30T12:00:00+08:00",
      "status": "active"
    }
  ]
}
```

#### 6.10.5 冲突检测与解决

**冲突检测规则**：

```
本地修改 → 准备同步 → 检查 iCloud 版本
                         │
                         ├─ iCloud revision == 本地 parent_revision
                         │   → 无冲突，直接上传
                         │
                         └─ iCloud revision != 本地 parent_revision
                             → 检测到冲突
```

**冲突解决策略**：

| 策略 | 说明 | 适用场景 |
|------|------|----------|
| `newer_wins` | 时间戳较新的版本胜出 | 默认策略，适合大多数场景 |
| `local_wins` | 本地版本优先 | 用户明确选择保留本地 |
| `remote_wins` | 远程版本优先 | 用户明确选择保留远程 |
| `manual_merge` | 手动合并 | 重要数据，需用户决策 |
| `keep_both` | 保留两个版本 | 无法自动合并时 |

**冲突解决流程**：

```swift
enum ConflictResolution {
    case newerWins          // 自动：时间戳新的胜出
    case localWins          // 用户选择：保留本地
    case remoteWins         // 用户选择：保留远程
    case keepBoth           // 保留两个版本（创建副本）
    case manualMerge        // 手动合并（仅限文本文件）
}

struct ConflictInfo {
    let fileId: String
    let filePath: String
    let localVersion: VersionInfo
    let remoteVersion: VersionInfo
    let conflictType: ConflictType
    let suggestedResolution: ConflictResolution
}

enum ConflictType {
    case bothModified       // 双方都修改了同一文件
    case deleteVsModify     // 一方删除，一方修改
    case createConflict     // 双方同时创建同名文件
}
```

#### 6.10.6 同步状态机

```
┌─────────────────────────────────────────────────────────────────────────┐
│                        iCloud 同步状态机                                  │
└─────────────────────────────────────────────────────────────────────────┘

                    ┌──────────┐
                    │  Idle    │◄─────────────────────────┐
                    └────┬─────┘                          │
                         │ 检测到本地变更                   │
                         │ 或 iCloud 通知                  │
                         ▼                                │
                    ┌──────────┐                          │
                    │ Checking │ 对比本地/远程版本          │
                    └────┬─────┘                          │
                         │                                │
           ┌─────────────┼─────────────┐                  │
           │             │             │                  │
           ▼             ▼             ▼                  │
    ┌──────────┐  ┌──────────┐  ┌──────────┐             │
    │ Uploading│  │Downloading│  │ Conflict │             │
    └────┬─────┘  └────┬─────┘  └────┬─────┘             │
         │             │             │                    │
         │             │             ▼                    │
         │             │      ┌──────────┐               │
         │             │      │ Resolving│               │
         │             │      └────┬─────┘               │
         │             │             │                    │
         └─────────────┴─────────────┴────────────────────┘
```

#### 6.10.7 Swift 实现接口

```swift
// iCloud 同步管理器
protocol iCloudSyncManager {
    /// 当前同步状态
    var syncState: SyncState { get }
    
    /// 同步状态变化通知
    var syncStatePublisher: AnyPublisher<SyncState, Never> { get }
    
    /// 启动同步
    func startSync() async throws
    
    /// 停止同步
    func stopSync()
    
    /// 强制全量同步
    func forceFullSync() async throws
    
    /// 获取冲突列表
    func getConflicts() -> [ConflictInfo]
    
    /// 解决冲突
    func resolveConflict(_ conflict: ConflictInfo, resolution: ConflictResolution) async throws
}

enum SyncState {
    case idle
    case syncing(progress: Double)
    case conflict(count: Int)
    case error(Error)
    case disabled
}

// iCloud 文件协调器（处理并发访问）
class HemoryFileCoordinator {
    /// 安全读取文件（使用 NSFileCoordinator）
    func coordinatedRead<T: Decodable>(at url: URL) async throws -> T
    
    /// 安全写入文件（使用 NSFileCoordinator）
    func coordinatedWrite<T: Encodable>(_ data: T, to url: URL) async throws
    
    /// 监听 iCloud 变更
    func startMonitoring(handler: @escaping (URL) -> Void)
}

// 版本控制器
class VersionController {
    /// 创建新版本
    func createRevision(for fileId: String, deviceId: String) -> VersionInfo
    
    /// 检查是否有冲突
    func checkConflict(local: VersionInfo, remote: VersionInfo) -> ConflictType?
    
    /// 合并版本历史
    func mergeHistory(local: VersionInfo, remote: VersionInfo, strategy: ConflictResolution) -> VersionInfo
}
```

#### 6.10.8 同步触发机制

| 触发条件 | 说明 |
|----------|------|
| **应用启动** | 检查 iCloud 变更，拉取更新 |
| **应用进入前台** | 增量同步检查 |
| **本地数据变更** | 延迟 5 秒后上传（防抖） |
| **iCloud 推送通知** | 收到 `NSUbiquitousKeyValueStoreDidChangeExternallyNotification` |
| **定时同步** | 每 15 分钟后台同步（如果有网络） |
| **手动触发** | 用户下拉刷新 |

#### 6.10.9 功能需求

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| IC-001 | iCloud 存储 | P0 | 使用 iCloud Drive 存储用户数据 | 🔲 |
| IC-002 | 多设备同步 | P0 | 自动同步到用户所有设备 | 🔲 |
| IC-003 | 版本控制 | P0 | 文件版本号和修改追踪 | 🔲 |
| IC-004 | 冲突检测 | P0 | 检测多设备同时修改冲突 | 🔲 |
| IC-005 | 冲突解决 | P0 | 自动/手动解决冲突 | 🔲 |
| IC-006 | 离线支持 | P1 | 离线修改，联网后同步 | 🔲 |
| IC-007 | 同步状态 | P1 | 显示同步进度和状态 | 🔲 |
| IC-008 | 选择性同步 | P2 | 用户选择同步哪些数据类型 | 🔲 |

---

## 7. 技术规格

### 7.1 iOS 技术栈

| 组件 | 技术 | 版本 |
|------|------|------|
| 语言 | Swift | 5.9+ |
| UI 框架 | SwiftUI | 5.0+ |
| 最低系统 | iOS | 17.0+ |
| Watch 系统 | watchOS | 10.0+ |
| 构建工具 | Xcode | 16.2 |
| 依赖管理 | CocoaPods | - |
| 架构模式 | Clean Architecture + MVVM | - |

### 7.2 iOS 核心依赖

| 依赖 | 用途 |
|------|------|
| FFmpegKit | 音频转码和降噪 |
| opus-ios | Opus 编解码 |
| LAME | MP3 编码 |
| AVFoundation | 音频录制和播放 |
| CoreML | WeSpeaker 模型推理 |
| Speech | 本地语音识别 |
| AuthenticationServices | Apple ID 登录 |
| CoreData | 本地数据持久化 |
| WatchConnectivity | iOS-Watch 通信 |

### 7.3 Router 技术栈

| 组件 | 技术 | 版本 |
|------|------|------|
| 语言 | Python | 3.11+ |
| Web 框架 | FastAPI | 0.104.1 |
| ASGI 服务器 | Uvicorn | 0.24.0 |
| 数据验证 | Pydantic | 2.10.0+ |
| 缓存/状态 | Redis | 5.0.1 |
| 配置管理 | PyYAML | 6.0.1 |

### 7.4 Router 核心依赖

| 依赖 | 用途 |
|------|------|
| boto3 | Cloudflare R2 (S3 兼容 API) |
| azure-storage-blob | Azure Blob Storage |
| azure-identity | Azure 身份认证 |
| openai | OpenRouter API 调用 |
| google-genai | Gemini 图像生成 |
| Jinja2 | Prompt 模板渲染 |
| Pillow | PNG 压缩 |
| vercel-blob | Blob 存储 |

### 7.5 声纹识别技术参数

| 参数 | 值 | 说明 |
|------|-----|------|
| Embedding 维度 | 256 | WeSpeaker 输出 |
| 采样率 | 16kHz | 模型输入要求 |
| 帧长 | 25ms (400 samples) | 特征提取 |
| 帧移 | 10ms (160 samples) | 特征提取 |
| Mel 滤波器 | 80 bins | Fbank 特征 |
| 匹配阈值 | 0.78 | 可配置 |
| Margin | 0.05 | 第一第二差距 |
| 最少注册时长 | 20 秒 | 样本要求 |
| 性别判断阈值 | 165Hz (F0) | 基频分析 |

### 7.6 VAD 技术参数

| 参数 | 默认值 | 说明 |
|------|--------|------|
| mode | 3 | 激进程度 0-3 |
| frameDurationMs | 30 | 帧时长 (10/20/30ms) |
| sampleRate | 16000 | 采样率 |
| paddingDurationMs | 10000 | 静音容忍时长 |
| maxSegmentDuration | 180 | 单个输出最大时长(秒) |

### 7.7 性能指标

| 指标 | 目标值 |
|------|--------|
| 应用启动时间 | < 2 秒 |
| 蓝牙设备扫描 | < 5 秒发现设备 |
| WeSpeaker 推理 | < 1 秒/10秒音频 |
| VAD 处理速度 | > 10x 实时 |
| 语音识别延迟 | < 2秒/分钟音频 |
| 摘要生成时间 | < 10 秒 |
| 凭证生成延迟 | < 200ms |
| UI 响应时间 | < 100ms |
| 内存占用 | < 200MB |

---

## 8. 部署架构

### 8.1 环境配置

| 环境变量 | 必需 | 说明 |
|----------|------|------|
| `TOKEN_SECRET` | 是 | Token 签名密钥 |
| `AZURE_STORAGE_CONNECTION_STRING` | 是 | Azure Blob 连接字符串 |
| `AZURE_SPEECH_KEY` | 是 | Azure Speech 服务密钥 |
| `AZURE_SPEECH_REGION` | 是 | Azure Speech 区域 |
| `R2_ACCESS_KEY_ID` | 否 | Cloudflare R2 访问密钥 |
| `R2_SECRET_ACCESS_KEY` | 否 | Cloudflare R2 密钥 |
| `R2_ENDPOINT` | 否 | Cloudflare R2 端点 |
| `REDIS_HOST` | 否 | Redis 主机 |
| `REDIS_PASSWORD` | 否 | Redis 密码 |
| `OPENROUTER_API_KEY` | 否 | LLM API 密钥 |
| `SUPABASE_URL` | 否 | Supabase URL |
| `SUPABASE_SERVICE_KEY` | 否 | Supabase 密钥 |
| `CLOUD_PROVIDER` | 否 | 默认云服务 (azure/r2) |

### 8.2 部署选项

**Vercel 部署**:
```json
{
  "version": 2,
  "regions": ["sfo1"],
  "builds": [{"src": "api/index.py", "use": "@vercel/python"}],
  "routes": [{"src": "/(.*)", "dest": "api/index.py"}]
}
```

**Docker 部署**:
```dockerfile
FROM python:3.11-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app/ ./app/
COPY config.yaml .
EXPOSE 8033
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8033"]
```

---

## 9. 日程管理与集成

### 9.1 设计原则

**所有会话和录音文件都保持严格时间戳**，与标准日程协议兼容，实现双向日程关联：

1. **外部日历 → Hemory**：单向同步（只读导入，不修改外部事件）
2. **Hemory 会话日程 → 外部日历**：可被订阅/导入

### 9.2 支持的日程协议

#### 9.2.1 外部日历导入（只读）

| 入口类型 | 协议标准 | 说明 |
|----------|----------|------|
| **iCalendar 文件导入** | RFC 5545 | 一次性快照导入 .ics 文件 |
| **iCalendar 订阅** | RFC 5545 | 定时拉取 .ics URL，增量对比 |
| **CalDAV 只读同步** | RFC 4791 + RFC 6578 | 适配 iCloud、Google CalDAV |

**支持的日历源**：
- Apple iCal（iCloud CalDAV + App 专用密码）
- Google Calendar（CalDAV + OAuth2）
- Outlook/Exchange（iCalendar 订阅）

#### 9.2.2 会话日程对外发布

| 发布方式 | 说明 |
|----------|------|
| **iCalendar Feed** | 提供 https/webcal 的 .ics 订阅 URL |
| **CalDAV Server**（可选） | 供外部工具账户级同步 |

### 9.3 数据模型

#### 9.3.1 事件分类存储

```swift
// 外部导入事件（只读）
struct ExternalCalendarEvent {
    let id: UUID
    let sourceId: String           // 来源：Google/iCloud/ICS URL
    let externalUID: String        // iCal UID
    let externalRecurrenceId: String?  // 例外实例
    let rawICS: String?            // 原始内容（可选，保真用）
    
    // 标准化字段
    let title: String
    let startTime: Date
    let endTime: Date
    let location: String?
    let attendees: [String]?
    let description: String?
    
    // 同步元数据
    let etag: String?
    let syncToken: String?
    let lastSeenAt: Date
}

// Hemory 会话日程（可编辑）
struct SessionSchedule {
    let id: UUID
    let sessionId: String          // 关联的会话 ID
    let uid: String                // 稳定的 iCal UID（对外发布用）
    let title: String
    let startTime: Date
    let endTime: Date
    let attendees: [String]?
    let category: String?          // 分组/主题
    let linkedEventId: UUID?       // 关联的外部事件 ID
}

// 用户标注层（不回写源）
struct EventOverlay {
    let eventId: UUID              // 外部事件 ID
    let notes: String?             // 用户备注
    let tags: [String]?            // 自定义标签
    let isHidden: Bool             // 是否隐藏
}
```

#### 9.3.2 Redis Key 命名规范（日程相关）

| Key 模式 | 数据类型 | TTL | 用途 |
|----------|----------|-----|------|
| `calendar_sync:{user_id}:{source_id}` | Hash | 永久 | 日历同步状态 |
| `calendar_events:{user_id}` | Set | 永久 | 用户日历事件索引 |
| `schedule_feed:{user_id}:{token}` | String | 永久 | 订阅 Feed Token |

### 9.4 同步策略

#### 9.4.1 CalDAV 同步流程

```
1. 发现阶段
   principal → calendar-home-set → 列出 calendar collection
   → 只取支持 VEVENT 的集合（RFC 4791）

2. 首次全量同步
   REPORT（calendar-query）按 time-range 拉取资源

3. 增量同步
   优先 RFC 6578 sync-collection（存 sync-token）
   否则退化为 etag 对比

4. 事件比对
   以 UID + RECURRENCE-ID 作为"事件实例键"
   用 SEQUENCE/DTSTAMP 判断更新顺序（RFC 5545）
```

#### 9.4.2 ICS URL 订阅同步

```
1. 定时 GET（带 If-None-Match / If-Modified-Since）
2. 拉到新内容按 UID/RECURRENCE-ID 合并
3. 删除检测：上一版快照 diff 推断
```

### 9.5 对外发布规范

#### 9.5.1 iCalendar Feed 生成要求

```ics
BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//Hemory//Session Calendar//EN
CALSCALE:GREGORIAN
METHOD:PUBLISH

BEGIN:VEVENT
UID:sess_xxx@hemory.app          # 稳定 UID
DTSTART;TZID=Asia/Shanghai:20251230T140000
DTEND;TZID=Asia/Shanghai:20251230T150000
SUMMARY:会议录音 - 项目讨论
DESCRIPTION:参与者: 张三, 李四\n摘要: ...
LOCATION:会议室 A
END:VEVENT

END:VCALENDAR
```

**工程要求**：
- Feed URL 带随机 token（避免公开泄露）
- 支持 gzip、ETag、Last-Modified
- 限定时间窗（过去 30 天到未来 1 年）

### 9.6 日程相关功能需求

| ID | 功能 | 优先级 | 描述 | 状态 |
|----|------|--------|------|------|
| SC-001 | 日历导入 | P1 | 支持 iCal/Google/Outlook 日历导入 | 🔲 |
| SC-002 | CalDAV 同步 | P1 | CalDAV 只读增量同步 | 🔲 |
| SC-003 | 订阅 Feed 发布 | P1 | 生成可订阅的 .ics URL | 🔲 |
| SC-004 | 日程定时录音 | P0 | 根据日程自动启动/停止录音 | 🔲 |
| SC-005 | 日程切分音频 | P0 | 根据日程时间切分长音频 | 🔲 |
| SC-006 | 会话日程关联 | P0 | 将会话与日程事件关联 | 🔲 |
| SC-007 | 日程元数据注入 | P1 | 从日程获取分组/主题/参与者元数据 | 🔲 |
| SC-008 | 日程检索摘要 | P1 | 从日程表查询和检索会议摘要 | 🔲 |

### 9.7 日程驱动的自动化流程

```
┌─────────────────────────────────────────────────────────────────────────┐
│                        日程驱动录音流程                                   │
└─────────────────────────────────────────────────────────────────────────┘

日程事件                    Hemory App                    录音/处理
   │                           │                            │
   │ 1. 同步日程事件           │                            │
   │──────────────────────────►│                            │
   │                           │                            │
   │ 2. 解析开始/结束时间      │                            │
   │                           │                            │
   │ 3. 到达开始时间           │                            │
   │                           │ 4. 自动启动录音            │
   │                           │───────────────────────────►│
   │                           │                            │
   │ 5. 到达结束时间           │                            │
   │                           │ 6. 自动停止录音            │
   │                           │───────────────────────────►│
   │                           │                            │
   │                           │ 7. 关联日程元数据          │
   │                           │   - 会议标题               │
   │                           │   - 参与者列表             │
   │                           │   - 分组/主题              │
   │                           │                            │
   │                           │ 8. 触发转录和摘要          │
   │                           │───────────────────────────►│
   │                           │                            │
   │ 9. 更新会话日程 Feed      │                            │
   │◄──────────────────────────│                            │
   │                           │                            │
```

### 9.8 兼容性说明

| 平台 | 订阅体验 | 刷新频率 | 备注 |
|------|----------|----------|------|
| **Apple Calendar** | 顺滑 | 可配置（最快 5 分钟） | 支持 iCloud 同步到全设备 |
| **Google Calendar** | 一般 | 每天/一天几次 | 不可强制立即刷新，勿承诺 SLA |
| **Outlook** | 良好 | 可配置 | 支持 .ics 订阅 |

### 9.9 API 扩展

#### POST /api/v1/calendar/import

**职责**: 导入外部日历

**请求**:
```json
{
  "source_type": "caldav",
  "source_url": "https://caldav.icloud.com/...",
  "credentials": {
    "username": "user@icloud.com",
    "password": "app-specific-password"
  },
  "sync_range": {
    "start": "2025-01-01",
    "end": "2025-12-31"
  }
}
```

#### GET /api/v1/calendar/feed/{token}

**职责**: 获取会话日程 iCalendar Feed

**响应**: `text/calendar` 格式的 .ics 内容

#### POST /api/v1/sessions/{session_id}/link-event

**职责**: 关联会话与日程事件

**请求**:
```json
{
  "event_id": "evt_xxx",
  "inherit_metadata": true
}
```

---

## 10. 附录

### 10.1 错误码定义

| HTTP 状态码 | 错误码 | 说明 |
|-------------|--------|------|
| 400 | INVALID_REQUEST | 请求验证失败 |
| 400 | INVALID_EMBEDDING_DIM | Embedding 维度错误 |
| 400 | INVALID_EMBEDDING_VALUE | Embedding 包含 NaN/Inf |
| 401 | AUTH_REQUIRED | 未提供认证 Token |
| 401 | AUTH_INVALID | Token 无效 |
| 403 | FORBIDDEN | 无权访问 |
| 404 | NOT_FOUND | 资源不存在 |
| 410 | SESSION_EXPIRED | 会话已过期 |
| 500 | INTERNAL_ERROR | 内部错误 |

### 10.2 摘要分类标签

| 标签 | 适用场景 |
|------|----------|
| [会议] | 工作会议、项目讨论 |
| [脑暴] | 头脑风暴、创意讨论 |
| [闲聊] | 日常对话、社交聊天 |
| [学习] | 课程、培训、教学 |
| [演讲] | 演讲、报告、分享 |
| [访谈] | 采访、面试 |
| [通话] | 电话录音 |
| [其他] | 无法分类的内容 |

### 10.3 版本历史

| 版本 | 日期 | 说明 |
|------|------|------|
| v1.0 | 2025-11-13 | 蓝牙音频同步基础功能 |
| v1.1 | 2025-11-19 | 添加云转录功能 |
| v1.2 | 2025-12-03 | Apple Watch 应用 |
| v1.3 | 2025-12-10 | Azure + R2 云存储支持 |
| v1.4 | 2025-12-24 | 声纹识别基础功能 |
| v1.5 | 2025-12-28 | 性别检测 + AI 对话增强 |
| v2.0 | 2025-12-30 | 整合规格文档 |

### 10.4 文档引用

| 文档 | 说明 |
|------|------|
| router-spec-2.0.md | Router 后端详细规格 |
| app-spec-2.0.md | iOS App 详细规格 |
| app-addon_spec_2.0.md | 本地音频处理规格 |
| voiceprint.md | 声纹检索系统设计 |

---

**文档版本**: v2.0  
**最后更新**: 2025-12-30  
**状态**: 整合验证完成
