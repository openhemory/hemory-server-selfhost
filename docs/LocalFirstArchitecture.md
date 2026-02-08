# Hemory Local-First Architecture Diagram

## Data Flow Overview

```
┌─────────────────────────────────────────────────────────────────┐
│                        User Devices                              │
│  ┌──────────────┐              ┌──────────────┐                 │
│  │  Watch App   │              │   iOS App    │                 │
│  │              │              │              │                 │
│  │  Recording   │──────────────│  Primary     │                 │
│  │  (Local)     │ WatchConnect │  Storage     │                 │
│  │              │              │  (Local)     │                 │
│  └──────────────┘              └──────┬───────┘                 │
│                                       │                          │
│                                       │ Local-First              │
│                                       │ (Primary Copy)           │
│                                       │                          │
└───────────────────────────────────────┼──────────────────────────┘
                                        │
                    ┌───────────────────┴───────────────────┐
                    │                                       │
                    ▼                                       ▼
        ┌───────────────────────┐           ┌───────────────────────┐
        │   iCloud Documents    │           │   Vault Service       │
        │   (Sync Channel 1)    │           │   (Sync Channel 2)    │
        │                       │           │                       │
        │  • User-owned         │           │  • Server-side        │
        │  • Zero config        │           │  • AI processing      │
        │  • Files app visible  │           │  • Cross-platform     │
        │  • Secondary Copy     │           │  • Secondary Copy     │
        └───────────────────────┘           └───────────────────────┘
                    │                                       │
                    │                                       │
                    ▼                                       ▼
        ┌───────────────────────┐           ┌───────────────────────┐
        │   Other Apple         │           │   Worker Service      │
        │   Devices (iPad)      │           │   (Transcription)     │
        │                       │           │                       │
        │  • Auto sync          │           │  • Voiceprint         │
        │  • Same iCloud        │           │  • Summary            │
        └───────────────────────┘           └───────────────────────┘
```

## Data Hierarchy

```
Primary Copy (用户设备)
    ├── iOS App Local Storage
    │   └── Hemory/conversations/YYYY/MM/DD/session_*/
    │       ├── audio/
    │       ├── transcript/
    │       └── meta.json
    │
    └── Watch App Local Storage
        └── Recordings (temporary, transfers to iPhone)

Secondary Copies (同步副本)
    ├── iCloud Documents
    │   └── Hemory/ (mirrors iOS local structure)
    │
    └── Vault Filesystem
        └── {user_id}/conversations/ (server-side copy)
```

## Sync Flow

### Scenario 1: Recording on Watch

```
Watch Recording
    │
    ├─► Local Save (Watch)
    │
    ├─► Transfer to iPhone (WatchConnectivity)
    │
    └─► iPhone Local Save
            │
            ├─► iCloud Sync (automatic, background)
            │
            └─► Vault Upload (for transcription)
                    │
                    └─► Worker Processing
                            │
                            └─► Results back to iPhone
```

### Scenario 2: Offline Edit

```
User Edits Metadata (Offline)
    │
    ├─► Save to Local meta.json (immediate)
    │
    ├─► Update Local Search Index
    │
    ├─► Add to Sync Queue
    │
    └─► Network Available?
            │
            ├─► Yes: Process Sync Queue
            │       ├─► iCloud Sync
            │       └─► Vault Sync
            │
            └─► No: Wait for network
                    (User continues working)
```

### Scenario 3: Multi-Device Sync

```
iPhone A: Edit Session
    │
    ├─► Save Local
    │
    └─► iCloud Sync
            │
            └─► iCloud Documents
                    │
                    └─► iPhone B: Receives Update
                            │
                            ├─► Conflict Detection
                            │   (compare timestamps)
                            │
                            └─► Last-Write-Wins
                                    │
                                    └─► Update Local
```

## Component Responsibilities

### iOS App (Primary Storage)
- **Role**: Data主副本持有者
- **Responsibilities**:
  - Local-first storage (filesystem)
  - Offline-capable operations
  - Local search index (SQLite FTS5)
  - Sync queue management
  - Conflict resolution

### iCloud Documents (Sync Channel 1)
- **Role**: 用户自有设备间同步
- **Responsibilities**:
  - Automatic sync across Apple devices
  - User-visible in Files app
  - Zero configuration
  - System-level reliability

### Vault (Sync Channel 2)
- **Role**: 服务端同步副本 + AI 处理
- **Responsibilities**:
  - Cross-platform sync
  - Transcription coordination
  - Voiceprint matching
  - AI summary generation
  - **NOT** the primary data source

### Worker
- **Role**: 后台处理服务
- **Responsibilities**:
  - Audio transcription
  - Voiceprint processing
  - Summary generation
  - Results sent back to clients

## Offline Guarantees

| Feature | Offline Available | Notes |
|---------|-------------------|-------|
| Recording | ✅ Yes | Saves to local storage |
| Playback | ✅ Yes | Reads from local files |
| View History | ✅ Yes | Reads from local meta.json |
| Search | ✅ Yes | Uses local SQLite FTS5 index |
| Edit Metadata | ✅ Yes | Saves local, syncs later |
| Transcription | ❌ No | Requires Vault/Worker |
| AI Summary | ❌ No | Requires Vault/Worker |
| Voiceprint Match | ❌ No | Requires Vault/Worker |

## Performance Targets

- **UI Response**: <100ms for all local operations
- **Search**: <100ms using local FTS5 index
- **Sync**: Background, non-blocking
- **Conflict Resolution**: Automatic (Last-Write-Wins)
