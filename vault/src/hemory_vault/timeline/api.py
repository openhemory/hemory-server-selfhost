"""Timeline query API endpoints."""

from __future__ import annotations

import json
import logging
import re
import zoneinfo
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Optional

from fastapi import APIRouter, BackgroundTasks, Body, Depends, HTTPException, Request, Response
from fastapi.responses import PlainTextResponse

from hemory_vault.core_data.filesystem import (
    StorageBackend,
    read_timeline,
)
from hemory_vault.core_data.srt_parser import ms_to_timestamp, timestamp_to_ms, _TIMECODE_LINE_RE
from hemory_vault.timeline.models import (
    AISplitRequest,
    DailyTimeline,
    DailyTimelineSummary,
    TimelineEnhanceRequest,
    TimelineRangeResponse,
    TimelineRebuildRequest,
)

logger = logging.getLogger(__name__)

DATE_FORMAT = "%Y-%m-%d"


def _validate_date(date_str: str) -> str:
    """Validate and return date string in YYYY-MM-DD format."""
    try:
        datetime.strptime(date_str, DATE_FORMAT)
    except ValueError:
        raise HTTPException(status_code=422, detail=f"Invalid date format: {date_str}. Expected YYYY-MM-DD")
    return date_str


def create_timeline_router(backend: StorageBackend, auth, extract_auth_user_id, config=None) -> APIRouter:
    """Create timeline API router.

    Args:
        backend: Storage backend instance.
        auth: Auth dependency.
        extract_auth_user_id: Function to extract user_id from auth result.
        config: VaultConfig instance (needed for LLM endpoints).

    Returns:
        FastAPI APIRouter with timeline endpoints.
    """
    router = APIRouter(prefix="/timeline", tags=["timeline"])

    @router.get("/range")
    async def get_timeline_range(
        start: Optional[str] = None,
        end: Optional[str] = None,
        auth_user_id=Depends(auth),
        request: Request = None,
    ) -> TimelineRangeResponse:
        """Get timeline summaries for a date range.

        Defaults to last 30 days if start/end not provided.
        Only returns days that have timeline data.
        """
        # Determine user_id
        user_id = extract_auth_user_id(auth_user_id)
        if user_id is None:
            user_id = request.query_params.get("user_id")
            if not user_id:
                raise HTTPException(status_code=400, detail="user_id query parameter required for worker auth")

        # Default range: last 30 days
        today = datetime.now(UTC).date()
        if start is None:
            start = (today - timedelta(days=30)).strftime(DATE_FORMAT)
        if end is None:
            end = today.strftime(DATE_FORMAT)

        start = _validate_date(start)
        end = _validate_date(end)

        start_date = datetime.strptime(start, DATE_FORMAT).date()
        end_date = datetime.strptime(end, DATE_FORMAT).date()

        if start_date > end_date:
            raise HTTPException(status_code=422, detail="start must be <= end")
        if (end_date - start_date).days > 365:
            raise HTTPException(status_code=422, detail="Range must not exceed 365 days")

        # Scan each day in range
        days: list[DailyTimelineSummary] = []
        current = start_date
        while current <= end_date:
            date_str = current.strftime(DATE_FORMAT)
            data = read_timeline(backend, user_id, date_str)
            if data is not None:
                segments = data.get("segments", [])
                total_duration = sum(s.get("duration_ms", 0) for s in segments)
                days.append(DailyTimelineSummary(
                    date=date_str,
                    version=data.get("version", 0),
                    segment_count=len(segments),
                    total_duration_ms=total_duration,
                ))
            current += timedelta(days=1)

        return TimelineRangeResponse(start=start, end=end, days=days)

    @router.get("/{date}")
    async def get_daily_timeline(
        date: str,
        auth_user_id=Depends(auth),
        request: Request = None,
    ) -> Response:
        """Get timeline data for a specific date.

        Supports conditional requests via If-None-Match header
        with the timeline version number.
        """
        date = _validate_date(date)

        # Determine user_id
        user_id = extract_auth_user_id(auth_user_id)
        if user_id is None:
            # Shared-secret auth: require user_id query param
            user_id = request.query_params.get("user_id")
            if not user_id:
                raise HTTPException(status_code=400, detail="user_id query parameter required for worker auth")

        data = read_timeline(backend, user_id, date)

        if data is None:
            # Return empty timeline for dates with no data
            import json
            empty = {"date": date, "version": 0, "updated_at": None, "segments": []}
            return Response(
                content=json.dumps(empty, ensure_ascii=False),
                media_type="application/json",
                headers={"ETag": "0"},
            )

        # Check If-None-Match for conditional request
        if_none_match = request.headers.get("if-none-match") if request else None
        if if_none_match is not None:
            try:
                client_version = int(if_none_match.strip('"'))
                if client_version == data.get("version", 0):
                    return Response(status_code=304)
            except (ValueError, TypeError):
                pass

        import json
        return Response(
            content=json.dumps(data, ensure_ascii=False),
            media_type="application/json",
            headers={"ETag": str(data.get("version", 0))},
        )

    # --- Internal API endpoints ---

    @router.post("/rebuild", status_code=202)
    async def rebuild_timeline(
        req: TimelineRebuildRequest,
        background_tasks: BackgroundTasks,
        auth_user_id=Depends(auth),
    ) -> dict:
        """Rebuild timeline for a user (single day or full).

        Returns 202 Accepted, rebuild runs in background.
        """
        from hemory_vault.timeline.rebuilder import rebuild_all_timelines, rebuild_day_timeline

        # Validate auth: JWT must match req.user_id
        user_id = extract_auth_user_id(auth_user_id)
        if user_id is not None:
            # JWT auth: enforce same user
            if user_id != req.user_id:
                raise HTTPException(status_code=403, detail="Cannot rebuild timeline for other users")
        # Shared-secret auth (user_id is None): allow for backward compatibility

        if req.date:
            _validate_date(req.date)
            background_tasks.add_task(rebuild_day_timeline, backend, req.user_id, req.date)
            return {"message": f"Rebuild started for {req.user_id}/{req.date}"}
        else:
            background_tasks.add_task(rebuild_all_timelines, backend, req.user_id)
            return {"message": f"Full rebuild started for {req.user_id}"}

    @router.get("/{date}/srt", response_class=PlainTextResponse)
    async def get_day_srt(
        date: str,
        tz: str = None,
        auth_user_id=Depends(auth),
        request: Request = None,
    ):
        """Get merged full-day SRT for a specific date.

        Scans all audio sessions for the given day, reads each session's
        JSON metadata for start time and per-segment SRT files, offsets
        timestamps to absolute day time, and returns a single merged SRT.

        Uses cache: if the persisted SRT is still fresh (srt_generated_at
        >= timeline updated_at), returns the cached file directly.
        """
        date = _validate_date(date)

        user_id = extract_auth_user_id(auth_user_id)
        if user_id is None:
            user_id = request.query_params.get("user_id") if request else None
            if not user_id:
                raise HTTPException(status_code=400, detail="user_id required")

        from hemory_vault.shared.storage.local import LocalStorageBackend
        if not isinstance(backend, LocalStorageBackend):
            raise HTTPException(status_code=500, detail="Requires LocalStorageBackend")

        # date = "YYYY-MM-DD" -> year=YYYY, mmdd=MMDD
        year = date[:4]
        mmdd = date[5:7] + date[8:10]
        audio_day_dir = f"{user_id}/audio/{year}/{mmdd}"

        if not backend.exists(audio_day_dir):
            raise HTTPException(status_code=404, detail=f"No audio data for {date}")

        resolved_dir = backend.resolve_path(audio_day_dir)
        if not resolved_dir.is_dir():
            raise HTTPException(status_code=404, detail=f"No audio data for {date}")

        # --- Cache check: return persisted SRT if data hasn't changed ---
        # Normalise tz key so None / empty both map to "UTC".
        effective_tz = tz or "UTC"
        srt_rel_path = f"{user_id}/timeline/{year}/{mmdd}.srt"
        timeline = read_timeline(backend, user_id, date)
        srt_gen = (timeline or {}).get("srt_generated_at")
        srt_tz = (timeline or {}).get("srt_tz")
        data_updated = (timeline or {}).get("updated_at")

        if (
            srt_gen
            and data_updated
            and srt_gen >= data_updated
            and srt_tz == effective_tz
            and backend.exists(srt_rel_path)
        ):
            cached_srt = backend.read_text(srt_rel_path)
            if cached_srt.strip():
                logger.debug("Returning cached SRT for %s/%s (tz=%s)", user_id, date, effective_tz)
                return PlainTextResponse(
                    content=cached_srt,
                    media_type="text/plain; charset=utf-8",
                    headers={
                        "Content-Disposition": f'attachment; filename="{date}.srt"',
                    },
                )

        # Collect sessions: read each JSON metadata
        sessions: list[dict] = []
        for json_file in sorted(resolved_dir.glob("*.json")):
            try:
                meta = json.loads(json_file.read_text(encoding="utf-8"))
                base_name = json_file.stem
                session_start = meta.get("sessionStartTime")
                if not session_start:
                    continue
                sessions.append({
                    "base_name": base_name,
                    "session_start": session_start,
                    "meta": meta,
                    "dir": resolved_dir,
                })
            except Exception:
                continue

        if not sessions:
            raise HTTPException(status_code=404, detail=f"No sessions found for {date}")

        # Sort sessions by start time
        sessions.sort(key=lambda s: s["session_start"])

        # Parse date start (local midnight) for absolute offset calculation
        # Use client-provided timezone; fall back to UTC if not specified.
        try:
            user_tz = zoneinfo.ZoneInfo(tz) if tz else UTC
        except (KeyError, ValueError):
            user_tz = UTC
        day_midnight = datetime.fromisoformat(f"{date}T00:00:00").replace(tzinfo=user_tz)

        merged_entries: list[dict] = []

        for session in sessions:
            # Use sessionStartTime (UTC) from audio JSON, converted to user timezone.
            try:
                sst = session["session_start"]
                sst_utc = datetime.fromisoformat(sst.replace("Z", "+00:00"))
                session_start_dt = sst_utc.astimezone(user_tz)
            except Exception:
                continue

            session_offset_ms = int(
                (session_start_dt - day_midnight).total_seconds() * 1000
            )

            segments = session["meta"].get("segments", [])
            segments.sort(key=lambda s: s.get("segmentIndex", 0))

            # Track cumulative offset within session (each segment follows the previous)
            segment_cumulative_ms = 0

            for seg in segments:
                seg_idx = seg.get("segmentIndex", 0)
                srt_filename = f"{session['base_name']}_{seg_idx:02d}.srt"
                srt_path = session["dir"] / srt_filename

                if not srt_path.exists():
                    # Try merged session-level SRT
                    if seg_idx == 0:
                        alt_path = session["dir"] / f"{session['base_name']}.srt"
                        if alt_path.exists():
                            srt_path = alt_path
                        else:
                            # Accumulate duration and skip
                            seg_duration = (seg.get("duration") or 0) * 1000
                            segment_cumulative_ms += seg_duration
                            continue
                    else:
                        seg_duration = (seg.get("duration") or 0) * 1000
                        segment_cumulative_ms += seg_duration
                        continue

                srt_content = srt_path.read_text(encoding="utf-8")
                if not srt_content.strip():
                    seg_duration = (seg.get("duration") or 0) * 1000
                    segment_cumulative_ms += seg_duration
                    continue

                # Parse and offset each entry
                abs_offset_ms = session_offset_ms + segment_cumulative_ms
                blocks = re.split(r"\n\s*\n", srt_content.strip())
                max_end_ms = 0

                for block in blocks:
                    block = block.strip()
                    if not block:
                        continue
                    lines = block.split("\n")
                    if len(lines) < 3:
                        continue

                    tc_match = _TIMECODE_LINE_RE.match(lines[1].strip())
                    if not tc_match:
                        continue

                    try:
                        start_ms = timestamp_to_ms(tc_match.group(1)) + abs_offset_ms
                        end_ms = timestamp_to_ms(tc_match.group(2)) + abs_offset_ms
                    except ValueError:
                        continue

                    text = "\n".join(lines[2:])
                    max_end_ms = max(max_end_ms, end_ms - abs_offset_ms)

                    merged_entries.append({
                        "start_ms": start_ms,
                        "end_ms": end_ms,
                        "text": text,
                    })

                # Use actual max SRT end time or segment duration for cumulative offset
                seg_duration = (seg.get("duration") or 0) * 1000
                segment_cumulative_ms += max(max_end_ms, seg_duration)

        if not merged_entries:
            raise HTTPException(status_code=404, detail=f"No SRT content found for {date}")

        # Sort by start time and renumber
        merged_entries.sort(key=lambda e: e["start_ms"])
        srt_lines: list[str] = []
        for i, entry in enumerate(merged_entries, 1):
            srt_lines.append(str(i))
            srt_lines.append(
                f"{ms_to_timestamp(entry['start_ms'])} --> {ms_to_timestamp(entry['end_ms'])}"
            )
            srt_lines.append(entry["text"])
            srt_lines.append("")

        srt_output = "\n".join(srt_lines)

        # 持久化全日 SRT 到 timeline/yyyy/MMDD.srt
        from hemory_vault.core_data.filesystem import (
            timeline_dir_path,
            write_timeline_locked,
        )
        srt_rel_path = f"{user_id}/timeline/{year}/{mmdd}.srt"
        try:
            backend.makedirs(timeline_dir_path(user_id, date))
            backend.write_text(srt_rel_path, srt_output)

            now_iso = datetime.now(UTC).isoformat()

            def _stamp_srt_gen(existing: dict | None) -> dict:
                if existing is None:
                    existing = {"date": date, "version": 0, "updated_at": None, "segments": []}
                existing["srt_generated_at"] = now_iso
                existing["srt_tz"] = effective_tz
                return existing

            write_timeline_locked(backend, user_id, date, _stamp_srt_gen)
            logger.info("Day SRT saved: %s (srt_generated_at=%s)", srt_rel_path, now_iso)
        except Exception:
            logger.exception("Failed to persist day SRT for %s/%s", user_id, date)

        return PlainTextResponse(
            content=srt_output,
            media_type="text/plain; charset=utf-8",
            headers={
                "Content-Disposition": f'attachment; filename="{date}.srt"',
            },
        )

    @router.get("/{date}/speech-density")
    async def get_speech_density(
        date: str,
        tz: str = None,
        auth_user_id=Depends(auth),
        request: Request = None,
    ):
        """Get speech density for a specific date.

        Computes character-count density in 5-minute buckets from the
        persisted daily SRT file.  Results are cached in a
        ``.density.json`` file next to the SRT.

        If the underlying timeline data has changed since the SRT was
        last generated, the SRT is regenerated first so density reflects
        the latest audio data.
        """
        date = _validate_date(date)

        user_id = extract_auth_user_id(auth_user_id)
        if user_id is None:
            user_id = request.query_params.get("user_id") if request else None
            if not user_id:
                raise HTTPException(status_code=400, detail="user_id required")

        # Ensure SRT is fresh before computing density.
        # Rebuild when data changed OR when the cached SRT was built for
        # a different timezone (tz mismatch).
        effective_tz = tz or "UTC"
        timeline = read_timeline(backend, user_id, date)
        srt_gen = (timeline or {}).get("srt_generated_at")
        srt_tz = (timeline or {}).get("srt_tz")
        data_updated = (timeline or {}).get("updated_at")
        need_rebuild = (
            (data_updated and (not srt_gen or srt_gen < data_updated))
            or srt_tz != effective_tz
        )
        if need_rebuild:
            try:
                await get_day_srt(date, tz, auth_user_id, request)
            except HTTPException:
                pass  # SRT generation may fail (no data); density will handle it

        from hemory_vault.timeline.density import load_or_compute_density

        result = load_or_compute_density(backend, user_id, date)
        if result is None:
            raise HTTPException(status_code=404, detail=f"No SRT data for {date}")

        return result

    @router.get("/{date}/ai-split")
    async def get_ai_split(
        date: str,
        auth_user_id=Depends(auth),
        request: Request = None,
    ):
        """Get cached AI split result for a specific date."""
        date = _validate_date(date)

        user_id = extract_auth_user_id(auth_user_id)
        if user_id is None:
            user_id = request.query_params.get("user_id") if request else None
            if not user_id:
                raise HTTPException(status_code=400, detail="user_id required")

        from hemory_vault.timeline.ai_split import load_cached_ai_split

        cached = load_cached_ai_split(backend, user_id, date)
        if cached is None:
            raise HTTPException(status_code=404, detail=f"No AI split data for {date}")
        return cached

    @router.post("/{date}/ai-split")
    async def generate_ai_split_endpoint(
        date: str,
        req: Optional[AISplitRequest] = Body(default=None),
        auth_user_id=Depends(auth),
        request: Request = None,
    ):
        """Generate AI conversation split from daily SRT."""
        date = _validate_date(date)

        user_id = extract_auth_user_id(auth_user_id)
        if user_id is None:
            user_id = request.query_params.get("user_id") if request else None
            if not user_id:
                raise HTTPException(status_code=400, detail="user_id required")

        if config is None:
            raise HTTPException(status_code=500, detail="VaultConfig not available")

        # Ensure SRT is fresh
        effective_tz = (req.tz if req and req.tz else None) or "UTC"
        timeline = read_timeline(backend, user_id, date)
        srt_gen = (timeline or {}).get("srt_generated_at")
        srt_tz = (timeline or {}).get("srt_tz")
        data_updated = (timeline or {}).get("updated_at")
        need_rebuild = (
            (data_updated and (not srt_gen or srt_gen < data_updated))
            or srt_tz != effective_tz
        )
        if need_rebuild:
            try:
                await get_day_srt(date, req.tz if req and req.tz else None, auth_user_id, request)
            except HTTPException:
                pass

        force = req.force if req else False

        from hemory_vault.timeline.ai_split import generate_ai_split

        try:
            result = await generate_ai_split(backend, user_id, date, config, force=force)
            return result
        except FileNotFoundError as e:
            raise HTTPException(status_code=404, detail=str(e))
        except ValueError as e:
            raise HTTPException(status_code=422, detail=str(e))
        except RuntimeError as e:
            raise HTTPException(status_code=503, detail=str(e))

    return router


def create_internal_timeline_router(backend: StorageBackend, auth, extract_auth_user_id) -> APIRouter:
    """Create internal timeline API router for Worker communication.

    Args:
        backend: Storage backend instance.
        auth: Auth dependency.
        extract_auth_user_id: Function to extract user_id from auth result.

    Returns:
        FastAPI APIRouter with internal timeline endpoints.
    """
    router = APIRouter(prefix="/internal/timeline", tags=["timeline-internal"])

    @router.post("/enhance")
    async def enhance_timeline(
        req: TimelineEnhanceRequest,
        auth_user_id=Depends(auth),
    ) -> dict:
        """Receive timeline enhancement data from Worker.
        
        This is an internal endpoint - only accessible via shared-secret auth.
        """
        from hemory_vault.timeline.enhancer import enhance_timeline_segment

        # Validate: only allow shared-secret auth (worker identity)
        user_id = extract_auth_user_id(auth_user_id)
        if user_id is not None:
            # JWT auth not allowed for internal endpoints
            raise HTTPException(status_code=403, detail="Internal endpoint requires service authentication")

        result = enhance_timeline_segment(
            backend=backend,
            user_id=req.user_id,
            base_name=req.base_name,
            conv_id=req.conv_id,
            effective_duration_ms=req.effective_duration_ms,
            silence_ratio=req.silence_ratio,
            speaker_count=req.speaker_count,
            speakers=req.speakers,
        )

        if result is None:
            raise HTTPException(status_code=404, detail=f"Segment {req.base_name} not found in timeline")

        return {"message": f"Timeline enhanced for {req.base_name}", "path": result}

    return router
