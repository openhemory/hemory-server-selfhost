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
    """Processes claimed tasks: download → preprocess-ASR → complete/fail."""

    def __init__(
        self,
        config: WorkerConfig,
        complete_fn: Optional[callable] = None,
    ):
        self.config = config
        self.vault_url = config.vault_url.rstrip("/")
        self.worker_id = config.worker_id
        self.complete_fn = complete_fn

        self.preprocessor = AudioPreprocessor(
            vad_engine=config.vad_engine,
            vad_threshold=config.vad_threshold,
            preprocess_asr_backend=config.preprocess_asr_backend,
            language=config.language,
        )

        self.client = httpx.AsyncClient(
            timeout=httpx.Timeout(300.0),
            trust_env=False,
        )

    async def close(self) -> None:
        await self.client.aclose()

    def _build_headers(self) -> dict[str, str]:
        headers = {}
        if self.config.vault_secret:
            headers["X-Ingest-Secret"] = self.config.vault_secret
        return headers

    async def process_task(self, task: Task) -> None:
        logger.info(f"Processing task: {task.task_id}")
        start_time = time.time()

        task_temp_dir = self.config.temp_dir / task.task_id.replace("/", "_")
        task_temp_dir.mkdir(parents=True, exist_ok=True)

        try:
            # Step 1: Download audio segments
            logger.info(f"[1/3] Downloading {len(task.segments)} segment(s)...")
            audio_dir = task_temp_dir / "audio"
            audio_dir.mkdir(exist_ok=True)
            await self._download_segments(task, audio_dir)

            # Step 2: Preprocess ASR (transcode -> VAD -> ASR -> SRT)
            logger.info(f"[2/3] Preprocess ASR...")
            segments_meta = [
                {
                    "segmentIndex": seg.segment_index,
                    "fileName": seg.file_name,
                    "duration": seg.duration,
                    "status": seg.status,
                    "preprocessStatus": seg.preprocess_status,
                }
                for seg in task.segments
            ]

            async def _on_status_change(seg_index: int, status: str) -> None:
                logger.info(f"Segment {seg_index} -> {status}")
                if status in ("preprocessed", "failed"):
                    await self._update_segment_preprocess_status(
                        task.user_id, task.base_name, seg_index, status,
                    )

            merged_srt = await self.preprocessor.process_session(
                segments_meta=segments_meta,
                audio_dir=audio_dir,
                base_name=task.base_name,
                temp_dir=task_temp_dir / "work",
                on_status_change=_on_status_change,
            )

            # Step 2.5: Upload SRT files to Vault
            if task.audio_dir:
                await self._upload_srt_files(task, audio_dir, task.audio_dir)

            # Step 3: Professional ASR (TODO, future change)
            logger.info(f"[3/3] Professional ASR (TODO)...")

            elapsed = time.time() - start_time
            logger.info(f"Task completed: {task.task_id} ({elapsed:.1f}s)")

            if self.complete_fn:
                success = await self.complete_fn(task.task_id)
                if not success:
                    raise Exception("Failed to mark task as completed in Vault")

        except Exception as e:
            elapsed = time.time() - start_time
            logger.error(
                f"Task failed: {task.task_id} ({elapsed:.1f}s): {e}", exc_info=True
            )
            raise

        finally:
            try:
                import shutil
                shutil.rmtree(task_temp_dir, ignore_errors=True)
            except Exception as e:
                logger.warning(f"Failed to cleanup temp dir {task_temp_dir}: {e}")

    async def _download_segments(self, task: Task, output_dir: Path) -> list[Path]:
        downloaded_files = []

        for segment in task.segments:
            segment_index = segment.segment_index
            file_name = segment.file_name

            # Skip downloading audio for already-preprocessed segments;
            # download their existing SRT instead for merge.
            # If SRT download fails, fall back to downloading audio so
            # preprocess.py can force-reprocess the segment.
            if segment.preprocess_status == "preprocessed":
                srt_ok = await self._download_existing_srt(
                    task, segment_index, output_dir,
                )
                if srt_ok:
                    logger.debug(
                        f"Segment {segment_index} already preprocessed, "
                        f"SRT downloaded"
                    )
                    continue
                logger.warning(
                    f"Segment {segment_index} marked preprocessed but SRT "
                    f"unavailable, downloading audio for reprocess"
                )

            url = (
                f"{self.vault_url}/ingest/audio/{task.user_id}/"
                f"{task.base_name}/{segment_index}/download"
            )

            logger.debug(f"Downloading segment {segment_index}: {url}")

            try:
                resp = await self.client.get(url, headers=self._build_headers())
                resp.raise_for_status()

                output_path = output_dir / file_name
                output_path.write_bytes(resp.content)

                logger.debug(
                    f"Downloaded segment {segment_index}: {output_path} ({len(resp.content)} bytes)"
                )
                downloaded_files.append(output_path)

            except httpx.HTTPStatusError as e:
                logger.error(
                    f"Failed to download segment {segment_index}: HTTP {e.response.status_code}"
                )
                raise Exception(f"Download failed for segment {segment_index}: {e}")
            except Exception as e:
                logger.error(f"Failed to download segment {segment_index}: {e}")
                raise

        return downloaded_files

    async def _download_existing_srt(
        self, task: Task, segment_index: int, output_dir: Path,
    ) -> bool:
        """Download an already-generated per-segment SRT from Vault.

        Returns True if SRT was successfully downloaded, False otherwise.
        """
        from hemory_worker.pipeline.srt import per_file_srt_name

        srt_name = per_file_srt_name(task.base_name, segment_index)
        url = (
            f"{self.vault_url}/ingest/audio/{task.user_id}/"
            f"{task.base_name}/srt/{srt_name}"
        )
        try:
            resp = await self.client.get(url, headers=self._build_headers())
            if resp.status_code == 200:
                srt_path = output_dir / srt_name
                srt_path.write_bytes(resp.content)
                logger.debug(f"Downloaded existing SRT: {srt_name}")
                return True
            else:
                logger.debug(f"No existing SRT for segment {segment_index} (HTTP {resp.status_code})")
                return False
        except Exception as e:
            logger.debug(f"Failed to download SRT for segment {segment_index}: {e}")
            return False

    async def _upload_srt_files(
        self, task: Task, local_audio_dir: Path, vault_audio_dir: str
    ) -> None:
        """Upload generated SRT files back to Vault.

        Raises on failure so the task is not marked completed with missing results.
        """
        srt_files = list(local_audio_dir.glob("*.srt"))
        if not srt_files:
            logger.info("No SRT files to upload")
            return

        for srt_file in srt_files:
            url = f"{self.vault_url}/ingest/audio/{task.user_id}/upload-srt"
            with open(srt_file, "rb") as f:
                resp = await self.client.post(
                    url,
                    headers=self._build_headers(),
                    files={"file": (srt_file.name, f, "text/plain")},
                    data={"audio_dir": vault_audio_dir},
                )
                resp.raise_for_status()
                logger.info(f"Uploaded SRT: {srt_file.name}")

    async def _update_segment_preprocess_status(
        self,
        user_id: str,
        base_name: str,
        segment_index: int,
        preprocess_status: str,
    ) -> None:
        """Update a segment's preprocessStatus in Vault metadata."""
        url = f"{self.vault_url}/ingest/audio/{user_id}/{base_name}/segment-status"
        try:
            resp = await self.client.post(
                url,
                headers=self._build_headers(),
                data={
                    "segment_index": str(segment_index),
                    "preprocess_status": preprocess_status,
                },
            )
            resp.raise_for_status()
            logger.debug(
                f"Segment {segment_index} preprocessStatus -> {preprocess_status}"
            )
        except Exception as e:
            logger.warning(
                f"Failed to update segment {segment_index} preprocessStatus: {e}"
            )
