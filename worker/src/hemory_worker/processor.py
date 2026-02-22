"""Task processor - orchestrates the full audio processing pipeline."""

from __future__ import annotations

import asyncio
import logging
import time
from pathlib import Path
from typing import Optional

import httpx

from hemory_worker.config import WorkerConfig
from hemory_worker.pipeline.preprocess import AudioPreprocessor, PreprocessingError
from hemory_worker.task_fetch.models import Task

logger = logging.getLogger(__name__)


class TaskProcessor:
    """Processes claimed tasks: download → preprocess → complete/fail."""

    def __init__(
        self,
        config: WorkerConfig,
        complete_fn: Optional[callable] = None,
    ):
        self.config = config
        self.vault_url = config.vault_url.rstrip("/")
        self.worker_id = config.worker_id
        self.complete_fn = complete_fn

        # Initialize preprocessor
        self.preprocessor = AudioPreprocessor(
            denoise_enabled=config.denoise_enabled,
            vad_threshold=config.vad_threshold,
        )

        # HTTP client
        self.client = httpx.AsyncClient(timeout=httpx.Timeout(300.0))

    async def close(self) -> None:
        """Close HTTP client."""
        await self.client.aclose()

    def _build_headers(self) -> dict[str, str]:
        """Build HTTP headers for Vault requests."""
        headers = {}
        if self.config.vault_secret:
            headers["X-Ingest-Secret"] = self.config.vault_secret
        return headers

    async def process_task(self, task: Task) -> None:
        """Process a single task.

        Args:
            task: Task to process

        Raises:
            Exception: If processing fails (caller handles retry/fail logic)
        """
        logger.info(f"Processing task: {task.task_id}")
        start_time = time.time()

        # Create temp directory for this task
        task_temp_dir = self.config.temp_dir / task.task_id.replace("/", "_")
        task_temp_dir.mkdir(parents=True, exist_ok=True)

        try:
            # Step 1: Download audio segments
            logger.info(f"[1/3] Downloading {len(task.segments)} segment(s)...")
            audio_files = await self._download_segments(task, task_temp_dir)

            # Step 2: Preprocess audio
            logger.info(f"[2/3] Preprocessing audio...")
            preprocessed_results = []
            for audio_file in audio_files:
                result = await asyncio.get_event_loop().run_in_executor(
                    None,
                    self.preprocessor.preprocess,
                    audio_file,
                    task_temp_dir / f"preprocessed_{audio_file.stem}",
                )
                preprocessed_results.append(result)

            # Step 3: TODO - Transcription (placeholder for now)
            logger.info(f"[3/3] Transcription (TODO)...")
            # TODO: Implement transcription with Whisper
            # TODO: Submit results back to Vault

            elapsed = time.time() - start_time
            logger.info(f"Task processing completed: {task.task_id} ({elapsed:.1f}s)")

            # Mark task as completed in Vault
            if self.complete_fn:
                success = await self.complete_fn(task.task_id)
                if not success:
                    raise Exception("Failed to mark task as completed in Vault")

        except Exception as e:
            elapsed = time.time() - start_time
            logger.error(f"Task processing failed: {task.task_id} ({elapsed:.1f}s): {e}", exc_info=True)
            # Re-raise to let TaskQueue handle retry logic
            raise

        finally:
            # Cleanup temp directory
            try:
                import shutil
                shutil.rmtree(task_temp_dir, ignore_errors=True)
            except Exception as e:
                logger.warning(f"Failed to cleanup temp dir {task_temp_dir}: {e}")

    async def _download_segments(self, task: Task, output_dir: Path) -> list[Path]:
        """Download all audio segments for a task.

        Args:
            task: Task with segment information
            output_dir: Directory to save downloaded files

        Returns:
            List of downloaded file paths

        Raises:
            Exception: If download fails
        """
        downloaded_files = []

        for segment in task.segments:
            segment_index = segment.segment_index
            file_name = segment.file_name

            # Download URL
            url = (
                f"{self.vault_url}/ingest/audio/{task.user_id}/"
                f"{task.base_name}/{segment_index}/download"
            )

            logger.debug(f"Downloading segment {segment_index}: {url}")

            try:
                resp = await self.client.get(url, headers=self._build_headers())
                resp.raise_for_status()

                # Save to disk
                output_path = output_dir / file_name
                output_path.write_bytes(resp.content)

                logger.debug(f"Downloaded segment {segment_index}: {output_path} ({len(resp.content)} bytes)")
                downloaded_files.append(output_path)

            except httpx.HTTPStatusError as e:
                logger.error(f"Failed to download segment {segment_index}: HTTP {e.response.status_code}")
                raise Exception(f"Download failed for segment {segment_index}: {e}")
            except Exception as e:
                logger.error(f"Failed to download segment {segment_index}: {e}")
                raise

        return downloaded_files
