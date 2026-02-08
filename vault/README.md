# Hemory Vault

**User core data management service for the Hemory system.**

Vault is the Single Source of Truth (SRT) for all user conversation data, voiceprints, summaries, and context. It manages the complete data lifecycle: storage, indexing, voiceprint matching, summary generation, and context maintenance.

## Architecture

Vault is an independent service that:
- Receives raw transcription data from Worker
- Stores all user data in a filesystem-first architecture
- Maintains per-user SQLite index.db for query acceleration
- Performs post-processing: voiceprint matching → summary generation → context generation
- Provides the foundation for future MCP protocol exposure (separate change)

### Key Design Decisions

1. **Filesystem as Source of Truth**: All data lives in files; index.db is rebuildable
2. **Multi-user isolation**: Each user has a hashed directory (`{user_id}/`)
3. **Feature domain directories**: `conversations/`, `voiceprints/`, `notes/`, `documents/`
4. **Storage Backend abstraction**: Prepared for future S3 support
5. **Vault-led post-processing**: Voiceprint and summary moved from Router/Worker to Vault

## Data Structure

```
{vault_data_path}/
├── {user_id}/                    # Hashed user identifier
│   ├── hemory.md                 # Global user context
│   ├── index.db                  # SQLite query index (rebuildable)
│   ├── conversations/
│   │   └── YYYYMM/              # Month-based partitioning
│   │       └── conv_YYYYMMDD_HHmmss[_NN]/
│   │           ├── conv.srt      # Transcription with [spk_NN] labels
│   │           ├── meta.json     # Conversation metadata
│   │           ├── speakers.json # Speaker mapping (spk_NN → name/voiceprint_id)
│   │           ├── summary.md    # LLM-generated summary
│   │           ├── hemory.md     # Session-level context
│   │           └── agents/       # Agent result files
│   │               └── {agent_name}_{NNN}.md
│   └── voiceprints/
│       └── registry.json         # Voiceprint metadata (vectors in separate storage)
```

## Installation

```bash
cd vault
pip install -e .
```

### Development

```bash
pip install -e ".[dev]"
pytest
```

## Configuration

Configuration via environment variables (prefix `HEMORY_VAULT_`) or `.env` file:

```bash
# Storage
HEMORY_VAULT_VAULT_DATA_PATH=~/.hemory/vault
HEMORY_VAULT_STORAGE_BACKEND=local

# Server
HEMORY_VAULT_HOST=127.0.0.1
HEMORY_VAULT_PORT=8300

# Authentication
HEMORY_VAULT_JWT_AUTH_ENABLED=true  # Default: true (JWT-based auth)
HEMORY_VAULT_ROUTER_JWKS_URL=http://127.0.0.1:8033/api/v1/auth/.well-known/jwks.json
HEMORY_VAULT_INGEST_SECRET=  # Legacy shared-secret auth (deprecated)

# Voiceprint
HEMORY_VAULT_VOICEPRINT_ENABLED=true
HEMORY_VAULT_VOICEPRINT_THRESHOLD=0.75

# Summary
HEMORY_VAULT_SUMMARIZE_ENABLED=true
HEMORY_VAULT_LLM_PROVIDER=openrouter  # or "custom" or "disabled"
HEMORY_VAULT_LLM_API_KEY=your-api-key
HEMORY_VAULT_LLM_MODEL=anthropic/claude-3.5-sonnet

# Retention
HEMORY_VAULT_RETENTION_DAYS=  # empty = keep all
```

## Usage

### Start the server

```bash
hemory-vault serve
# or with custom host/port
hemory-vault serve --host 0.0.0.0 --port 8300 --reload
```

### Rebuild index

```bash
# Rebuild for specific user
hemory-vault rebuild-index --user {user_id}

# Rebuild for all users
hemory-vault rebuild-index --all

# Incremental rebuild (only new conversations)
hemory-vault rebuild-index --user {user_id} --incremental
```

## API Endpoints

### POST /ingest/transcription

Receive raw transcription from Worker. Triggers post-processing chain.

**Request:**
```json
{
  "user_id": "user_abc123",
  "conv_id": "conv_20251203_140000",
  "recorded_at": "2025-12-03T14:00:00Z",
  "source": "ios_app",
  "duration_ms": 60000,
  "srt_content": "1\n00:00:01,000 --> 00:00:02,000\n[spk_00] Hello\n",
  "language": "en",
  "audio_path": "s3://bucket/audio.m4a"
}
```

**Response:** `201 Created`
```json
{
  "conv_id": "conv_20251203_140000",
  "path": "user_abc123/conversations/202512/conv_20251203_140000",
  "status": "ingested",
  "utterance_count": 42,
  "message": "Transcription ingested, post-processing started"
}
```

### GET /ingest/status/{conv_id}

Query post-processing chain status.

**Response:**
```json
{
  "conv_id": "conv_20251203_140000",
  "overall_status": "processing",
  "steps": [
    {"step": "voiceprint", "status": "completed", "error": null},
    {"step": "summary", "status": "processing", "error": null},
    {"step": "context", "status": "pending", "error": null}
  ]
}
```

### POST /ingest/retry/{conv_id}/{step}

Retry a specific post-processing step (`voiceprint`, `summary`, or `context`).

### POST /ingest/agent-result

Store an agent result file.

**Request:**
```json
{
  "user_id": "user_abc123",
  "conv_id": "conv_20251203_140000",
  "agent_name": "todo",
  "content": "- Buy milk\n- Call Bob",
  "file_ext": "md"
}
```

### GET /health

Health check endpoint.

**Response:**
```json
{
  "status": "healthy",
  "storage_writable": true,
  "voiceprint_model_loaded": false,
  "conversation_count": 42,
  "version": "0.1.0"
}
```

## Post-Processing Chain

After transcription ingest, Vault runs an async post-processing chain:

1. **Voiceprint Matching** (if enabled)
   - Extract audio segments for each `spk_NN`
   - Compare against registered voiceprints
   - Update `speakers.json` with matched names/IDs
   - Register new voiceprints for unknown speakers

2. **Summary Generation** (if enabled)
   - Read `conv.srt` with speaker names substituted
   - Call LLM with global context + transcript
   - Write `summary.md`

3. **Context Generation** (if enabled)
   - Generate session-level `hemory.md`
   - Include speaker identification results, key terms, topics

Each step is independent — failure in one step doesn't block subsequent steps.

## Authentication

Vault uses **JWT-based authentication** by default. The vault verifies JWT access tokens issued by the Router using RSA public keys fetched from the Router's JWKS endpoint.

### JWT Authentication (Default)

Set `HEMORY_VAULT_JWT_AUTH_ENABLED=true` (default) and configure the Router's JWKS URL:

```bash
HEMORY_VAULT_JWT_AUTH_ENABLED=true
HEMORY_VAULT_ROUTER_JWKS_URL=http://127.0.0.1:8033/api/v1/auth/.well-known/jwks.json
```

All ingest endpoints require a valid `Authorization: Bearer <token>` header. The token's `sub` claim is used as the authoritative user_id, preventing cross-user data access.

### Legacy Shared-Secret Authentication (Deprecated)

For backward compatibility, you can disable JWT auth and use a shared secret:

```bash
HEMORY_VAULT_JWT_AUTH_ENABLED=false
HEMORY_VAULT_INGEST_SECRET=your-shared-secret
```

Requests must include `X-Ingest-Secret: your-shared-secret` header. This mode is deprecated and should only be used for private deployments.

### No Authentication (Development Only)

If both `JWT_AUTH_ENABLED=false` and `INGEST_SECRET` is unset, Vault runs with **no authentication**. This is only acceptable for local development. Vault will refuse to start in production/staging without authentication configured.

## Future Work

- **vault-mcp**: MCP protocol server for AI tool access
- **vault-voiceprint-storage**: Vector database integration for voiceprint matching
- **vault-s3-backend**: S3 storage backend implementation
- **Query API**: Public query endpoints for conversations, utterances, speakers, search

## License

See repository root for license information.
