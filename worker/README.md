# Hemory Worker

Distributed audio processing service for Hemory.

## Features

- Pull tasks from Vault's audio processing queue
- Execute audio preprocessing, transcription, and voiceprint recognition
- Submit results back to Vault
- Support for distributed deployment with task locking

## Installation

```bash
pip install -e .
```

## Configuration

Set environment variables with `HEMORY_WORKER_` prefix:

```bash
export HEMORY_WORKER_VAULT_URL=http://127.0.0.1:8034
export HEMORY_WORKER_VAULT_SECRET=your-secret
export HEMORY_WORKER_WORKER_ID=worker-001
export HEMORY_WORKER_MAX_CONCURRENT_TASKS=1
```

## Usage

Start the worker service:

```bash
hemory-worker serve
```

With custom host/port:

```bash
hemory-worker serve --host 0.0.0.0 --port 8035
```

## Development

Install dev dependencies:

```bash
pip install -e ".[dev]"
```

Run tests:

```bash
pytest
```

## License

MIT
