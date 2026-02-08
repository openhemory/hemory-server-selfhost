"""SRT parser for vault.

Parses SRT files with [spk_NN] speaker labels into structured utterances.

SRT format expected:
    1
    00:00:01,500 --> 00:00:04,000
    [spk_00] Hello, how are you?

    2
    00:00:04,500 --> 00:00:07,200
    [spk_01] I'm doing well, thanks.
"""

from __future__ import annotations

import re
from typing import Any, Optional

# Regex patterns
_TIMESTAMP_RE = re.compile(
    r"(\d{1,2}):(\d{2}):(\d{2})[,.](\d{3})"
)
_TIMECODE_LINE_RE = re.compile(
    r"(\d{1,2}:\d{2}:\d{2}[,.]\d{3})\s*-->\s*(\d{1,2}:\d{2}:\d{2}[,.]\d{3})"
)
_SPEAKER_RE = re.compile(r"^\[spk_(\d+)\]\s*")


def timestamp_to_ms(ts: str) -> int:
    """Convert SRT timestamp to milliseconds.

    Args:
        ts: Timestamp string like "00:01:23,456" or "00:01:23.456".

    Returns:
        Time in milliseconds.

    Raises:
        ValueError: If timestamp format is invalid.
    """
    m = _TIMESTAMP_RE.match(ts.strip())
    if not m:
        raise ValueError(f"Invalid SRT timestamp: {ts}")
    hours, minutes, seconds, millis = int(m.group(1)), int(m.group(2)), int(m.group(3)), int(m.group(4))
    return hours * 3600000 + minutes * 60000 + seconds * 1000 + millis


def ms_to_timestamp(ms: int) -> str:
    """Convert milliseconds to SRT timestamp format.

    Args:
        ms: Time in milliseconds.

    Returns:
        Timestamp string like "00:01:23,456".
    """
    hours = ms // 3600000
    ms %= 3600000
    minutes = ms // 60000
    ms %= 60000
    seconds = ms // 1000
    millis = ms % 1000
    return f"{hours:02d}:{minutes:02d}:{seconds:02d},{millis:03d}"


def parse_srt(srt_content: str) -> list[dict[str, Any]]:
    """Parse SRT content into a list of utterance dicts.

    Each utterance dict contains:
        - seq (int): SRT sequence number (1-based)
        - start_ms (int): Start time in milliseconds
        - end_ms (int): End time in milliseconds
        - speaker_label (str | None): Speaker label like "spk_00", or None
        - text (str): Utterance text (without speaker label prefix)

    Args:
        srt_content: Raw SRT file content.

    Returns:
        List of utterance dicts, ordered by sequence number.
    """
    utterances: list[dict[str, Any]] = []

    # Split into blocks separated by blank lines
    blocks = re.split(r"\n\s*\n", srt_content.strip())

    for block in blocks:
        block = block.strip()
        if not block:
            continue

        lines = block.split("\n")
        if len(lines) < 3:
            # Malformed block — try to salvage
            if len(lines) == 2:
                # Maybe missing sequence number
                lines = ["0"] + lines
            else:
                continue

        # Line 1: sequence number
        try:
            seq = int(lines[0].strip())
        except ValueError:
            continue

        # Line 2: timecodes
        tc_match = _TIMECODE_LINE_RE.match(lines[1].strip())
        if not tc_match:
            continue

        try:
            start_ms = timestamp_to_ms(tc_match.group(1))
            end_ms = timestamp_to_ms(tc_match.group(2))
        except ValueError:
            continue

        # Lines 3+: text content (may span multiple lines)
        text_lines = lines[2:]
        raw_text = " ".join(line.strip() for line in text_lines if line.strip())

        # Extract speaker label
        speaker_label: Optional[str] = None
        spk_match = _SPEAKER_RE.match(raw_text)
        if spk_match:
            speaker_label = f"spk_{spk_match.group(1)}"
            raw_text = raw_text[spk_match.end():]

        utterances.append({
            "seq": seq,
            "start_ms": start_ms,
            "end_ms": end_ms,
            "speaker_label": speaker_label,
            "text": raw_text.strip(),
        })

    # Sort by sequence number (should already be ordered, but be safe)
    utterances.sort(key=lambda u: u["seq"])
    return utterances


def parse_uri(uri: str) -> tuple[str, Optional[int]]:
    """Parse a vault URI into conv_id and optional utterance sequence.

    URI format: "conv_YYYYMMDD_HHmmss[_NN]" or "conv_YYYYMMDD_HHmmss[_NN]#42"

    Args:
        uri: Vault URI string.

    Returns:
        Tuple of (conv_id, seq_number_or_None).

    Raises:
        ValueError: If URI format is invalid.
    """
    if "#" in uri:
        conv_id, seq_str = uri.rsplit("#", 1)
        try:
            seq = int(seq_str)
        except ValueError:
            raise ValueError(f"Invalid utterance sequence in URI: {uri}")
        return conv_id, seq
    return uri, None
