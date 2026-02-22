"""Timeline query API endpoints."""

from __future__ import annotations

import logging
from datetime import UTC, datetime, timedelta
from typing import Optional

from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException, Request, Response

from hemory_vault.core_data.filesystem import (
    StorageBackend,
    read_timeline,
)
from hemory_vault.timeline.models import (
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


def create_timeline_router(backend: StorageBackend, auth, extract_auth_user_id) -> APIRouter:
    """Create timeline API router.

    Args:
        backend: Storage backend instance.
        auth: Auth dependency.
        extract_auth_user_id: Function to extract user_id from auth result.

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
