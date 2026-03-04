"""Worker configuration management using pydantic-settings."""

from __future__ import annotations

import uuid
from pathlib import Path
from typing import Optional

from pydantic_settings import BaseSettings


class WorkerConfig(BaseSettings):
    """Worker configuration loaded from environment variables.

    All settings use the HEMORY_WORKER_ prefix.
    """

    model_config = {
        "env_prefix": "HEMORY_WORKER_",
        "env_file": ".env",
        "env_file_encoding": "utf-8",
        "extra": "ignore",
    }

    # Vault connection
    vault_url: str = "http://127.0.0.1:8034"
    vault_secret: str = ""

    # Worker identity
    worker_id: str = ""

    # Polling
    poll_interval: int = 10  # seconds

    # Concurrency
    max_concurrent_tasks: int = 1
    max_queue_size: int = 10

    # Models
    whisper_model: str = "large-v3"
    voiceprint_enabled: bool = True
    denoise_enabled: bool = True

    # Audio processing
    vad_threshold: float = 0.5
    vad_engine: str = "silero"  # "silero" or "ffmpeg"
    preprocess_asr_backend: str = "apple"  # "apple" (more backends later)
    language: str = "auto"
    allow_cpu: bool = False

    # Temp directory
    temp_dir: Optional[Path] = None

    # HTTP server
    host: str = "0.0.0.0"
    port: int = 8035

    def model_post_init(self, __context) -> None:
        """Generate worker_id if not set, persist to file for reuse across restarts."""
        if not self.worker_id:
            id_file = Path.home() / ".hemory" / "worker_id"
            if id_file.exists():
                self.worker_id = id_file.read_text().strip()
            else:
                self.worker_id = f"worker-{uuid.uuid4().hex[:8]}"
                id_file.parent.mkdir(parents=True, exist_ok=True)
                id_file.write_text(self.worker_id)
        if self.temp_dir is None:
            import tempfile
            self.temp_dir = Path(tempfile.gettempdir()) / "hemory_worker"
        else:
            self.temp_dir = self.temp_dir.expanduser().resolve()


def load_config() -> WorkerConfig:
    """Load worker configuration from environment."""
    return WorkerConfig()
