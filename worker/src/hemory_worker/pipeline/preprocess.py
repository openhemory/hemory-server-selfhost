"""Audio preprocessing pipeline.

FFmpeg transcode -> VAD segmentation -> Preprocess ASR -> SRT generation.
"""

from __future__ import annotations

import asyncio
import inspect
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

    @staticmethod
    async def _call_status(on_status_change, seg_index: int, status: str) -> None:
        if on_status_change is None:
            return
        result = on_status_change(seg_index, status)
        if inspect.isawaitable(result):
            await result

    async def process_session(
        self,
        segments_meta: list[dict],
        audio_dir: Path,
        base_name: str,
        temp_dir: Path,
        on_status_change: Optional[callable] = None,
    ) -> Path:
        """Process all segments of a recording session (incremental).

        Segments with preprocessStatus == "preprocessed" are skipped.
        After each newly processed segment, the merged SRT is rewritten
        so partial results are available immediately.

        Args:
            segments_meta: List of segment dicts from session JSON
                           (segmentIndex, fileName, duration, status, preprocessStatus).
            audio_dir: Directory containing audio files.
            base_name: Session base name (e.g. '20260228_185037').
            temp_dir: Temporary working directory.
            on_status_change: Callback(segment_index, new_status) for status updates.

        Returns:
            Path to the merged SRT file.
        """
        temp_dir.mkdir(parents=True, exist_ok=True)

        sorted_segments = sorted(segments_meta, key=lambda s: s.get("segmentIndex", 0))

        # Collect SRT paths and durations for all segments (including already-done ones)
        srt_paths: list[Path] = []
        durations: list[float] = []

        for seg_meta in sorted_segments:
            seg_index = seg_meta.get("segmentIndex", 0)
            file_name = seg_meta.get("fileName", "")
            duration = float(seg_meta.get("duration", 0))
            preprocess_status = seg_meta.get("preprocessStatus")
            audio_path = audio_dir / file_name

            srt_name = per_file_srt_name(base_name, seg_index)
            srt_path = audio_dir / srt_name

            # Already preprocessed — reuse existing SRT if it exists
            if preprocess_status == "preprocessed":
                if srt_path.exists():
                    logger.info(f"Segment {seg_index} already preprocessed, skipping")
                    srt_paths.append(srt_path)
                    durations.append(duration)
                    continue
                else:
                    logger.warning(
                        f"Segment {seg_index} marked preprocessed but SRT missing, "
                        f"forcing reprocess"
                    )

            if not audio_path.exists():
                logger.warning(f"Audio file missing, skipping: {audio_path}")
                srt_paths.append(srt_path)
                durations.append(duration)
                continue

            await self._call_status(on_status_change, seg_index, "preprocessing")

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
                await self._call_status(on_status_change, seg_index, "failed")
                raise PreprocessingError(
                    f"Segment {seg_index} failed: {e}"
                )
            else:
                await self._call_status(on_status_change, seg_index, "preprocessed")

            srt_paths.append(srt_path)
            durations.append(duration)

            # Rewrite merged SRT after each newly processed segment
            merged_path = audio_dir / f"{base_name}.srt"
            existing_srts = [p for p in srt_paths if p.exists()]
            if existing_srts:
                merge_srts(srt_paths, durations, merged_path)
                logger.info(f"Merged SRT updated ({len(existing_srts)} segment(s)): {merged_path}")

        # Final merge (covers the case where only skipped segments exist)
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

                    if not asr_result:
                        self._preserve_err_chunk(chunk_path, base_name, seg_index, i, vad_seg)

                    shifted = offset_asr_segments(asr_result, vad_seg.start_ms)
                    all_asr_segments.extend(shifted)

                    chunk_path.unlink(missing_ok=True)

                    if i < len(vad_segments) - 1:
                        await asyncio.sleep(0.5)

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

    @staticmethod
    def _preserve_err_chunk(
        chunk_path: Path,
        base_name: str,
        seg_index: int,
        chunk_index: int,
        vad_seg: VADSegment,
    ) -> None:
        """ASR 返回空结果时，将原音频 chunk 保留到 tmp err 目录供排查。"""
        import tempfile
        err_dir = Path(tempfile.gettempdir()) / "hemory_worker" / "err"
        err_dir.mkdir(parents=True, exist_ok=True)
        dest = err_dir / f"{base_name}_seg{seg_index:02d}_chunk{chunk_index:04d}_{vad_seg.start_ms}-{vad_seg.end_ms}ms.wav"
        shutil.copy2(chunk_path, dest)
        logger.warning(
            f"ASR returned empty for chunk {chunk_index} "
            f"(seg {seg_index}, {vad_seg.start_ms}-{vad_seg.end_ms}ms), "
            f"audio preserved: {dest}"
        )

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
