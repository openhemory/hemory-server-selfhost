"""Vault FastAPI application.

Provides the ingest API endpoints and health check.
Referenced by cli.py as "hemory_vault.api.app:create_app".
"""

from __future__ import annotations

import logging
import re
import tempfile
import time
import uuid
import zlib
from contextlib import asynccontextmanager

import crc32c as _crc32c
from pathlib import Path
from typing import Optional

from fastapi import BackgroundTasks, Depends, FastAPI, File, Form, HTTPException, UploadFile

from hemory_vault import __version__
from hemory_vault.ingest.auth import create_auth_dependency
from hemory_vault.ingest.chain import ProcessingChain
from hemory_vault.shared.auth_middleware import verify_jwt_token, AuthInfo
from hemory_vault.shared.jwt_verifier import init_jwt_verifier
from hemory_vault.shared.registration import VaultRegistrar, collect_endpoints
from hemory_vault.shared.session_validator import validate_session, SessionStatus
from hemory_vault.shared.vault_identity import get_or_create_vault_id
from hemory_vault.ingest.models import (
    AgentResultRequest,
    AgentResultResponse,
    AudioSegmentInfo,
    CompleteChunkedUploadRequest,
    CompleteChunkedUploadResponse,
    HealthResponse,
    IngestAudioResponse,
    IngestStatusResponse,
    IngestTranscriptionRequest,
    IngestTranscriptionResponse,
    InitChunkedUploadRequest,
    InitChunkedUploadResponse,
    ListAudioSegmentsResponse,
    UploadChunkResponse,
)
from hemory_vault.config import load_config
from hemory_vault.core_data.srt_parser import parse_srt
from hemory_vault.summarize.services import SummarizeEngine
from hemory_vault.voiceprint.services import VoiceprintManager
from hemory_vault.shared.storage.backend import StorageBackend
from hemory_vault.core_data.filesystem import (
    AUDIO_BASENAME_PATTERN,
    CONV_ID_PATTERN,
    audio_dir_path,
    audio_file_path,
    conv_dir_path,
    create_conversation_dir,
    init_user_space,
    parse_speakers_from_srt,
    write_meta,
    write_speakers,
    write_srt,
)
from hemory_vault.shared.storage.index import (
    connect,
    get_db_path,
    index_conversation,
    index_utterances,
    init_db,
)
from hemory_vault.shared.storage.local import LocalStorageBackend

logger = logging.getLogger(__name__)

# Maximum audio file size: 50MB
MAX_AUDIO_SIZE = 50 * 1024 * 1024

# Chunked upload limits
MAX_CHUNK_SIZE = 2 * 1024 * 1024  # 2MB per chunk (防止单请求占用过多内存)
UPLOAD_SESSION_TTL = 3600  # 1 hour (超时未完成的上传会话自动清理)
MAX_CONCURRENT_UPLOADS = 100  # 最大并发上传数


def create_app() -> FastAPI:
    """Application factory — creates and configures the FastAPI app."""
    config = load_config()

    # Initialize storage backend
    backend: StorageBackend = LocalStorageBackend(config.vault_data_path)

    # Initialize domain services
    voiceprint_mgr = VoiceprintManager(backend, config)
    summarize_engine = SummarizeEngine(backend, config)
    processing_chain = ProcessingChain(config, voiceprint_mgr, summarize_engine)

    # Auth dependency: JWT-based or legacy shared secret
    if config.jwt_auth_enabled:
        init_jwt_verifier(config.router_jwks_url)
        auth = verify_jwt_token
    else:
        auth = create_auth_dependency(config.ingest_secret)

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        """Application lifespan — startup and shutdown."""
        logger.info(f"Hemory Vault v{__version__} starting")
        logger.info(f"Data path: {config.vault_data_path}")
        logger.info(f"Storage backend: {config.storage_backend}")

        # Ensure data root exists
        backend.makedirs("")

        # Pre-load voiceprint model
        if config.voiceprint_enabled:
            voiceprint_mgr.load_model()

        # --- Vault endpoint registration ---
        registrar: VaultRegistrar | None = None
        if config.registration_enabled:
            try:
                vault_id = get_or_create_vault_id(config)
                endpoints = collect_endpoints(config, vault_id)
                registrar = VaultRegistrar(config, vault_id, endpoints)
                await registrar.start()
            except Exception as exc:
                logger.error("Vault registration startup failed: %s (continuing without registration)", exc)
                registrar = None
        else:
            logger.info("Vault endpoint registration disabled")

        yield

        # Shutdown
        if registrar is not None:
            await registrar.stop()
        voiceprint_mgr.unload_model()
        logger.info("Hemory Vault stopped")

    app = FastAPI(
        title="Hemory Vault",
        description="User core data management service",
        version=__version__,
        lifespan=lifespan,
    )

    # --- Helpers: enforce authenticated user_id & session ---

    async def _enforce_valid_session(auth_result: Optional[str] | AuthInfo) -> None:
        """Validate session for write operations.

        Session validation only applies to JWT-authenticated requests.
        For shared-secret or no-auth paths (auth_result is None/str),
        skip validation — those callers are trusted infrastructure
        (e.g., Worker calling /ingest/transcription or /ingest/agent-result).

        Raises HTTPException with the appropriate status code:
        - 401 for revoked sessions or missing sid
        - 503 for validation service unavailable (client should retry)
        """
        # Non-JWT auth (shared-secret / no auth) → skip session validation
        if not isinstance(auth_result, AuthInfo):
            return

        result = await validate_session(auth_result.session_id, config)

        if result.status == SessionStatus.VALID:
            return

        if result.status == SessionStatus.REVOKED:
            raise HTTPException(
                status_code=401,
                detail={"error": "SESSION_REVOKED", "message": result.message},
            )

        if result.status == SessionStatus.MISSING_SID:
            raise HTTPException(
                status_code=401,
                detail={"error": "SESSION_INVALID", "message": result.message},
            )

        # UNAVAILABLE — transient failure, client should retry
        raise HTTPException(
            status_code=503,
            detail={
                "error": "SESSION_VALIDATION_UNAVAILABLE",
                "message": result.message,
            },
            headers={"Retry-After": "5"},
        )

    def _extract_auth_user_id(auth_result: Optional[str] | AuthInfo) -> Optional[str]:
        """Extract authenticated user_id from auth dependency result."""
        if isinstance(auth_result, AuthInfo):
            return auth_result.user_id
        return auth_result

    def _enforce_user_id(auth_result: Optional[str] | AuthInfo, req_user_id: str) -> str:
        """Return the authoritative user_id.

        When JWT auth is active, the token's `sub` is the source of truth.
        If the request body carries a different user_id, reject it to
        prevent cross-user data access.

        For legacy shared-secret auth, auth_result is None and we fall
        back to the request body (caller is trusted infrastructure).
        """
        auth_user_id = _extract_auth_user_id(auth_result)
        
        if auth_user_id is not None:
            if req_user_id != auth_user_id:
                logger.warning(
                    f"User ID mismatch: token={auth_user_id[:10]}… "
                    f"req={req_user_id[:10]}…"
                )
                raise HTTPException(
                    status_code=403,
                    detail="User ID in request does not match authenticated user",
                )
            return auth_user_id
        return req_user_id

    # --- POST /ingest/transcription ---

    @app.post(
        "/ingest/transcription",
        response_model=IngestTranscriptionResponse,
        status_code=201,
    )
    async def ingest_transcription(
        req: IngestTranscriptionRequest,
        background_tasks: BackgroundTasks,
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> IngestTranscriptionResponse:
        """Receive raw transcription from Worker and trigger post-processing."""
        user_id = _enforce_user_id(auth_user_id, req.user_id)

        # Session validation for write operations
        await _enforce_valid_session(auth_user_id)

        conv_id = req.conv_id

        # Ensure user space exists
        init_user_space(backend, user_id)

        # Idempotency check
        from hemory_vault.core_data.filesystem import conv_dir_path

        srt_path = f"{conv_dir_path(user_id, conv_id)}/conv.srt"
        if backend.exists(srt_path):
            existing_srt = backend.read_text(srt_path)
            if existing_srt == req.srt_content:
                return IngestTranscriptionResponse(
                    conv_id=conv_id,
                    path=conv_dir_path(user_id, conv_id),
                    status="already_ingested",
                    utterance_count=len(parse_srt(existing_srt)),
                    message="Conversation already ingested (idempotent)",
                )

        # Initialize index.db for user if needed
        db_path = get_db_path(config.vault_data_path, user_id)
        if not db_path.exists():
            init_db(db_path)

        conn = connect(db_path)

        try:
            # 1. Create conversation directory
            dir_path = create_conversation_dir(backend, user_id, conv_id)

            # 2. Write conv.srt
            write_srt(backend, user_id, conv_id, req.srt_content)

            # 3. Parse speakers and write speakers.json
            speakers = parse_speakers_from_srt(req.srt_content)
            write_speakers(backend, user_id, conv_id, speakers)

            # 4. Write meta.json
            meta = {
                "conv_id": conv_id,
                "created_at": req.recorded_at,
                "source": req.source,
                "language": req.language,
                "audio": {
                    "duration_ms": req.duration_ms,
                    "path": req.audio_path,
                },
            }
            write_meta(backend, user_id, conv_id, meta)

            # 5. Parse SRT and update index
            utterances = parse_srt(req.srt_content)
            index_conversation(
                conn, conv_id, dir_path, req.recorded_at,
                duration_ms=req.duration_ms, status="ingested",
            )
            index_utterances(conn, conv_id, utterances)
            conn.commit()

        except Exception as e:
            conn.rollback()
            # Cleanup partial files
            try:
                from hemory_vault.core_data.filesystem import conv_dir_path as cdp
                backend.delete_tree(cdp(user_id, conv_id))
            except Exception:
                pass
            logger.error(f"Ingest failed for {conv_id}: {e}")
            raise HTTPException(status_code=500, detail="Ingest failed")
        finally:
            conn.close()

        # 6. Trigger async post-processing chain
        background_tasks.add_task(processing_chain.run_chain, user_id, conv_id)

        return IngestTranscriptionResponse(
            conv_id=conv_id,
            path=dir_path,
            status="ingested",
            utterance_count=len(utterances),
            message="Transcription ingested, post-processing started",
        )

    # --- POST /ingest/audio ---

    @app.post(
        "/ingest/audio",
        response_model=IngestAudioResponse,
        status_code=201,
    )
    async def ingest_audio(
        file: UploadFile = File(..., description="Audio file (aac)"),
        user_id: str = Form(..., description="User identifier (hash)"),
        base_name: str = Form(..., description="Audio session baseName (YYYYMMDD_HHmmss)"),
        segment_index: int = Form(..., description="Segment index (0=main, 1+=sub)"),
        recorded_at: str = Form(..., description="Recording timestamp (ISO 8601)"),
        duration_ms: int = Form(0, description="Audio duration in ms"),
        source: str = Form("watch", description="Audio source identifier"),
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> IngestAudioResponse:
        """Receive audio file from Watch App and store it.

        Audio files are stored flat under {user_id}/audio/{YYYYMMDD}/:
            - {baseName}.aac        (main, segment_index=0)
            - {baseName}_01.aac     (sub-segment)
            - {baseName}.json       (session metadata, watchapp-compatible)
        """
        user_id = _enforce_user_id(auth_user_id, user_id)

        # Session validation for write operations
        await _enforce_valid_session(auth_user_id)

        # Validate base_name format
        if not AUDIO_BASENAME_PATTERN.match(base_name):
            raise HTTPException(
                status_code=422,
                detail=f"Invalid base_name format: {base_name}. Expected YYYYMMDD_HHmmss",
            )

        # Validate segment_index
        if segment_index < 0:
            raise HTTPException(
                status_code=422,
                detail=f"segment_index must be >= 0, got {segment_index}",
            )

        # Ensure user space exists
        init_user_space(backend, user_id)

        # Ensure month directory exists
        month_dir = audio_dir_path(user_id, base_name)
        backend.makedirs(month_dir)

        # Build target path
        audio_path = audio_file_path(user_id, base_name, segment_index)

        # Idempotency: overwrite if exists
        status = "uploaded"
        if backend.exists(audio_path):
            status = "replaced"

        # True streaming write: read chunk → write to temp file → rename.
        # Memory peak = 1 chunk (1MB), regardless of file size.
        if not isinstance(backend, LocalStorageBackend):
            raise HTTPException(
                status_code=500,
                detail="Streaming upload requires LocalStorageBackend"
            )

        resolved_path = backend.resolve_path(audio_path)
        resolved_path.parent.mkdir(parents=True, exist_ok=True)

        total_size = 0
        chunk_size = 1024 * 1024  # 1MB
        tmp_path = None

        try:
            with tempfile.NamedTemporaryFile(
                mode='wb',
                dir=resolved_path.parent,
                delete=False,
                prefix='.tmp_',
                suffix='.aac',
            ) as tmp_file:
                tmp_path = Path(tmp_file.name)
                while True:
                    chunk = await file.read(chunk_size)
                    if not chunk:
                        break
                    total_size += len(chunk)
                    if total_size > MAX_AUDIO_SIZE:
                        raise HTTPException(
                            status_code=413,
                            detail=f"Audio file exceeds maximum size of {MAX_AUDIO_SIZE // (1024*1024)}MB"
                        )
                    tmp_file.write(chunk)
                tmp_file.flush()

            if total_size == 0:
                if tmp_path:
                    tmp_path.unlink(missing_ok=True)
                raise HTTPException(status_code=422, detail="Empty audio file")

            # Atomic rename
            tmp_path.rename(resolved_path)
            tmp_path = None  # prevent cleanup

        finally:
            # Cleanup temp file on any error
            if tmp_path is not None:
                tmp_path.unlink(missing_ok=True)

        logger.info(
            f"Audio stored: {audio_path} ({total_size} bytes, "
            f"base_name={base_name}, segment={segment_index}, source={source})"
        )

        # Write/update audio metadata JSON (Watch RecordingSessionMetadata format)
        # Uses file locking to prevent concurrent segment uploads from losing data
        from hemory_vault.core_data.filesystem import update_audio_metadata_locked
        
        # Sanitize fileName: use server-side canonical name, not client-provided
        canonical_file_name = audio_file_path(user_id, base_name, segment_index).rsplit("/", 1)[-1]
        
        def _update_metadata(existing_meta: dict | None) -> dict:
            new_segment = {
                "segmentIndex": segment_index,
                "fileName": canonical_file_name,
                "createdAt": recorded_at,
                "duration": duration_ms // 1000 if duration_ms > 0 else None,
                "fileSize": total_size,
                "status": "completed",
            }
            
            if existing_meta is None:
                return {
                    "schemaVersion": 1,
                    "sessionId": base_name,
                    "sessionStartTime": recorded_at,
                    "segments": [new_segment],
                }
            
            segments = existing_meta.get("segments", [])
            existing_idx = next(
                (i for i, s in enumerate(segments) if s.get("segmentIndex") == segment_index),
                None,
            )
            if existing_idx is not None:
                segments[existing_idx] = new_segment
            else:
                segments.append(new_segment)
            existing_meta["segments"] = segments
            return existing_meta
        
        update_audio_metadata_locked(backend, user_id, base_name, _update_metadata)
        logger.info(f"Audio metadata updated: {base_name}.json (segment {segment_index})")

        return IngestAudioResponse(
            base_name=base_name,
            segment_index=segment_index,
            path=audio_path,
            status=status,
            message=f"Audio segment {segment_index} {status}",
        )

    # --- Chunked Upload Endpoints ---
    
    # In-memory storage for active uploads (upload_id -> metadata)
    # In production, use Redis or database for persistence across restarts
    active_uploads: dict[str, dict] = {}
    
    def _reap_expired_uploads() -> int:
        """清理超时的上传会话，回收内存和临时目录。返回清理数量。"""
        now = time.monotonic()
        expired_ids = [
            uid for uid, meta in active_uploads.items()
            if now - meta.get("created_at_mono", 0) > UPLOAD_SESSION_TTL
        ]
        for uid in expired_ids:
            meta = active_uploads.pop(uid, None)
            if meta and meta.get("temp_dir"):
                try:
                    import shutil
                    shutil.rmtree(meta["temp_dir"], ignore_errors=True)
                except Exception:
                    pass
            logger.info("Reaped expired upload session: %s", uid)
        return len(expired_ids)
    
    @app.post(
        "/ingest/audio/init",
        response_model=InitChunkedUploadResponse,
        status_code=201,
    )
    async def init_chunked_upload(
        req: InitChunkedUploadRequest,
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> InitChunkedUploadResponse:
        """Initialize a chunked upload session."""
        user_id = _enforce_user_id(auth_user_id, req.user_id)
        await _enforce_valid_session(auth_user_id)
        
        # 先清理过期会话，再检查并发上限
        reaped = _reap_expired_uploads()
        if reaped:
            logger.info("Reaped %d expired upload sessions before init", reaped)
        
        if len(active_uploads) >= MAX_CONCURRENT_UPLOADS:
            raise HTTPException(
                status_code=503,
                detail=f"Too many concurrent uploads ({MAX_CONCURRENT_UPLOADS}). Try again later.",
                headers={"Retry-After": "30"},
            )
        
        # Validate base_name format
        if not AUDIO_BASENAME_PATTERN.match(req.base_name):
            raise HTTPException(
                status_code=422,
                detail=f"Invalid base_name format: {req.base_name}",
            )
        
        # Validate total_size against MAX_AUDIO_SIZE
        if req.total_size <= 0:
            raise HTTPException(
                status_code=422,
                detail=f"Invalid total_size: {req.total_size} (must be > 0)",
            )
        if req.total_size > MAX_AUDIO_SIZE:
            raise HTTPException(
                status_code=422,
                detail=f"File too large: {req.total_size} bytes exceeds {MAX_AUDIO_SIZE} byte limit",
            )
        
        # Generate upload_id
        upload_id = str(uuid.uuid4())
        
        # Chunk size: 512KB (balance between progress granularity and overhead)
        chunk_size = 512 * 1024
        
        # Store upload metadata
        active_uploads[upload_id] = {
            "user_id": user_id,
            "base_name": req.base_name,
            "segment_index": req.segment_index,
            "recorded_at": req.recorded_at,
            "duration_ms": req.duration_ms,
            "source": req.source,
            "total_size": req.total_size,
            "file_crc32": req.file_crc32,
            "chunk_size": chunk_size,
            "chunks": {},  # chunk_index -> {"crc32": str, "size": int}
            "temp_dir": None,  # Will be created on first chunk
            "created_at_mono": time.monotonic(),  # TTL 回收用
        }
        
        logger.info(
            f"Chunked upload initialized: {upload_id} "
            f"(base_name={req.base_name}, segment={req.segment_index}, size={req.total_size})"
        )
        
        return InitChunkedUploadResponse(
            upload_id=upload_id,
            chunk_size=chunk_size,
            message="Chunked upload session initialized",
        )
    
    @app.put(
        "/ingest/audio/chunk",
        response_model=UploadChunkResponse,
    )
    async def upload_chunk(
        upload_id: str = Form(...),
        chunk_index: int = Form(...),
        chunk_crc32: str = Form(...),
        chunk: UploadFile = File(...),
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> UploadChunkResponse:
        """Upload a single chunk."""
        await _enforce_valid_session(auth_user_id)
        
        # 顺便清理过期会话
        _reap_expired_uploads()
        
        # Verify upload session exists
        if upload_id not in active_uploads:
            raise HTTPException(
                status_code=404,
                detail=f"Upload session {upload_id} not found or expired",
            )
        
        upload_meta = active_uploads[upload_id]
        
        # Verify authenticated user matches upload owner
        auth_user = _extract_auth_user_id(auth_user_id)
        if auth_user is not None and upload_meta["user_id"] != auth_user:
            raise HTTPException(status_code=403, detail="Unauthorized")
        
        # Create temp directory on first chunk
        if upload_meta["temp_dir"] is None:
            if not isinstance(backend, LocalStorageBackend):
                raise HTTPException(
                    status_code=500,
                    detail="Chunked upload requires LocalStorageBackend",
                )
            temp_dir = Path(tempfile.mkdtemp(prefix=f"upload_{upload_id}_"))
            upload_meta["temp_dir"] = temp_dir
        else:
            temp_dir = upload_meta["temp_dir"]
        
        # 流式读取 chunk，边读边限流，防止单请求超大 chunk 占满内存
        # 硬上限 = max(声明的 chunk_size, MAX_CHUNK_SIZE)，留 1KB 容差
        declared_chunk_size = upload_meta["chunk_size"]
        per_chunk_limit = max(declared_chunk_size, MAX_CHUNK_SIZE) + 1024
        
        chunk_data = bytearray()
        read_buf_size = 64 * 1024  # 64KB per read
        while True:
            buf = await chunk.read(read_buf_size)
            if not buf:
                break
            chunk_data.extend(buf)
            if len(chunk_data) > per_chunk_limit:
                raise HTTPException(
                    status_code=413,
                    detail=f"Chunk too large: exceeds {per_chunk_limit} bytes limit",
                )
        chunk_data = bytes(chunk_data)
        chunk_size = len(chunk_data)
        
        # Verify cumulative size doesn't exceed declared total_size
        # Exclude current chunk_index from sum to handle retries correctly
        cumulative_size = sum(
            c["size"] for idx, c in upload_meta["chunks"].items() if idx != chunk_index
        ) + chunk_size
        if cumulative_size > upload_meta["total_size"]:
            raise HTTPException(
                status_code=422,
                detail=f"Cumulative chunk size {cumulative_size} exceeds declared total_size {upload_meta['total_size']}",
            )
        
        # Verify CRC32C
        computed_crc32 = format(_crc32c.crc32c(chunk_data) & 0xFFFFFFFF, '08x')
        if computed_crc32 != chunk_crc32.lower():
            raise HTTPException(
                status_code=422,
                detail=f"Chunk CRC32 mismatch: expected {chunk_crc32}, got {computed_crc32}",
            )
        
        # Write chunk to temp file
        chunk_path = temp_dir / f"chunk_{chunk_index:04d}"
        chunk_path.write_bytes(chunk_data)
        
        # Record chunk metadata
        upload_meta["chunks"][chunk_index] = {
            "crc32": chunk_crc32,
            "size": chunk_size,
        }
        
        logger.info(
            f"Chunk uploaded: {upload_id} chunk {chunk_index} "
            f"({chunk_size} bytes, crc32={chunk_crc32})"
        )
        
        return UploadChunkResponse(
            upload_id=upload_id,
            chunk_index=chunk_index,
            status="uploaded",
            message=f"Chunk {chunk_index} uploaded",
        )
    
    @app.post(
        "/ingest/audio/complete",
        response_model=CompleteChunkedUploadResponse,
        status_code=201,
    )
    async def complete_chunked_upload(
        req: CompleteChunkedUploadRequest,
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> CompleteChunkedUploadResponse:
        """Finalize chunked upload: reassemble chunks and verify integrity."""
        await _enforce_valid_session(auth_user_id)
        
        # Verify upload session exists
        if req.upload_id not in active_uploads:
            raise HTTPException(
                status_code=404,
                detail=f"Upload session {req.upload_id} not found",
            )
        
        upload_meta = active_uploads[req.upload_id]
        
        # Verify authenticated user matches upload owner
        auth_user = _extract_auth_user_id(auth_user_id)
        if auth_user is not None and upload_meta["user_id"] != auth_user:
            raise HTTPException(status_code=403, detail="Unauthorized")
        
        user_id = upload_meta["user_id"]
        base_name = upload_meta["base_name"]
        segment_index = upload_meta["segment_index"]
        temp_dir = upload_meta["temp_dir"]
        
        if temp_dir is None:
            raise HTTPException(
                status_code=400,
                detail="No chunks uploaded",
            )
        
        # Reassemble chunks
        try:
            # Ensure user space and month directory exist
            init_user_space(backend, user_id)
            month_dir = audio_dir_path(user_id, base_name)
            backend.makedirs(month_dir)
            
            # Build target path
            audio_path = audio_file_path(user_id, base_name, segment_index)
            resolved_path = backend.resolve_path(audio_path)
            resolved_path.parent.mkdir(parents=True, exist_ok=True)
            
            # Reassemble chunks in order
            chunk_indices = sorted(upload_meta["chunks"].keys())
            total_size = 0
            file_crc32_calc = 0
            
            with open(resolved_path, 'wb') as out_file:
                for chunk_idx in chunk_indices:
                    chunk_path = temp_dir / f"chunk_{chunk_idx:04d}"
                    if not chunk_path.exists():
                        raise HTTPException(
                            status_code=400,
                            detail=f"Missing chunk {chunk_idx}",
                        )
                    chunk_data = chunk_path.read_bytes()
                    out_file.write(chunk_data)
                    total_size += len(chunk_data)
                    file_crc32_calc = _crc32c.crc32c(chunk_data, file_crc32_calc)
            
            # Verify file CRC32C
            file_crc32_hex = format(file_crc32_calc & 0xFFFFFFFF, '08x')
            if file_crc32_hex != req.file_crc32.lower():
                resolved_path.unlink(missing_ok=True)
                raise HTTPException(
                    status_code=422,
                    detail=f"File CRC32 mismatch: expected {req.file_crc32}, got {file_crc32_hex}",
                )
            
            # Verify total size
            if total_size != upload_meta["total_size"]:
                resolved_path.unlink(missing_ok=True)
                raise HTTPException(
                    status_code=422,
                    detail=f"File size mismatch: expected {upload_meta['total_size']}, got {total_size}",
                )
            
            logger.info(
                f"Chunked upload completed: {audio_path} "
                f"({total_size} bytes, {len(chunk_indices)} chunks, crc32={file_crc32_hex})"
            )
            
            # Update audio metadata
            from hemory_vault.core_data.filesystem import update_audio_metadata_locked
            
            canonical_file_name = audio_file_path(user_id, base_name, segment_index).rsplit("/", 1)[-1]
            
            def _update_metadata(existing_meta: dict | None) -> dict:
                new_segment = {
                    "segmentIndex": segment_index,
                    "fileName": canonical_file_name,
                    "createdAt": upload_meta["recorded_at"],
                    "duration": upload_meta["duration_ms"] // 1000 if upload_meta["duration_ms"] > 0 else None,
                    "fileSize": total_size,
                    "status": "completed",
                }
                
                if existing_meta is None:
                    return {
                        "schemaVersion": 1,
                        "sessionId": base_name,
                        "sessionStartTime": upload_meta["recorded_at"],
                        "segments": [new_segment],
                    }
                
                segments = existing_meta.get("segments", [])
                existing_idx = next(
                    (i for i, s in enumerate(segments) if s.get("segmentIndex") == segment_index),
                    None,
                )
                if existing_idx is not None:
                    segments[existing_idx] = new_segment
                else:
                    segments.append(new_segment)
                existing_meta["segments"] = segments
                return existing_meta
            
            update_audio_metadata_locked(backend, user_id, base_name, _update_metadata)
            
            return CompleteChunkedUploadResponse(
                base_name=base_name,
                segment_index=segment_index,
                path=audio_path,
                status="completed",
                message=f"Chunked upload completed ({len(chunk_indices)} chunks)",
            )
        
        finally:
            # Cleanup temp directory and upload session
            if temp_dir and temp_dir.exists():
                import shutil
                shutil.rmtree(temp_dir, ignore_errors=True)
            del active_uploads[req.upload_id]

    # --- GET /ingest/audio/segments ---

    @app.get(
        "/ingest/audio/segments",
        response_model=ListAudioSegmentsResponse,
    )
    async def list_audio_segments(
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> ListAudioSegmentsResponse:
        """List all uploaded audio segments for the authenticated user.

        Scans {user_id}/audio/ with backward-compatible layout support:
          - New: {YYYY}/{MMDD}/*.aac
          - Old: {YYYYMM}/*.aac
        Returns file names + sizes. Used by Watch App to sync upload status.
        """
        user_id = _extract_auth_user_id(auth_user_id)
        if user_id is None:
            raise HTTPException(status_code=401, detail="Authentication required")

        segments: list[AudioSegmentInfo] = []

        # Scan all month directories under {user_id}/audio/
        audio_base = f"{user_id}/audio"
        if not backend.exists(audio_base):
            return ListAudioSegmentsResponse(segments=[], total=0)

        if not isinstance(backend, LocalStorageBackend):
            raise HTTPException(
                status_code=500,
                detail="List segments requires LocalStorageBackend",
            )

        audio_root = backend.resolve_path(audio_base)
        if not audio_root.exists():
            return ListAudioSegmentsResponse(segments=[], total=0)

        def _collect_audio_files(directory: Path) -> None:
            """Scan a leaf directory for audio segment files."""
            for f in sorted(directory.iterdir()):
                if not f.is_file() or f.suffix not in (".aac", ".m4a"):
                    continue
                seg_match = re.match(r"^(\d{8}_\d{6})(?:_(\d{2}))?$", f.stem)
                if not seg_match:
                    continue
                segments.append(AudioSegmentInfo(
                    base_name=seg_match.group(1),
                    segment_index=int(seg_match.group(2)) if seg_match.group(2) else 0,
                    file_name=f.name,
                    file_size=f.stat().st_size,
                ))

        # Compatible with both directory layouts:
        #   New: audio/{YYYY}/{MMDD}/*.aac   (4-digit year → 4-digit date)
        #   Old: audio/{YYYYMM}/*.aac        (6-digit year-month, flat)
        for sub in sorted(audio_root.iterdir()):
            if not sub.is_dir():
                continue
            name = sub.name
            if re.fullmatch(r"\d{4}", name):
                # New layout: year directory, descend into date subdirs
                for date_dir in sorted(sub.iterdir()):
                    if date_dir.is_dir():
                        _collect_audio_files(date_dir)
            elif re.fullmatch(r"\d{6}", name):
                # Old layout: YYYYMM directory, files are directly inside
                _collect_audio_files(sub)

        return ListAudioSegmentsResponse(segments=segments, total=len(segments))

    # --- GET /ingest/status/{conv_id} ---

    @app.get(
        "/ingest/status/{conv_id}",
        response_model=IngestStatusResponse,
    )
    async def get_ingest_status(
        conv_id: str,
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> IngestStatusResponse:
        """Query post-processing chain status for a conversation."""
        # Find user_id that owns this conversation
        user_id = _find_user_for_conv(config.vault_data_path, conv_id)
        if not user_id:
            raise HTTPException(status_code=404, detail=f"Conversation {conv_id} not found")
        
        # If JWT auth is active, verify the authenticated user owns this conversation
        auth_user = _extract_auth_user_id(auth_user_id)
        if auth_user is not None and user_id != auth_user:
            raise HTTPException(
                status_code=403,
                detail="You do not have access to this conversation",
            )
        
        steps = processing_chain.get_status(user_id, conv_id)
        if steps is None:
            raise HTTPException(status_code=404, detail=f"No processing status for {conv_id}")

        return IngestStatusResponse(
            conv_id=conv_id,
            overall_status=processing_chain.get_overall_status(user_id, conv_id),
            steps=steps,
        )

    # --- POST /ingest/retry/{conv_id}/{step} ---

    @app.post(
        "/ingest/retry/{conv_id}/{step}",
    )
    async def retry_step(
        conv_id: str,
        step: str,
        background_tasks: BackgroundTasks,
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> dict[str, str]:
        """Retry a specific post-processing step."""
        # Session validation for write operations
        await _enforce_valid_session(auth_user_id)
        
        # Find user_id by scanning vault data path for this conv_id
        user_id = _find_user_for_conv(config.vault_data_path, conv_id)
        if not user_id:
            raise HTTPException(status_code=404, detail=f"Cannot find user for {conv_id}")

        # If JWT auth is active, verify the authenticated user owns this conversation
        auth_user = _extract_auth_user_id(auth_user_id)
        if auth_user is not None and user_id != auth_user:
            raise HTTPException(
                status_code=403,
                detail="You do not have access to this conversation",
            )

        steps = processing_chain.get_status(user_id, conv_id)
        if steps is None:
            raise HTTPException(status_code=404, detail=f"No processing status for {conv_id}")

        try:
            background_tasks.add_task(processing_chain.run_step, user_id, conv_id, step)
        except ValueError as e:
            raise HTTPException(status_code=400, detail=str(e))

        return {"message": f"Retry triggered for {conv_id}/{step}"}

    # --- POST /ingest/agent-result ---

    @app.post(
        "/ingest/agent-result",
        response_model=AgentResultResponse,
    )
    async def ingest_agent_result(
        req: AgentResultRequest,
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> AgentResultResponse:
        """Receive and store an agent result file."""
        from hemory_vault.core_data.filesystem import conv_dir_path, write_agent_result

        user_id = _enforce_user_id(auth_user_id, req.user_id)

        # Session validation for write operations
        await _enforce_valid_session(auth_user_id)

        # Verify conversation exists
        base_path = conv_dir_path(user_id, req.conv_id)
        if not backend.exists(base_path):
            raise HTTPException(
                status_code=404,
                detail=f"Conversation {req.conv_id} not found",
            )

        path = write_agent_result(
            backend, user_id, req.conv_id,
            req.agent_name, req.content, req.file_ext,
        )

        return AgentResultResponse(
            path=path,
            message=f"Agent result written for {req.agent_name}",
        )

    # --- GET /health ---

    @app.get("/health", response_model=HealthResponse)
    async def health_check() -> HealthResponse:
        """Health check endpoint."""
        # Check storage writable
        storage_writable = True
        try:
            test_path = ".health_check"
            backend.write_text(test_path, "ok")
            backend.delete(test_path)
        except Exception:
            storage_writable = False

        # Count conversations (best effort)
        conv_count = None
        try:
            # Scan all user dirs for index.db
            total = 0
            root = config.vault_data_path
            if root.exists():
                for user_dir in root.iterdir():
                    if not user_dir.is_dir() or user_dir.name.startswith("."):
                        continue
                    db_path = get_db_path(config.vault_data_path, user_dir.name)
                    if db_path.exists():
                        conn = connect(db_path)
                        row = conn.execute("SELECT COUNT(*) as c FROM conversations").fetchone()
                        total += row["c"]
                        conn.close()
            conv_count = total
        except Exception:
            pass

        status = "healthy" if storage_writable else "degraded"

        return HealthResponse(
            status=status,
            storage_writable=storage_writable,
            voiceprint_model_loaded=voiceprint_mgr.model_loaded,
            conversation_count=conv_count,
            version=__version__,
        )

    return app


# --- Helpers ---


def _find_user_for_conv(vault_data_path: Path, conv_id: str) -> str | None:
    """Find the user_id that owns a conversation.

    Scans all user index.db files to find the conversation.

    Args:
        vault_data_path: Vault root directory.
        conv_id: Conversation ID.

    Returns:
        user_id or None.
    """
    if not vault_data_path.exists():
        return None

    for user_dir in vault_data_path.iterdir():
        if not user_dir.is_dir() or user_dir.name.startswith("."):
            continue
        db_path = get_db_path(vault_data_path, user_dir.name)
        if not db_path.exists():
            continue
        conn = connect(db_path)
        row = conn.execute(
            "SELECT id FROM conversations WHERE id = ?", (conv_id,)
        ).fetchone()
        conn.close()
        if row:
            return user_dir.name

    return None
