# iOS Local-First Directory Structure

## Session Directory Schema

Each recording session is stored in a structured directory:

```
{base_path}/conversations/{YYYY}/{MM}/{DD}/session_{YYYYMMDD_HHmmss}_{session_id}/
├── audio/
│   ├── segment_001.m4a
│   ├── segment_002.m4a
│   └── ...
├── transcript/
│   └── transcript.srt
├── meta.json
└── summary.md (optional)
```

### Path Components

- **base_path**: `FileManager.documentDirectory/Hemory/`
- **date hierarchy**: `YYYY/MM/DD` for easy browsing
- **session directory**: `session_{YYYYMMDD_HHmmss}_{session_id}`
  - Human-readable timestamp: `YYYYMMDD_HHmmss` (e.g., `20260208_143022`)
  - Unique session_id: UUID or short hash

### meta.json Schema

```json
{
  "session_id": "abc123",
  "created_at": "2026-02-08T14:30:22Z",
  "duration": 3600,
  "title": "Team Meeting",
  "tags": ["work", "project-alpha"],
  "sync_status": "synced",
  "device_source": "iPhone 15 Pro",
  "language": "zh-CN",
  "speakers": [
    {
      "label": "spk_00",
      "voiceprint_id": "vp_001",
      "name": "Alice"
    }
  ],
  "schedule_link": {
    "event_id": "cal_123",
    "title": "Team Sync",
    "start_time": "2026-02-08T14:00:00Z",
    "end_time": "2026-02-08T15:00:00Z"
  }
}
```

### iCloud Sync Compatibility

- **No special characters**: Use `_` instead of `:` in timestamps
- **Shallow hierarchy**: Max 4 levels deep (base/YYYY/MM/DD/session)
- **Standard formats**: JSON, SRT, M4A are all iCloud-friendly
- **Atomic writes**: Write to `.tmp` then rename to avoid partial syncs

### File Naming Conventions

- Session directories: `session_{timestamp}_{id}`
- Audio segments: `segment_{NNN}.m4a` (zero-padded)
- Transcript: `transcript.srt` (SRT is the source of truth)
- Metadata: `meta.json` (standard JSON)
- Summary: `summary.md` (Markdown for readability)
