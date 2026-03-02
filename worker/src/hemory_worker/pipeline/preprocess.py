"""Audio preprocessing pipeline.

FFmpeg transcode -> VAD segmentation -> Preprocess ASR -> SRT generation.
"""

from __future__ import annotations

import asyncio
import json
import logging
import shutil
import subprocess
from pathlib import Path
from typing import Optional

from hemory_worker.pipeline.asr import ASRSegment, PreprocessASRBackend, create_asr_backend
from hemory_worker.pipeline.asr_apple import extract_segment_audio, offset_asr_segments
from hemory_worker.pipeline.srt import merge_srts, per_file_srt_name, write_srt
from hemory_worker.pipeline.vad import VADEngine, VADSegment, create_vad_engine

logger = logging.getLogger(__name__)

MAX_ASR_RETRIES = 3


class PreprocessingError(Exception):
    pass


class AudioPreprocessor:
    """Orchestrates the full preprocess-ASR pipeline for a recording session."""

    def __init__(
        self,
        vad_engine: str = "silero",
        vad_threshold: float = 0.5,
        preprocess_asr_backend: str = "apple",
        language: str = "auto",
        denoise_enabled: bool = True,  # kept for backward compat, unused
    ):
        self.vad: VADEngine = create_vad_engine(vad_engine, vad_threshold)
        self.asr: PreprocessASRBackend = create_asr_backend(preprocess_asr_backend)
        self.language = language

    # ------------------------------------------------------------------
    # Public API
    # ------------------------------------------------------------------

    async def process_session(
        self,
        segments_meta: list[dict],
        audio_dir: Path,
        base_name: str,
        temp_dir: Path,
        on_status_change: Optional[callable] = None,
    ) -> Path:
        """Process all segments of a recording session.

        Args:
            segments_meta: List of segment dicts from session JSON
                           (segmentIndex, fileName, duration, status).
            audio_dir: Directory containing audio files.
            base_name: Session base name (e.g. '20260228_185037').
            temp_dir: Temporary working directory.
            on_status_change: Callback(segment_index, new_status) for status updates.

        Returns:
            Path to the merged SRT file.
        """
        temp_dir.mkdir(parents=True, exist_ok=True)

        srt_paths: list[Path] = []
        durations: list[float] = []

        for seg_meta in sorted(segments_meta, key=lambda s: s.get("segmentIndex", 0)):
            seg_index = seg_meta.get("segmentIndex", 0)
            file_name = seg_meta.get("fileName", "")
            duration = float(seg_meta.get("duration", 0))
            audio_path = audio_dir / file_name

            if not audio_path.exists():
                logger.warning(f"Audio file missing, skipping: {audio_path}")
                durations.append(duration)
                srt_paths.append(audio_dir / per_file_srt_name(base_name, seg_index))
                continue

            if on_status_change:
                on_status_change(seg_index, "preprocessing")

            try:
                srt_path = await self._process_segment(
                    audio_path=audio_path,
                    base_name=base_name,
                    seg_index=seg_index,
                    output_dir=audio_dir,
                    temp_dir=temp_dir,
                )
            except Exception as e:
                logger.error(f"Failed to process segment {seg_index}: {e}")
                if on_status_change:
                    on_status_change(seg_index, "failed")
                raise PreprocessingError(
                    f"Segment {seg_index} failed: {e}"
                )
            else:
                if on_status_change:
                    on_status_change(seg_index, "preprocessed")

            srt_paths.append(srt_path)
            durations.append(duration)

        # Merge all per-segment SRTs into main SRT
        merged_path = audio_dir / f"{base_name}.srt"
        existing_srts = [p for p in srt_paths if p.exists()]
        if existing_srts:
            merge_srts(srt_paths, durations, merged_path)
            logger.info(f"Merged SRT written: {merged_path}")
        else:
            logger.info(f"No SRT files to merge for {base_name}")

        return merged_path

    # ------------------------------------------------------------------
    # Per-segment processing
    # ------------------------------------------------------------------

    async def _process_segment(
        self,
        audio_path: Path,
        base_name: str,
        seg_index: int,
        output_dir: Path,
        temp_dir: Path,
    ) -> Path:
        """Process a single audio segment: transcode -> VAD -> ASR -> SRT."""
        seg_temp = temp_dir / f"seg_{seg_index:02d}"
        seg_temp.mkdir(parents=True, exist_ok=True)

        try:
            # Step 1: Transcode to 16kHz mono WAV
            wav_path = seg_temp / "audio.wav"
            logger.debug(f"[seg {seg_index}] Transcoding {audio_path.name} -> {wav_path}")
            await asyncio.get_event_loop().run_in_executor(
                None, self._transcode, audio_path, wav_path
            )
            wav_size = wav_path.stat().st_size
            logger.debug(f"[seg {seg_index}] Transcode done, WAV size: {wav_size} bytes")

            # Step 2: VAD segmentation
            logger.debug(f"[seg {seg_index}] Running VAD (max_seg_duration={self.asr.max_segment_duration}s)")
            vad_segments = await asyncio.get_event_loop().run_in_executor(
                None, self.vad.segment_for_asr, wav_path, self.asr.max_segment_duration
            )
            logger.debug(f"[seg {seg_index}] VAD returned {len(vad_segments)} segment(s): {vad_segments}")

            # Step 3: ASR transcribe each VAD segment
            all_asr_segments: list[ASRSegment] = []

            if not vad_segments:
                logger.info(f"No speech detected in segment {seg_index}, skipping ASR")
            else:
                loop = asyncio.get_event_loop()
                for i, vad_seg in enumerate(vad_segments):
                    chunk_path = seg_temp / f"chunk_{i:04d}.wav"
                    logger.debug(
                        f"[seg {seg_index}] Extracting VAD chunk {i}: "
                        f"{vad_seg.start_ms}ms-{vad_seg.end_ms}ms "
                        f"({(vad_seg.end_ms - vad_seg.start_ms) / 1000:.1f}s)"
                    )
                    await loop.run_in_executor(
                        None, extract_segment_audio,
                        wav_path, vad_seg.start_ms, vad_seg.end_ms, chunk_path,
                    )

                    logger.debug(f"[seg {seg_index}] ASR transcribing chunk {i}")
                    asr_result = await self._transcribe_with_retry(chunk_path, self.language)
                    logger.debug(
                        f"[seg {seg_index}] ASR chunk {i} returned {len(asr_result)} segment(s)"
                    )
                    for r in asr_result:
                        logger.debug(f"  ASR: [{r.start_ms}-{r.end_ms}ms] len={len(r.text)}")

                    shifted = offset_asr_segments(asr_result, vad_seg.start_ms)
                    all_asr_segments.extend(shifted)

                    chunk_path.unlink(missing_ok=True)

            # Step 4: Write per-segment SRT only if there are results
            srt_name = per_file_srt_name(base_name, seg_index)
            srt_path = output_dir / srt_name
            if all_asr_segments:
                write_srt(all_asr_segments, srt_path)
                logger.info(f"SRT written: {srt_path} ({len(all_asr_segments)} entries)")
            else:
                srt_path.write_text("", encoding="utf-8")
                logger.info(f"Silent segment {seg_index}, wrote empty SRT: {srt_path}")

            return srt_path

        finally:
            shutil.rmtree(seg_temp, ignore_errors=True)

    async def _transcribe_with_retry(
        self, audio_path: Path, language: str = "auto"
    ) -> list[ASRSegment]:
        """Transcribe with retry logic (up to MAX_ASR_RETRIES)."""
        last_error = None
        for attempt in range(1, MAX_ASR_RETRIES + 1):
            try:
                return await self.asr.transcribe(audio_path, language)
            except Exception as e:
                last_error = e
                logger.warning(
                    f"ASR attempt {attempt}/{MAX_ASR_RETRIES} failed: {e}"
                )
        raise PreprocessingError(
            f"ASR failed after {MAX_ASR_RETRIES} attempts: {last_error}"
        )

    # ------------------------------------------------------------------
    # FFmpeg transcode
    # ------------------------------------------------------------------

    @staticmethod
    def _transcode(input_path: Path, output_path: Path) -> None:
        """Convert audio to 16kHz mono 16-bit PCM WAV with speech normalization."""
        ext = input_path.suffix.lower()
        supported = {".aac", ".m4a", ".wav", ".mp3"}
        if ext not in supported:
            raise PreprocessingError(f"Unsupported audio format: {ext}")

        cmd = [
            "ffmpeg", "-y",
            "-i", str(input_path),
            "-af", "speechnorm=e=12.5:r=0.0001:l=1",
            "-ar", "16000",
            "-ac", "1",
            "-sample_fmt", "s16",
            str(output_path),
        ]
        try:
            result = subprocess.run(cmd, capture_output=True, text=True, timeout=300)
            if result.returncode != 0:
                raise PreprocessingError(f"FFmpeg conversion failed: {result.stderr}")
        except subprocess.TimeoutExpired:
            raise PreprocessingError("FFmpeg conversion timeout (5 minutes)")
        except FileNotFoundError:
            raise PreprocessingError("FFmpeg not found")

        if not output_path.exists():
            raise PreprocessingError("FFmpeg did not produce output file")


def _is_standard_wav(path: Path) -> bool:
    """Check if WAV is already 16kHz mono 16-bit PCM."""
    try:
        cmd = [
            "ffprobe", "-v", "error",
            "-select_streams", "a:0",
            "-show_entries", "stream=sample_rate,channels,codec_name",
            "-of", "json", str(path),
        ]
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
        if result.returncode != 0:
            return False
        data = json.loads(result.stdout)
        stream = data.get("streams", [{}])[0]
        return (
            stream.get("sample_rate") == "16000"
            and stream.get("channels") == 1
            and stream.get("codec_name") == "pcm_s16le"
        )
    except Exception:
        return False
