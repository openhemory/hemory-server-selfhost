"""SRT subtitle file generation and merging."""

from __future__ import annotations

from pathlib import Path

from hemory_worker.pipeline.asr import ASRSegment


def format_srt_time(ms: int) -> str:
    """Format milliseconds as SRT timestamp HH:MM:SS,mmm."""
    if ms < 0:
        ms = 0
    hours = ms // 3_600_000
    ms %= 3_600_000
    minutes = ms // 60_000
    ms %= 60_000
    seconds = ms // 1_000
    millis = ms % 1_000
    return f"{hours:02d}:{minutes:02d}:{seconds:02d},{millis:03d}"


def write_srt(segments: list[ASRSegment], output_path: Path) -> None:
    """Write ASR segments as a standard SRT file (UTF-8)."""
    lines = []
    for i, seg in enumerate(segments, start=1):
        lines.append(str(i))
        lines.append(f"{format_srt_time(seg.start_ms)} --> {format_srt_time(seg.end_ms)}")
        lines.append(seg.text)
        lines.append("")
    output_path.write_text("\n".join(lines), encoding="utf-8")


def per_file_srt_name(base_name: str, segment_index: int) -> str:
    """Generate per-segment SRT filename. segment_index=0 -> baseName_00.srt."""
    return f"{base_name}_{segment_index:02d}.srt"


def merge_srts(
    srt_paths: list[Path],
    durations: list[float],
    output_path: Path,
) -> None:
    """Merge multiple per-segment SRTs into one, adjusting timestamps.

    Args:
        srt_paths: Ordered list of per-segment SRT file paths.
        durations: Duration in seconds for each segment (same order).
        output_path: Path for the merged SRT file.
    """
    all_segments: list[ASRSegment] = []
    offset_ms = 0

    for srt_path, duration in zip(srt_paths, durations):
        if srt_path.exists():
            segments = parse_srt(srt_path)
            for seg in segments:
                all_segments.append(ASRSegment(
                    text=seg.text,
                    start_ms=seg.start_ms + offset_ms,
                    end_ms=seg.end_ms + offset_ms,
                ))
        offset_ms += int(duration * 1000)

    write_srt(all_segments, output_path)


def parse_srt(srt_path: Path) -> list[ASRSegment]:
    """Parse an SRT file into ASRSegment list."""
    text = srt_path.read_text(encoding="utf-8")
    segments = []
    blocks = text.strip().split("\n\n")

    for block in blocks:
        lines = block.strip().splitlines()
        if len(lines) < 3:
            continue
        # lines[0] = sequence number
        # lines[1] = timestamps
        # lines[2:] = text
        time_line = lines[1]
        parts = time_line.split(" --> ")
        if len(parts) != 2:
            continue
        start_ms = _parse_srt_time(parts[0].strip())
        end_ms = _parse_srt_time(parts[1].strip())
        seg_text = "\n".join(lines[2:]).strip()
        if seg_text:
            segments.append(ASRSegment(text=seg_text, start_ms=start_ms, end_ms=end_ms))

    return segments


def _parse_srt_time(ts: str) -> int:
    """Parse HH:MM:SS,mmm to milliseconds."""
    ts = ts.replace(",", ".")
    parts = ts.split(":")
    hours = int(parts[0])
    minutes = int(parts[1])
    sec_parts = parts[2].split(".")
    seconds = int(sec_parts[0])
    millis = int(sec_parts[1]) if len(sec_parts) > 1 else 0
    return hours * 3_600_000 + minutes * 60_000 + seconds * 1_000 + millis
