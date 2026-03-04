"""Vault FastAPI application.

Provides the ingest API endpoints and health check.
Referenced by cli.py as "hemory_vault.api.app:create_app".
"""

from __future__ import annotations

import asyncio
import json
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

from fastapi import BackgroundTasks, Depends, FastAPI, File, Form, HTTPException, Request, Response, UploadFile
from fastapi.responses import FileResponse

from hemory_vault import __version__
from hemory_vault.ingest.auth import create_auth_dependency, create_dual_auth_dependency
from hemory_vault.ingest.chain import ProcessingChain
from hemory_vault.shared.auth_middleware import verify_jwt_token, AuthInfo
from hemory_vault.shared.jwt_verifier import init_jwt_verifier, init_jwt_verifier_local
from hemory_vault.shared.registration import VaultRegistrar, collect_endpoints
from hemory_vault.shared.session_validator import validate_session, SessionStatus
from hemory_vault.shared.vault_identity import get_or_create_vault_id
from hemory_vault.ingest.models import (
    AgentResultRequest,
    AgentResultResponse,
    AudioSegmentInfo,
    ClaimTaskRequest,
    ClaimTaskResponse,
    CompleteChunkedUploadRequest,
    CompleteChunkedUploadResponse,
    CompleteTaskRequest,
    CompleteTaskResponse,
    FailTaskRequest,
    FailTaskResponse,
    HeartbeatRequest,
    HeartbeatResponse,
    HealthResponse,
    IngestAudioResponse,
    IngestStatusResponse,
    IngestTranscriptionRequest,
    IngestTranscriptionResponse,
    InitChunkedUploadRequest,
    InitChunkedUploadResponse,
    ListAudioSegmentsResponse,
    ListTasksResponse,
    TaskInfo,
    TaskProcessingInfo,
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
    audio_metadata_path,
    conv_dir_path,
    create_conversation_dir,
    init_user_space,
    parse_speakers_from_srt,
    read_audio_metadata,
    resolve_audio_file_path,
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

    # In-memory worker heartbeat tracker (worker_id → last_seen ISO timestamp)
    _worker_heartbeats: dict[str, str] = {}

    # Initialize domain services
    voiceprint_mgr = VoiceprintManager(backend, config)
    summarize_engine = SummarizeEngine(backend, config)
    processing_chain = ProcessingChain(config, voiceprint_mgr, summarize_engine)

    # --- Task Scheduler ---
    from hemory_vault.scheduler.db import init_task_db
    from hemory_vault.scheduler.worker_pool import WorkerPool
    from hemory_vault.scheduler.scheduler import TaskScheduler
    from hemory_vault.scheduler.api import create_scheduler_router

    task_db_path = config.task_db_path or (config.vault_data_path / ".tasks.db")
    task_conn = init_task_db(task_db_path)
    worker_pool = WorkerPool(
        task_conn,
        heartbeat_timeout_s=config.worker_heartbeat_timeout_s,
    )
    task_scheduler = TaskScheduler(task_conn, worker_pool, config)

    # --- Orchestrator (Job/Step DAG) ---
    from hemory_vault.orchestrator.db import init_jobs_db
    from hemory_vault.orchestrator.engine import OrchestratorEngine
    from hemory_vault.orchestrator.scheduler import OrchestratorWorkerPool, StepScheduler
    from hemory_vault.orchestrator.circuit_breaker import CircuitBreakerRegistry
    from hemory_vault.orchestrator.api import create_orchestrator_router

    jobs_db_path = config.jobs_db_path or (config.vault_data_path / ".jobs.db")
    jobs_conn = init_jobs_db(jobs_db_path)
    orch_engine = OrchestratorEngine(jobs_conn)
    orch_pool = OrchestratorWorkerPool(
        jobs_conn,
        heartbeat_timeout_s=config.worker_heartbeat_timeout_s,
    )
    breakers = CircuitBreakerRegistry()
    breakers.register(
        "azure_asr",
        max_concurrent=config.azure_asr_max_concurrent,
        failure_threshold=config.azure_asr_circuit_breaker_threshold,
        cooldown_s=config.azure_asr_circuit_breaker_cooldown_s,
    )
    breakers.register(
        "asr_service",
        max_concurrent=config.asr_service_max_concurrent,
        failure_threshold=config.asr_service_circuit_breaker_threshold,
        cooldown_s=config.asr_service_circuit_breaker_cooldown_s,
    )
    breakers.register(
        "openrouter_llm",
        max_concurrent=config.llm_max_concurrent,
        failure_threshold=config.llm_circuit_breaker_threshold,
        cooldown_s=config.llm_circuit_breaker_cooldown_s,
    )
    breakers.register(
        "hemory_llm",
        max_concurrent=config.llm_max_concurrent,
        failure_threshold=config.llm_circuit_breaker_threshold,
        cooldown_s=config.llm_circuit_breaker_cooldown_s,
    )
    breakers.register(
        "hemory_image",
        max_concurrent=config.llm_max_concurrent,
        failure_threshold=config.llm_circuit_breaker_threshold,
        cooldown_s=config.llm_circuit_breaker_cooldown_s,
    )
    step_scheduler = StepScheduler(jobs_conn, orch_engine, orch_pool, breakers, config)

    # Auth dependency: dual (JWT + shared-secret) or legacy shared secret only
    if config.auth_mode == "selfhost":
        # Selfhost: Vault 自签 JWT，从本地密钥初始化 verifier
        from hemory_vault.auth.keypair import ensure_keypair
        from hemory_vault.auth.admin_store import AdminStore
        from hemory_vault.auth.token_service import TokenService
        from hemory_vault.auth.api import create_selfhost_auth_router, create_setup_guard_middleware

        keys_dir = config.vault_data_path / ".keys"
        private_key, public_key, kid = ensure_keypair(keys_dir)
        init_jwt_verifier_local(public_key, kid)

        admin_store = AdminStore(config.vault_data_path)
        token_service = TokenService(private_key, kid, config.vault_data_path)
        selfhost_auth_router = create_selfhost_auth_router(admin_store, token_service, public_key, kid)

        auth = create_dual_auth_dependency(config.ingest_secret)
    elif config.jwt_auth_enabled:
        admin_store = None
        init_jwt_verifier(config.router_jwks_url)
        auth = create_dual_auth_dependency(config.ingest_secret)
    else:
        admin_store = None
        auth = create_auth_dependency(config.ingest_secret, allow_anonymous=True)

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

        # --- pi-bridge LLM service ---
        pi_bridge_process = None
        vault_executor = None
        if config.pi_bridge_url:
            from hemory_vault.llm.process import PiBridgeProcess
            pi_bridge_process = PiBridgeProcess(
                pi_bridge_url=config.pi_bridge_url,
                config_dir=config.vault_data_path / ".pi-bridge",
            )
            try:
                await asyncio.wait_for(pi_bridge_process.ensure_running(), timeout=15.0)
                # Attach vault-side step executor to orchestrator engine
                from hemory_vault.orchestrator.vault_executor import VaultStepExecutor
                vault_executor = VaultStepExecutor(
                    conn=jobs_conn,
                    engine=orch_engine,
                    breakers=breakers,
                    pi_bridge_url=config.pi_bridge_url,
                )
                orch_engine.set_vault_executor(vault_executor)
                logger.info("Vault-side LLM step executor enabled")
            except Exception as exc:
                logger.error("pi-bridge startup failed: %s (continuing without LLM)", exc)
                pi_bridge_process = None
        else:
            logger.info("pi-bridge disabled (pi_bridge_url is empty)")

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

        # --- Task Scheduler bootstrap & background tasks ---
        try:
            imported = await task_scheduler.bootstrap(config.vault_data_path)
            if imported:
                logger.info(f"Scheduler bootstrap: imported {imported} pending tasks")
        except Exception as exc:
            logger.error("Scheduler bootstrap failed: %s", exc)

        await worker_pool.start_sync()
        await task_scheduler.start_cleanup(interval_s=60.0)

        # --- Orchestrator background tasks ---
        await step_scheduler.start_cleanup(interval_s=60.0)

        # --- Background task cleanup ---
        cleanup_task = None
        cleanup_running = True

        async def cleanup_stale_tasks():
            """Periodically reset tasks with expired heartbeats (30min timeout)."""
            # Run once immediately at startup
            try:
                logger.info("Running startup stale task cleanup...")
                reset_count = await asyncio.to_thread(
                    _reset_stale_tasks, backend, config.vault_data_path
                )
                if reset_count > 0:
                    logger.warning(f"Startup: reset {reset_count} stale tasks to pending")
            except Exception as e:
                logger.error(f"Startup stale task cleanup failed: {e}")

            while cleanup_running:
                try:
                    await asyncio.sleep(300)  # Run every 5 minutes
                    if not cleanup_running:
                        break
                    
                    logger.info("Running stale task cleanup...")
                    reset_count = await asyncio.to_thread(
                        _reset_stale_tasks, backend, config.vault_data_path
                    )
                    if reset_count > 0:
                        logger.warning(f"Reset {reset_count} stale tasks to pending")
                except Exception as e:
                    logger.error(f"Stale task cleanup failed: {e}")

        cleanup_task = asyncio.create_task(cleanup_stale_tasks())

        yield

        # Shutdown
        cleanup_running = False
        if cleanup_task:
            cleanup_task.cancel()
            try:
                await cleanup_task
            except asyncio.CancelledError:
                pass
        await task_scheduler.stop_cleanup()
        await step_scheduler.stop_cleanup()
        await worker_pool.stop_sync()
        if registrar is not None:
            await registrar.stop()
        if vault_executor is not None:
            await vault_executor.stop()
        if pi_bridge_process is not None:
            await pi_bridge_process.stop()
        voiceprint_mgr.unload_model()
        logger.info("Hemory Vault stopped")

    app = FastAPI(
        title="Hemory Vault",
        description="User core data management service",
        version=__version__,
        lifespan=lifespan,
    )

    # --- Mount scheduler router ---
    scheduler_router = create_scheduler_router(task_scheduler, worker_pool, config)
    app.include_router(scheduler_router)

    # --- Mount selfhost auth router ---
    if config.auth_mode == "selfhost":
        app.include_router(selfhost_auth_router)
        app.middleware("http")(create_setup_guard_middleware(admin_store))

    # --- Mount orchestrator router ---
    orch_router = create_orchestrator_router(step_scheduler, orch_engine, orch_pool, config)
    app.include_router(orch_router)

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
        from hemory_vault.core_data.filesystem import update_audio_metadata_locked_async
        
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
                # New metadata: start as uploading, wait for finalize to set pending
                meta = {
                    "schemaVersion": 1,
                    "sessionId": base_name,
                    "sessionStartTime": recorded_at,
                    "segments": [new_segment],
                    "processing": {
                        "status": "uploading",
                        "worker_id": None,
                        "claimed_at": None,
                        "last_heartbeat": None,
                        "completed_at": None,
                        "error": None,
                    },
                }
                return meta
            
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
            
            # Backward compatibility: old metadata without processing field
            if "processing" not in existing_meta:
                all_completed = all(s.get("status") == "completed" for s in segments)
                if all_completed:
                    existing_meta["processing"] = {
                        "status": "pending",
                        "worker_id": None,
                        "claimed_at": None,
                        "last_heartbeat": None,
                        "completed_at": None,
                        "error": None,
                    }
            
            return existing_meta
        
        await update_audio_metadata_locked_async(backend, user_id, base_name, _update_metadata)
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
            from hemory_vault.core_data.filesystem import update_audio_metadata_locked_async
            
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
                    # New metadata: start as uploading, wait for finalize to set pending
                    meta = {
                        "schemaVersion": 1,
                        "sessionId": base_name,
                        "sessionStartTime": upload_meta["recorded_at"],
                        "segments": [new_segment],
                        "processing": {
                            "status": "uploading",
                            "worker_id": None,
                            "claimed_at": None,
                            "last_heartbeat": None,
                            "completed_at": None,
                            "error": None,
                        },
                    }
                    return meta
                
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
                
                # Backward compatibility: old metadata without processing field
                if "processing" not in existing_meta:
                    all_completed = all(s.get("status") == "completed" for s in segments)
                    if all_completed:
                        existing_meta["processing"] = {
                            "status": "pending",
                            "worker_id": None,
                            "claimed_at": None,
                            "last_heartbeat": None,
                            "completed_at": None,
                            "error": None,
                        }
                
                return existing_meta
            
            await update_audio_metadata_locked_async(backend, user_id, base_name, _update_metadata)
            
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

    # --- POST /ingest/audio/{user_id}/{base_name}/finalize ---

    @app.post(
        "/ingest/audio/{user_id}/{base_name}/finalize",
    )
    async def finalize_audio_upload(
        user_id: str,
        base_name: str,
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> dict[str, str]:
        """Mark audio upload as complete and ready for processing.
        
        Sets processing.status=pending so workers can claim the task.
        Should be called after all segments are uploaded.
        """
        user_id = _enforce_user_id(auth_user_id, user_id)
        
        # Session validation for write operations
        await _enforce_valid_session(auth_user_id)
        
        # Validate base_name format
        if not AUDIO_BASENAME_PATTERN.match(base_name):
            raise HTTPException(
                status_code=422,
                detail=f"Invalid base_name format: {base_name}",
            )
        
        from hemory_vault.core_data.filesystem import update_audio_metadata_locked_async
        
        def _finalize_updater(existing_meta: dict | None) -> dict:
            if existing_meta is None:
                raise HTTPException(
                    status_code=404,
                    detail=f"Audio metadata not found for {base_name}",
                )
            
            # Check if already has processing field
            if "processing" in existing_meta:
                current_status = existing_meta["processing"].get("status")
                if current_status == "uploading":
                    # Validate all segments are completed before transitioning to pending
                    segments = existing_meta.get("segments", [])
                    if not segments:
                        raise HTTPException(
                            status_code=400,
                            detail="Cannot finalize: no segments uploaded"
                        )
                    
                    incomplete_segments = [
                        s for s in segments 
                        if s.get("status") != "completed"
                    ]
                    if incomplete_segments:
                        raise HTTPException(
                            status_code=400,
                            detail=f"Cannot finalize: {len(incomplete_segments)} segment(s) not completed"
                        )
                    
                    # All segments completed, transition to pending
                    existing_meta["processing"]["status"] = "pending"
                    return existing_meta
                elif current_status == "pending":
                    # Already finalized, idempotent
                    return existing_meta
                elif current_status in ("preprocessed", "completed", "failed"):
                    # Check if new segments arrived after last processing
                    segments = existing_meta.get("segments", [])
                    prev_count = existing_meta["processing"].get(
                        "processed_segment_count", len(segments)
                    )
                    completed_segments = [
                        s for s in segments if s.get("status") == "completed"
                    ]
                    if len(completed_segments) > prev_count:
                        # New segments arrived, re-trigger processing
                        existing_meta["processing"]["status"] = "pending"
                        existing_meta["processing"]["worker_id"] = None
                        existing_meta["processing"]["claimed_at"] = None
                        existing_meta["processing"]["last_heartbeat"] = None
                        existing_meta["processing"]["completed_at"] = None
                        existing_meta["processing"]["error"] = None
                        return existing_meta
                    raise HTTPException(
                        status_code=409,
                        detail=f"Task already finalized with status: {current_status}",
                    )
                elif current_status == "processing":
                    raise HTTPException(
                        status_code=409,
                        detail="Task is already being processed",
                    )
            
            # Old metadata without processing field: initialize as pending
            existing_meta["processing"] = {
                "status": "pending",
                "worker_id": None,
                "claimed_at": None,
                "last_heartbeat": None,
                "completed_at": None,
                "error": None,
            }
            return existing_meta
        
        try:
            await update_audio_metadata_locked_async(backend, user_id, base_name, _finalize_updater)
        except HTTPException:
            raise
        except Exception as e:
            logger.error(f"Finalize failed for {user_id}/{base_name}: {e}")
            raise HTTPException(status_code=500, detail="Finalize failed")
        
        # Generate base timeline (non-blocking, failure doesn't affect finalize)
        try:
            from hemory_vault.timeline.generator import (
                generate_base_timeline_segment,
                upsert_timeline_segment,
            )
            segment = generate_base_timeline_segment(backend, user_id, base_name)
            if segment:
                # Archive by local date from base_name (user's local calendar date)
                date_str = f"{base_name[:4]}-{base_name[4:6]}-{base_name[6:8]}"
                upsert_timeline_segment(backend, user_id, date_str, segment)
                logger.info(f"Base timeline generated for {user_id}/{base_name}")
        except Exception as e:
            logger.warning(f"Timeline generation failed for {user_id}/{base_name}: {e}")

        # Submit task via configured pipeline (mutually exclusive)
        if config.task_pipeline == "scheduler":
            try:
                from hemory_vault.scheduler.models import TaskSubmitRequest as SchedTaskReq
                await task_scheduler.submit_task(
                    SchedTaskReq(
                        type="transcription",
                        params={"base_name": base_name, "user_id": user_id},
                        priority="normal",
                    ),
                    user_id,
                )
                logger.info(f"Transcription task submitted for {user_id}/{base_name}")
            except Exception as e:
                logger.warning(f"Scheduler submit failed for {user_id}/{base_name}: {e}")
        else:
            try:
                from hemory_vault.orchestrator.storage import build_fs_uri
                try:
                    audio_path = resolve_audio_file_path(backend, user_id, base_name, 0)
                except FileNotFoundError:
                    audio_path = audio_file_path(user_id, base_name, 0)
                resolved = backend.resolve_path(audio_path) if isinstance(backend, LocalStorageBackend) else None
                if resolved and resolved.exists():
                    audio_uri = build_fs_uri(resolved)
                    job = orch_engine.create_job_dag(
                        "audio_processing",
                        user_id,
                        {"base_name": base_name, "audio_uri": audio_uri},
                    )
                    logger.info(f"Orchestrator job {job.job_id} created for {user_id}/{base_name}")
            except Exception as e:
                logger.warning(f"Orchestrator job creation failed for {user_id}/{base_name}: {e}")

        return {"message": f"Audio upload finalized for {base_name}"}

    # --- GET /ingest/tasks --- (DEPRECATED: use GET /api/tasks)

    @app.get(
        "/ingest/tasks",
        response_model=ListTasksResponse,
        deprecated=True,
    )
    async def list_tasks(
        response: Response,
        status: str = "pending",
        limit: int = 10,
        user_id: Optional[str] = None,
        worker_id: Optional[str] = None,
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> ListTasksResponse:
        """List pending audio processing tasks.

        DEPRECATED: Use GET /api/tasks instead.
        """
        response.headers["Deprecation"] = "true"
        response.headers["Link"] = '</api/tasks>; rel="successor-version"'

        # Track worker polling activity
        if worker_id:
            from datetime import datetime, timezone
            _worker_heartbeats[worker_id] = datetime.now(timezone.utc).isoformat()

        if not isinstance(backend, LocalStorageBackend):
            raise HTTPException(
                status_code=500,
                detail="List tasks requires LocalStorageBackend",
            )

        # Determine which users to scan
        auth_user = _extract_auth_user_id(auth_user_id)
        if auth_user is not None:
            # JWT auth: only allow querying own tasks
            if user_id is not None and user_id != auth_user:
                raise HTTPException(
                    status_code=403,
                    detail="Cannot query tasks for other users",
                )
            user_ids_to_scan = [auth_user]
        else:
            # Worker auth: allow querying all users or specific user_id
            if user_id is not None:
                user_ids_to_scan = [user_id]
            else:
                # Scan all users
                vault_root = config.vault_data_path
                if not vault_root.exists():
                    return ListTasksResponse(tasks=[], total=0)
                user_ids_to_scan = [
                    d.name for d in sorted(vault_root.iterdir())
                    if d.is_dir() and not d.name.startswith(".")
                ]

        tasks: list[TaskInfo] = []
        vault_root = config.vault_data_path

        if not vault_root.exists():
            return ListTasksResponse(tasks=[], total=0)

        # Scan specified user directories
        for user_id_scan in user_ids_to_scan:
            audio_base = f"{user_id_scan}/audio"
            if not backend.exists(audio_base):
                continue

            audio_root = backend.resolve_path(audio_base)
            if not audio_root.exists():
                continue

            # Scan year/date directories for metadata JSON files
            for year_dir in sorted(audio_root.iterdir()):
                if not year_dir.is_dir():
                    continue
                if re.fullmatch(r"\d{4}", year_dir.name):
                    # New layout: audio/{YYYY}/{MMDD}/
                    for date_dir in sorted(year_dir.iterdir()):
                        if not date_dir.is_dir():
                            continue
                        for json_file in date_dir.glob("*.json"):
                            _process_task_metadata(json_file, user_id_scan, status, tasks)
                elif re.fullmatch(r"\d{6}", year_dir.name):
                    # Old layout: audio/{YYYYMM}/
                    for json_file in year_dir.glob("*.json"):
                        _process_task_metadata(json_file, user_id_scan, status, tasks)

        # Sort by priority: payment tier (higher first), then upload time (earlier first)
        # TODO: Implement actual payment tier lookup from user_id
        def _get_priority_key(task: TaskInfo) -> tuple:
            # Default tier is 0 (free), paid users would have higher values
            # TODO: Replace with actual tier lookup: tier = get_user_payment_tier(task.user_id)
            tier = 0
            upload_time = task.session_start_time or ""
            return (-tier, upload_time)  # Negative tier for descending order
        
        tasks.sort(key=_get_priority_key)

        # Total matched before pagination
        total_matched = len(tasks)

        # Apply limit
        limited_tasks = tasks[:limit]

        return ListTasksResponse(tasks=limited_tasks, total=total_matched)

    def _process_task_metadata(
        json_file: Path,
        user_id: str,
        status_filter: str,
        tasks: list[TaskInfo],
    ) -> None:
        """Process a single audio metadata JSON file."""
        try:
            base_name = json_file.stem
            metadata = json.loads(json_file.read_text(encoding="utf-8"))

            # Extract processing info (backward compatibility: treat missing as pending)
            processing_data = metadata.get("processing")
            if processing_data is None:
                # Backward compatibility: old metadata without processing field
                # Check if all segments are completed, treat as pending
                segments = metadata.get("segments", [])
                all_completed = all(s.get("status") == "completed" for s in segments)
                if not all_completed:
                    # Segments still uploading, not ready
                    return
                # Treat as pending task
                processing_data = {
                    "status": "pending",
                    "worker_id": None,
                    "claimed_at": None,
                    "last_heartbeat": None,
                    "completed_at": None,
                    "error": None,
                }
            
            processing_status = processing_data.get("status", "pending")

            # Filter by status (with heartbeat timeout logic for pending)
            if status_filter == "pending":
                # Include actual pending tasks AND processing tasks with heartbeat timeout
                if processing_status == "pending":
                    pass  # Include
                elif processing_status == "processing":
                    # Check heartbeat timeout (20 minutes)
                    from datetime import datetime, timezone, timedelta
                    timeout_threshold = timedelta(minutes=20)
                    last_heartbeat = processing_data.get("last_heartbeat")
                    
                    is_timeout = False
                    if not last_heartbeat:
                        is_timeout = True
                    else:
                        try:
                            last_hb_time = datetime.fromisoformat(last_heartbeat.replace("Z", "+00:00"))
                            now = datetime.now(timezone.utc)
                            if now - last_hb_time > timeout_threshold:
                                is_timeout = True
                        except Exception:
                            is_timeout = True
                    
                    if not is_timeout:
                        return  # Skip: processing task with valid heartbeat
                else:
                    return  # Skip: completed/failed tasks
            else:
                # For other status filters, exact match only
                if processing_status != status_filter:
                    return

            # Calculate total duration
            segments = metadata.get("segments", [])
            total_duration_ms = sum(
                (s.get("duration") or 0) * 1000 for s in segments
            )

            # Build TaskInfo
            task_info = TaskInfo(
                task_id=f"{user_id}/{base_name}",
                user_id=user_id,
                base_name=base_name,
                session_start_time=metadata.get("sessionStartTime"),
                total_duration_ms=total_duration_ms,
                segment_count=len(segments),
                processing=TaskProcessingInfo(**processing_data),
            )
            tasks.append(task_info)
        except Exception as e:
            logger.warning(f"Failed to process task metadata {json_file}: {e}")

    # --- GET /ingest/audio/{user_id}/{base_name}/{segment_index}/download ---

    @app.get("/ingest/audio/{user_id}/{base_name}/{segment_index}/download")
    async def download_audio_segment(
        user_id: str,
        base_name: str,
        segment_index: int,
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> FileResponse:
        """Download an audio segment file for processing.
        
        Used by Worker to download audio files after claiming a task.
        JWT users can only download their own audio; shared-secret auth
        (Worker) can download any user's audio.
        """
        # Enforce user_id match for JWT auth (shared-secret bypasses)
        user_id = _enforce_user_id(auth_user_id, user_id)
        # Validate base_name format
        if not AUDIO_BASENAME_PATTERN.match(base_name):
            raise HTTPException(
                status_code=422,
                detail=f"Invalid base_name format: {base_name}",
            )
        
        # Build file path (check both .aac and .m4a)
        try:
            file_path = resolve_audio_file_path(backend, user_id, base_name, segment_index)
        except FileNotFoundError:
            raise HTTPException(
                status_code=404,
                detail=f"Audio file not found for {base_name} segment {segment_index}",
            )
        
        # Resolve to local filesystem path
        from hemory_vault.shared.storage.local import LocalStorageBackend
        if not isinstance(backend, LocalStorageBackend):
            raise HTTPException(
                status_code=501,
                detail="Download only supported for local storage backend",
            )
        
        local_path = backend.resolve_path(file_path)
        if not local_path.exists():
            raise HTTPException(
                status_code=404,
                detail=f"Audio file not found on disk: {local_path}",
            )
        
        # Determine media type from extension
        _media_types = {".aac": "audio/aac", ".m4a": "audio/mp4"}
        media_type = _media_types.get(local_path.suffix, "application/octet-stream")
        
        return FileResponse(
            path=str(local_path),
            media_type=media_type,
            filename=local_path.name,
        )

    # --- POST /ingest/audio/{user_id}/upload-srt ---

    @app.post(
        "/ingest/audio/{user_id}/upload-srt",
        status_code=201,
    )
    async def upload_srt(
        user_id: str,
        file: UploadFile = File(..., description="SRT file"),
        audio_dir: str = Form(..., description="Relative audio directory path"),
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> dict[str, str]:
        """Receive a preprocessed SRT file from Worker and store it.

        Writes the SRT file into the audio directory alongside the original
        audio segments so that downstream processing can find it.
        Empty SRT files are accepted (represents silence / no speech detected).
        """
        user_id = _enforce_user_id(auth_user_id, user_id)

        if not isinstance(backend, LocalStorageBackend):
            raise HTTPException(
                status_code=500,
                detail="SRT upload requires LocalStorageBackend",
            )

        # Sanitize filename: strip path separators to prevent traversal
        raw_filename = file.filename or "unknown.srt"
        filename = Path(raw_filename).name  # basename only, strips ../
        if not filename.endswith(".srt") or not filename:
            raise HTTPException(
                status_code=422,
                detail="File must have .srt extension",
            )

        # Resolve audio_dir and validate it stays inside the user's audio tree
        try:
            audio_root = backend.resolve_path(f"{user_id}/audio").resolve()
            resolved_dir = backend.resolve_path(audio_dir).resolve()
            resolved_dir.relative_to(audio_root)
        except (ValueError, OSError):
            raise HTTPException(
                status_code=403,
                detail="audio_dir escapes user audio directory",
            )

        if not resolved_dir.exists():
            raise HTTPException(
                status_code=404,
                detail=f"Audio directory not found: {audio_dir}",
            )

        if not resolved_dir.is_dir():
            raise HTTPException(
                status_code=422,
                detail="audio_dir is not a directory",
            )

        # Final target path — guaranteed inside resolved_dir (filename has no separators)
        target_path = resolved_dir / filename
        content = await file.read()
        # Empty content is valid (silence / no speech detected)
        target_path.write_bytes(content)
        logger.info(f"SRT stored: {audio_dir}/{filename} ({len(content)} bytes)")

        # Invalidate cached daily SRT and density so next request regenerates them.
        # audio_dir format: {user_id}/audio/{YYYY}/{MMDD}
        try:
            parts = audio_dir.strip("/").split("/")
            # parts = [user_id, "audio", YYYY, MMDD]
            if len(parts) >= 4 and parts[1] == "audio":
                yr, md = parts[2], parts[3]
                if len(yr) == 4 and len(md) == 4:
                    date_str = f"{yr}-{md[:2]}-{md[2:]}"
                    from hemory_vault.core_data.filesystem import write_timeline_locked

                    def _invalidate_srt_cache(existing: dict | None) -> dict:
                        if existing is None:
                            return {"date": date_str, "version": 0, "updated_at": None, "segments": []}
                        existing.pop("srt_generated_at", None)
                        existing.pop("density_generated_at", None)
                        return existing

                    write_timeline_locked(backend, user_id, date_str, _invalidate_srt_cache)
                    logger.info("Invalidated SRT/density cache for %s/%s", user_id, date_str)
        except Exception:
            logger.debug("Could not invalidate SRT cache for %s", audio_dir, exc_info=True)

        return {"path": f"{audio_dir}/{filename}", "status": "uploaded"}

    # --- GET /ingest/audio/{user_id}/{base_name}/srt/{filename} ---

    @app.get("/ingest/audio/{user_id}/{base_name}/srt/{filename}")
    async def download_srt(
        user_id: str,
        base_name: str,
        filename: str,
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> Response:
        """Download a per-segment or merged SRT file."""
        user_id = _enforce_user_id(auth_user_id, user_id)

        if not filename.endswith(".srt"):
            raise HTTPException(status_code=422, detail="Must be .srt file")

        from hemory_vault.shared.storage.local import LocalStorageBackend
        if not isinstance(backend, LocalStorageBackend):
            raise HTTPException(status_code=501, detail="Local storage required")

        # Resolve audio dir for this session
        audio_dir_rel = audio_dir_path(user_id, base_name)
        safe_name = Path(filename).name
        local_path = backend.resolve_path(f"{audio_dir_rel}/{safe_name}")

        if not local_path.exists():
            raise HTTPException(status_code=404, detail=f"SRT not found: {safe_name}")

        return Response(
            content=local_path.read_bytes(),
            media_type="text/plain; charset=utf-8",
            headers={"Content-Disposition": f'attachment; filename="{safe_name}"'},
        )

    # --- POST /ingest/audio/{user_id}/{base_name}/segment-status ---

    @app.post(
        "/ingest/audio/{user_id}/{base_name}/segment-status",
        status_code=200,
    )
    async def update_segment_preprocess_status(
        user_id: str,
        base_name: str,
        segment_index: int = Form(...),
        preprocess_status: str = Form(...),
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> dict[str, str]:
        """Update a segment's preprocessStatus field.

        Called by Worker after preprocessing a segment to mark it as preprocessed.
        """
        user_id = _enforce_user_id(auth_user_id, user_id)

        if preprocess_status not in ("preprocessed", "preprocessing", "failed"):
            raise HTTPException(
                status_code=422,
                detail=f"Invalid preprocess_status: {preprocess_status}",
            )

        from hemory_vault.core_data.filesystem import update_audio_metadata_locked_async

        def _status_updater(existing_meta: dict | None) -> dict:
            if existing_meta is None:
                raise HTTPException(status_code=404, detail="Metadata not found")
            segments = existing_meta.get("segments", [])
            found = False
            for seg in segments:
                if seg.get("segmentIndex") == segment_index:
                    seg["preprocessStatus"] = preprocess_status
                    found = True
                    break
            if not found:
                raise HTTPException(
                    status_code=404,
                    detail=f"Segment {segment_index} not found",
                )
            return existing_meta

        await update_audio_metadata_locked_async(backend, user_id, base_name, _status_updater)
        logger.info(
            f"Segment {segment_index} preprocessStatus -> {preprocess_status} "
            f"for {user_id}/{base_name}"
        )
        return {"status": "updated", "segment_index": str(segment_index)}

    # --- POST /ingest/tasks/{task_id}/claim --- (DEPRECATED: use GET /internal/tasks/next)

    @app.post(
        "/ingest/tasks/{task_id:path}/claim",
        response_model=ClaimTaskResponse,
        deprecated=True,
    )
    async def claim_task(
        task_id: str,
        req: ClaimTaskRequest,
        response: Response,
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> ClaimTaskResponse:
        """Claim a task for processing.

        DEPRECATED: Use GET /internal/tasks/next instead.
        """
        response.headers["Deprecation"] = "true"
        response.headers["Link"] = '</internal/tasks/next>; rel="successor-version"'
        # Session validation for write operations
        await _enforce_valid_session(auth_user_id)
        
        # Parse task_id: {user_id}/{base_name}
        parts = task_id.split("/", 1)
        if len(parts) != 2:
            raise HTTPException(
                status_code=400,
                detail=f"Invalid task_id format: {task_id}. Expected user_id/base_name",
            )
        user_id, base_name = parts

        # Validate base_name format
        if not AUDIO_BASENAME_PATTERN.match(base_name):
            raise HTTPException(
                status_code=422,
                detail=f"Invalid base_name format: {base_name}. Expected YYYYMMDD_HHmmss",
            )

        # JWT auth: verify user can only claim their own tasks
        auth_user = _extract_auth_user_id(auth_user_id)
        if auth_user is not None and user_id != auth_user:
            raise HTTPException(
                status_code=403,
                detail="Cannot claim tasks for other users",
            )

        # Update metadata with file lock (move all logic inside to prevent race condition)
        from hemory_vault.core_data.filesystem import update_audio_metadata_locked_async
        from datetime import datetime, timezone, timedelta

        now_iso = datetime.now(timezone.utc).isoformat()
        timeout_threshold = timedelta(minutes=20)

        # Track worker activity
        if req.worker_id:
            _worker_heartbeats[req.worker_id] = now_iso

        def _claim_updater(existing_meta: dict | None) -> dict:
            if existing_meta is None:
                raise HTTPException(status_code=404, detail=f"Task {task_id} not found")
            
            # Check current processing status inside lock (backward compatibility)
            processing = existing_meta.get("processing")
            if processing is None:
                # Backward compatibility: old metadata without processing field
                # Check if all segments are completed, treat as pending
                segments = existing_meta.get("segments", [])
                all_completed = all(s.get("status") == "completed" for s in segments)
                if not all_completed:
                    raise HTTPException(
                        status_code=400,
                        detail=f"Task {task_id} has no processing field (segments still uploading?)"
                    )
                # Initialize as pending and allow claim
                processing = {
                    "status": "pending",
                    "worker_id": None,
                    "claimed_at": None,
                    "last_heartbeat": None,
                    "completed_at": None,
                    "error": None,
                }
            
            current_status = processing.get("status", "pending")
            current_worker = processing.get("worker_id")
            last_heartbeat = processing.get("last_heartbeat")

            # Determine if task can be claimed
            can_claim = False
            if current_status == "pending":
                can_claim = True
            elif current_status == "processing":
                # Check heartbeat timeout (20 minutes)
                # Missing or unparseable heartbeat → treat as expired (allow takeover)
                if not last_heartbeat:
                    can_claim = True
                    logger.warning(
                        f"Task {task_id} has no heartbeat (worker={current_worker}), "
                        f"allowing takeover by {req.worker_id}"
                    )
                else:
                    try:
                        last_hb_time = datetime.fromisoformat(last_heartbeat.replace("Z", "+00:00"))
                        now = datetime.now(timezone.utc)
                        if now - last_hb_time > timeout_threshold:
                            can_claim = True
                            logger.warning(
                                f"Task {task_id} heartbeat timeout (worker={current_worker}), "
                                f"allowing takeover by {req.worker_id}"
                            )
                    except Exception as e:
                        can_claim = True
                        logger.warning(
                            f"Task {task_id} heartbeat unparseable ({e}), "
                            f"allowing takeover by {req.worker_id}"
                        )

            if not can_claim:
                conflict_detail = {
                    "error": "Task already claimed",
                    "task_id": task_id,
                    "current_worker_id": current_worker,
                    "last_heartbeat": last_heartbeat,
                }
                raise HTTPException(
                    status_code=409,
                    detail=conflict_detail,
                )
            
            # Claim the task
            existing_meta["processing"] = {
                "status": "processing",
                "worker_id": req.worker_id,
                "claimed_at": now_iso,
                "last_heartbeat": now_iso,
                "completed_at": None,
                "error": None,
            }
            return existing_meta

        await update_audio_metadata_locked_async(backend, user_id, base_name, _claim_updater)

        # Read updated metadata
        updated_metadata = read_audio_metadata(backend, user_id, base_name)
        if updated_metadata is None:
            raise HTTPException(status_code=500, detail="Failed to read updated metadata")

        # Build response
        audio_dir = audio_dir_path(user_id, base_name)
        segments = updated_metadata.get("segments", [])
        processing_info = TaskProcessingInfo(**updated_metadata.get("processing", {}))

        return ClaimTaskResponse(
            task_id=task_id,
            user_id=user_id,
            base_name=base_name,
            audio_dir=audio_dir,
            segments=segments,
            processing=processing_info,
            message=f"Task claimed by worker {req.worker_id}",
        )

    # --- POST /ingest/tasks/{task_id}/heartbeat --- (DEPRECATED: use POST /internal/workers/{id}/heartbeat)

    @app.post(
        "/ingest/tasks/{task_id:path}/heartbeat",
        response_model=HeartbeatResponse,
        deprecated=True,
    )
    async def heartbeat_task(
        task_id: str,
        req: HeartbeatRequest,
        response: Response,
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> HeartbeatResponse:
        """Update task heartbeat timestamp.

        DEPRECATED: Use POST /internal/workers/{worker_id}/heartbeat instead.
        """
        response.headers["Deprecation"] = "true"
        response.headers["Link"] = '</internal/workers/{worker_id}/heartbeat>; rel="successor-version"'
        # Session validation for write operations
        await _enforce_valid_session(auth_user_id)
        
        # Parse task_id
        parts = task_id.split("/", 1)
        if len(parts) != 2:
            raise HTTPException(status_code=400, detail=f"Invalid task_id: {task_id}")
        user_id, base_name = parts

        # Validate base_name format
        if not AUDIO_BASENAME_PATTERN.match(base_name):
            raise HTTPException(
                status_code=422,
                detail=f"Invalid base_name format: {base_name}. Expected YYYYMMDD_HHmmss",
            )

        # JWT auth: verify user can only update their own tasks
        auth_user = _extract_auth_user_id(auth_user_id)
        if auth_user is not None and user_id != auth_user:
            raise HTTPException(
                status_code=403,
                detail="Cannot update tasks for other users",
            )

        # Update heartbeat with file lock
        from hemory_vault.core_data.filesystem import update_audio_metadata_locked_async
        from datetime import datetime, timezone

        now_iso = datetime.now(timezone.utc).isoformat()

        # Track worker heartbeat in memory
        if req.worker_id:
            _worker_heartbeats[req.worker_id] = now_iso

        def _heartbeat_updater(existing_meta: dict | None) -> dict:
            if existing_meta is None:
                raise HTTPException(status_code=404, detail=f"Task {task_id} not found")
            
            processing = existing_meta.get("processing", {})
            current_status = processing.get("status")
            current_worker = processing.get("worker_id")
            
            # Only allow heartbeat for tasks in "processing" state
            if current_status != "processing":
                raise HTTPException(
                    status_code=409,
                    detail=f"Cannot heartbeat task in '{current_status}' state, expected 'processing'",
                )
            
            if current_worker != req.worker_id:
                raise HTTPException(
                    status_code=403,
                    detail=f"Worker ID mismatch: task owned by {current_worker}",
                )
            
            processing["last_heartbeat"] = now_iso
            existing_meta["processing"] = processing
            return existing_meta

        try:
            await update_audio_metadata_locked_async(backend, user_id, base_name, _heartbeat_updater)
        except HTTPException:
            raise
        except Exception as e:
            logger.error(f"Heartbeat update failed for {task_id}: {e}")
            raise HTTPException(status_code=500, detail="Heartbeat update failed")

        return HeartbeatResponse(
            task_id=task_id,
            last_heartbeat=now_iso,
            message="Heartbeat updated",
        )

    # --- POST /ingest/tasks/{task_id}/complete --- (DEPRECATED: use POST /internal/tasks/{id}/complete)

    @app.post(
        "/ingest/tasks/{task_id:path}/complete",
        response_model=CompleteTaskResponse,
        deprecated=True,
    )
    async def complete_task(
        task_id: str,
        req: CompleteTaskRequest,
        response: Response,
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> CompleteTaskResponse:
        """Mark task as completed.

        DEPRECATED: Use POST /internal/tasks/{task_id}/complete instead.
        """
        response.headers["Deprecation"] = "true"
        response.headers["Link"] = '</internal/tasks/{task_id}/complete>; rel="successor-version"'
        # Session validation for write operations
        await _enforce_valid_session(auth_user_id)
        
        # Parse task_id
        parts = task_id.split("/", 1)
        if len(parts) != 2:
            raise HTTPException(status_code=400, detail=f"Invalid task_id: {task_id}")
        user_id, base_name = parts

        # Validate base_name format
        if not AUDIO_BASENAME_PATTERN.match(base_name):
            raise HTTPException(
                status_code=422,
                detail=f"Invalid base_name format: {base_name}. Expected YYYYMMDD_HHmmss",
            )

        # JWT auth: verify user can only complete their own tasks
        auth_user = _extract_auth_user_id(auth_user_id)
        if auth_user is not None and user_id != auth_user:
            raise HTTPException(
                status_code=403,
                detail="Cannot complete tasks for other users",
            )

        # Update status with file lock
        from hemory_vault.core_data.filesystem import update_audio_metadata_locked_async
        from datetime import datetime, timezone

        now_iso = datetime.now(timezone.utc).isoformat()

        # Track worker activity
        if req.worker_id:
            _worker_heartbeats[req.worker_id] = now_iso

        def _complete_updater(existing_meta: dict | None) -> dict:
            if existing_meta is None:
                raise HTTPException(status_code=404, detail=f"Task {task_id} not found")
            
            processing = existing_meta.get("processing", {})
            current_status = processing.get("status")
            current_worker = processing.get("worker_id")
            
            # Idempotent: allow if already preprocessed/completed
            if current_status in ("preprocessed", "completed"):
                return existing_meta
            
            # Only allow completing tasks in "processing" state
            if current_status != "processing":
                raise HTTPException(
                    status_code=409,
                    detail=f"Cannot complete task in '{current_status}' state, expected 'processing'",
                )
            
            if current_worker != req.worker_id:
                raise HTTPException(
                    status_code=403,
                    detail=f"Worker ID mismatch: task owned by {current_worker}",
                )
            
            processing["status"] = "preprocessed"
            processing["completed_at"] = now_iso
            # Record how many segments were processed for incremental detection
            segments = existing_meta.get("segments", [])
            processing["processed_segment_count"] = len(segments)
            existing_meta["processing"] = processing
            return existing_meta

        try:
            await update_audio_metadata_locked_async(backend, user_id, base_name, _complete_updater)
        except HTTPException:
            raise
        except Exception as e:
            logger.error(f"Complete update failed for {task_id}: {e}")
            raise HTTPException(status_code=500, detail="Complete update failed")

        return CompleteTaskResponse(
            task_id=task_id,
            status="preprocessed",
            message="Task marked as preprocessed",
        )

    # --- POST /ingest/tasks/{task_id}/fail --- (DEPRECATED: use POST /internal/tasks/{id}/fail)

    @app.post(
        "/ingest/tasks/{task_id:path}/fail",
        response_model=FailTaskResponse,
        deprecated=True,
    )
    async def fail_task(
        task_id: str,
        req: FailTaskRequest,
        response: Response,
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> FailTaskResponse:
        """Mark task as failed with error message.

        DEPRECATED: Use POST /internal/tasks/{task_id}/fail instead.
        """
        response.headers["Deprecation"] = "true"
        response.headers["Link"] = '</internal/tasks/{task_id}/fail>; rel="successor-version"'
        # Session validation for write operations
        await _enforce_valid_session(auth_user_id)
        
        # Parse task_id
        parts = task_id.split("/", 1)
        if len(parts) != 2:
            raise HTTPException(status_code=400, detail=f"Invalid task_id: {task_id}")
        user_id, base_name = parts

        # Validate base_name format
        if not AUDIO_BASENAME_PATTERN.match(base_name):
            raise HTTPException(
                status_code=422,
                detail=f"Invalid base_name format: {base_name}. Expected YYYYMMDD_HHmmss",
            )

        # JWT auth: verify user can only fail their own tasks
        auth_user = _extract_auth_user_id(auth_user_id)
        if auth_user is not None and user_id != auth_user:
            raise HTTPException(
                status_code=403,
                detail="Cannot fail tasks for other users",
            )

        # Update status with file lock
        from hemory_vault.core_data.filesystem import update_audio_metadata_locked_async
        from datetime import datetime, timezone

        now_iso = datetime.now(timezone.utc).isoformat()

        # Track worker activity
        if req.worker_id:
            _worker_heartbeats[req.worker_id] = now_iso

        def _fail_updater(existing_meta: dict | None) -> dict:
            if existing_meta is None:
                raise HTTPException(status_code=404, detail=f"Task {task_id} not found")
            
            processing = existing_meta.get("processing", {})
            current_status = processing.get("status")
            current_worker = processing.get("worker_id")
            
            # Only allow failing tasks in "processing" state
            if current_status != "processing":
                raise HTTPException(
                    status_code=409,
                    detail=f"Cannot fail task in '{current_status}' state, expected 'processing'",
                )
            
            if current_worker != req.worker_id:
                raise HTTPException(
                    status_code=403,
                    detail=f"Worker ID mismatch: task owned by {current_worker}",
                )
            
            processing["status"] = "failed"
            processing["completed_at"] = now_iso
            processing["error"] = req.error
            existing_meta["processing"] = processing
            return existing_meta

        try:
            await update_audio_metadata_locked_async(backend, user_id, base_name, _fail_updater)
        except HTTPException:
            raise
        except Exception as e:
            logger.error(f"Fail update failed for {task_id}: {e}")
            raise HTTPException(status_code=500, detail="Fail update failed")

        return FailTaskResponse(
            task_id=task_id,
            status="failed",
            message=f"Task marked as failed: {req.error}",
        )

    # --- POST /ingest/tasks/{task_id}/release ---

    @app.post("/ingest/tasks/{task_id:path}/release")
    async def release_task(
        task_id: str,
        req: ClaimTaskRequest,
        auth_user_id: Optional[str] | AuthInfo = Depends(auth),
    ) -> dict[str, str]:
        """Release a claimed task back to pending state.

        Used when a worker claims a task but cannot process it
        (e.g. queue full). Transitions processing → pending.
        Returns 403 if worker_id doesn't match.
        """
        await _enforce_valid_session(auth_user_id)

        parts = task_id.split("/", 1)
        if len(parts) != 2:
            raise HTTPException(status_code=400, detail=f"Invalid task_id: {task_id}")
        user_id, base_name = parts

        if not AUDIO_BASENAME_PATTERN.match(base_name):
            raise HTTPException(
                status_code=422,
                detail=f"Invalid base_name format: {base_name}",
            )

        auth_user = _extract_auth_user_id(auth_user_id)
        if auth_user is not None and user_id != auth_user:
            raise HTTPException(status_code=403, detail="Cannot release tasks for other users")

        from hemory_vault.core_data.filesystem import update_audio_metadata_locked_async

        def _release_updater(existing_meta: dict | None) -> dict:
            if existing_meta is None:
                raise HTTPException(status_code=404, detail=f"Task {task_id} not found")

            processing = existing_meta.get("processing", {})
            current_status = processing.get("status")
            current_worker = processing.get("worker_id")

            if current_status != "processing":
                raise HTTPException(
                    status_code=409,
                    detail=f"Cannot release task in '{current_status}' state",
                )
            if current_worker != req.worker_id:
                raise HTTPException(
                    status_code=403,
                    detail=f"Worker ID mismatch: task owned by {current_worker}",
                )

            processing["status"] = "pending"
            processing["worker_id"] = None
            processing["claimed_at"] = None
            processing["last_heartbeat"] = None
            processing["error"] = None
            existing_meta["processing"] = processing
            return existing_meta

        try:
            await update_audio_metadata_locked_async(backend, user_id, base_name, _release_updater)
        except HTTPException:
            raise
        except Exception as e:
            logger.error(f"Release failed for {task_id}: {e}")
            raise HTTPException(status_code=500, detail="Release failed")

        return {"task_id": task_id, "status": "pending", "message": "Task released back to pending"}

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

    # Record startup time for uptime calculation
    import time as _time
    _vault_start_time = _time.time()

    @app.get("/health")
    async def health_check() -> dict:
        """Health check endpoint — unified format with deep dependency checks."""
        import shutil
        from datetime import datetime, timezone

        checks: dict[str, dict] = {}

        # 1. Storage check (critical)
        try:
            test_path = ".health_check"
            backend.write_text(test_path, "ok")
            backend.delete(test_path)
            storage_check: dict = {"status": "healthy"}
            # Add disk_free_gb
            try:
                usage = shutil.disk_usage(config.vault_data_path)
                storage_check["disk_free_gb"] = round(usage.free / (1024 ** 3), 2)
            except Exception:
                pass
            checks["storage"] = storage_check
        except Exception as e:
            checks["storage"] = {"status": "unhealthy", "error": str(type(e).__name__)}

        # 2. Voiceprint model check (non-critical)
        try:
            if not config.voiceprint_enabled:
                checks["voiceprint_model"] = {"status": "healthy", "details": {"note": "disabled"}}
            elif voiceprint_mgr.model_loaded:
                checks["voiceprint_model"] = {"status": "healthy"}
            else:
                checks["voiceprint_model"] = {"status": "unhealthy", "error": "model not loaded"}
        except Exception as e:
            checks["voiceprint_model"] = {"status": "unhealthy", "error": str(type(e).__name__)}

        # 3. JWT verifier check (non-critical)
        try:
            if not config.jwt_auth_enabled:
                checks["jwt_verifier"] = {"status": "healthy", "details": {"note": "disabled"}}
            elif config.auth_mode == "selfhost":
                checks["jwt_verifier"] = {"status": "healthy", "details": {"note": "selfhost (local key)"}}
            else:
                import httpx
                start = _time.monotonic()
                async with httpx.AsyncClient(timeout=2.0) as http_client:
                    resp = await http_client.get(config.router_jwks_url)
                    resp.raise_for_status()
                latency = (_time.monotonic() - start) * 1000
                checks["jwt_verifier"] = {"status": "healthy", "latency_ms": round(latency, 1)}
        except Exception as e:
            checks["jwt_verifier"] = {"status": "unhealthy", "error": str(type(e).__name__)}

        # Count conversations (best effort, informational)
        conv_count = None
        try:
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

        # Determine overall status
        critical_checks = {"storage"}
        has_critical_failure = any(
            checks.get(n, {}).get("status") == "unhealthy" for n in critical_checks
        )
        has_any_failure = any(c.get("status") == "unhealthy" for c in checks.values())

        if has_critical_failure:
            status = "unhealthy"
        elif has_any_failure:
            status = "degraded"
        else:
            status = "healthy"

        result = {
            "status": status,
            "service": "hemory-vault",
            "version": __version__,
            "uptime_seconds": round(_time.time() - _vault_start_time, 1),
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "checks": checks,
        }
        if conv_count is not None:
            result["conversation_count"] = conv_count

        return result

    @app.post("/internal/reset-stale-tasks")
    async def reset_stale_tasks_endpoint(request: Request) -> dict:
        """Manually trigger stale task cleanup — reset processing tasks with expired heartbeats."""
        from hemory_vault.admin.admin_page import _check_admin_auth
        if not _check_admin_auth(request):
            raise HTTPException(status_code=401, detail="Unauthorized")
        reset_count = await asyncio.to_thread(
            _reset_stale_tasks, backend, config.vault_data_path
        )
        return {"ok": True, "reset_count": reset_count}

    @app.get("/admin/workers")
    async def admin_get_workers(request: Request) -> dict:
        """Admin API: worker status from in-memory heartbeat tracker + task metadata."""
        from hemory_vault.admin.admin_page import _check_admin_auth
        if not _check_admin_auth(request):
            raise HTTPException(status_code=401, detail="Unauthorized")

        from datetime import datetime, timezone

        now = datetime.now(timezone.utc)

        # 1. Scan audio metadata for per-worker task stats
        def _scan_workers() -> dict[str, dict]:
            found: dict[str, dict] = {}
            if not config.vault_data_path.exists():
                return found
            for user_dir in config.vault_data_path.iterdir():
                if not user_dir.is_dir() or user_dir.name.startswith("."):
                    continue
                audio_root = user_dir / "audio"
                if not audio_root.exists():
                    continue
                for json_file in audio_root.rglob("*.json"):
                    try:
                        meta = json.loads(json_file.read_text(encoding="utf-8"))
                        proc = meta.get("processing", {})
                        wid = proc.get("worker_id")
                        if not wid:
                            continue
                        task_status = proc.get("status", "unknown")
                        if wid not in found:
                            found[wid] = {"active": 0, "completed": 0, "failed": 0}
                        if task_status == "processing":
                            found[wid]["active"] += 1
                        elif task_status in ("preprocessed", "completed"):
                            found[wid]["completed"] += 1
                        elif task_status == "failed":
                            found[wid]["failed"] += 1
                    except Exception:
                        pass
            return found

        task_stats = await asyncio.to_thread(_scan_workers)

        # 2. Build worker list from in-memory heartbeat tracker
        workers = []
        seen_ids = set()

        for wid, last_hb_iso in _worker_heartbeats.items():
            seen_ids.add(wid)
            try:
                hb_time = datetime.fromisoformat(last_hb_iso.replace("Z", "+00:00"))
                age_s = (now - hb_time).total_seconds()
            except Exception:
                age_s = 9999

            stats = task_stats.get(wid, {})
            active = stats.get("active", 0)
            if age_s < 120:
                status = "busy" if active > 0 else "idle"
            else:
                status = "offline"

            workers.append({
                "worker_id": wid,
                "status": status,
                "active_tasks": active,
                "completed_tasks": stats.get("completed", 0),
                "last_heartbeat": last_hb_iso,
            })

        # 3. Add workers found in metadata but not in heartbeat tracker (historical)
        for wid, stats in task_stats.items():
            if wid in seen_ids:
                continue
            workers.append({
                "worker_id": wid,
                "status": "offline",
                "active_tasks": stats.get("active", 0),
                "completed_tasks": stats.get("completed", 0),
                "last_heartbeat": "",
            })

        return {"workers": workers}

    @app.get("/admin/task-stats")
    async def admin_get_task_stats(request: Request) -> dict:
        """Admin API: scan audio metadata to get task status distribution."""
        from hemory_vault.admin.admin_page import _check_admin_auth
        if not _check_admin_auth(request):
            raise HTTPException(status_code=401, detail="Unauthorized")

        def _scan_stats() -> dict:
            stats: dict[str, int] = {}
            if not config.vault_data_path.exists():
                return stats
            for user_dir in config.vault_data_path.iterdir():
                if not user_dir.is_dir() or user_dir.name.startswith("."):
                    continue
                audio_root = user_dir / "audio"
                if not audio_root.exists():
                    continue
                for json_file in audio_root.rglob("*.json"):
                    try:
                        meta = json.loads(json_file.read_text(encoding="utf-8"))
                        proc = meta.get("processing", {})
                        st = proc.get("status", "unknown")
                        stats[st] = stats.get(st, 0) + 1
                    except Exception:
                        pass
            return stats

        stats = await asyncio.to_thread(_scan_stats)
        return {"task_stats": stats}

    # --- Timeline API ---
    from hemory_vault.timeline.api import create_internal_timeline_router, create_timeline_router
    
    # User-facing timeline endpoints: use JWT or shared-secret auth
    timeline_router = create_timeline_router(backend, auth, _extract_auth_user_id, config=config)
    app.include_router(timeline_router)
    
    # Internal timeline endpoints: always use shared-secret auth (for Worker communication)
    # fail-close: when jwt_auth_enabled=true, reject if ingest_secret is missing
    # allow_anonymous only in legacy no-auth dev mode (jwt_auth_enabled=false, ingest_secret=None)
    internal_auth = create_auth_dependency(
        config.ingest_secret,
        allow_anonymous=not config.jwt_auth_enabled,
    )
    internal_timeline_router = create_internal_timeline_router(backend, internal_auth, _extract_auth_user_id)
    app.include_router(internal_timeline_router)

    # --- User Config API ---
    from hemory_vault.user_config.api import create_user_config_router
    user_config_router = create_user_config_router(backend, auth, _extract_auth_user_id)
    app.include_router(user_config_router)

    # --- MCP API Key management (must be before /mcp mount) ---
    from hemory_vault.mcp.api import create_mcp_keys_router
    mcp_keys_router = create_mcp_keys_router(backend, auth, _extract_auth_user_id)
    app.include_router(mcp_keys_router)

    # --- MCP SSE Server ---
    from hemory_vault.mcp.server import create_mcp_sse_app
    mcp_app = create_mcp_sse_app(backend, config.vault_data_path)
    app.mount("/mcp", mcp_app)

    # --- Admin / Claim API ---
    from hemory_vault.admin.api import router as claim_router
    from hemory_vault.admin.admin_page import router as admin_page_router
    app.include_router(claim_router)
    app.include_router(admin_page_router)
    if config.admin_password or config.auth_mode == "selfhost":
        logger.info("Admin page and claim API enabled")
    else:
        logger.info("Admin page enabled (setup wizard mode)")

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


def _reset_stale_tasks(backend: StorageBackend, vault_data_path: Path) -> int:
    """Reset tasks with expired heartbeats (30min timeout) back to pending.

    Scans all users' audio directories for tasks with status=processing
    and last_heartbeat older than 30 minutes.

    Returns:
        Number of tasks reset.
    """
    from datetime import datetime, timezone, timedelta
    from hemory_vault.core_data.filesystem import update_audio_metadata_locked

    reset_count = 0
    timeout_threshold = timedelta(minutes=30)
    now = datetime.now(timezone.utc)

    if not vault_data_path.exists():
        return 0

    for user_dir in vault_data_path.iterdir():
        if not user_dir.is_dir() or user_dir.name.startswith("."):
            continue
        user_id = user_dir.name
        audio_root = user_dir / "audio"
        if not audio_root.exists():
            continue

        # Scan for metadata JSON files
        for json_file in audio_root.rglob("*.json"):
            try:
                metadata = json.loads(json_file.read_text(encoding="utf-8"))
                processing = metadata.get("processing", {})

                if processing.get("status") != "processing":
                    continue

                last_heartbeat = processing.get("last_heartbeat")
                stale = False
                if not last_heartbeat:
                    # Missing heartbeat on a processing task → treat as stale
                    stale = True
                else:
                    try:
                        last_hb_time = datetime.fromisoformat(
                            last_heartbeat.replace("Z", "+00:00")
                        )
                        if now - last_hb_time > timeout_threshold:
                            stale = True
                    except Exception:
                        # Unparseable heartbeat → treat as stale
                        stale = True

                if not stale:
                    continue

                # Reset to pending with lock-internal validation
                base_name = json_file.stem
                old_worker = processing.get("worker_id", "unknown")

                def _reset_updater(existing_meta: dict | None) -> dict:
                    if existing_meta is None:
                        raise ValueError(f"Metadata not found for {user_id}/{base_name}")
                    
                    # Re-check inside lock to prevent race conditions
                    proc = existing_meta.get("processing", {})
                    if proc.get("status") != "processing":
                        return existing_meta
                    
                    last_hb = proc.get("last_heartbeat")
                    if not last_hb:
                        # Missing heartbeat → stale, reset
                        existing_meta["processing"] = {
                            "status": "pending",
                            "worker_id": None,
                            "claimed_at": None,
                            "last_heartbeat": None,
                            "completed_at": None,
                            "error": None,
                        }
                        return existing_meta
                    
                    try:
                        last_hb_time = datetime.fromisoformat(
                            last_hb.replace("Z", "+00:00")
                        )
                    except Exception:
                        # Unparseable heartbeat → stale, reset
                        existing_meta["processing"] = {
                            "status": "pending",
                            "worker_id": None,
                            "claimed_at": None,
                            "last_heartbeat": None,
                            "completed_at": None,
                            "error": None,
                        }
                        return existing_meta
                    
                    if now - last_hb_time <= timeout_threshold:
                        # Heartbeat updated between check and lock, skip reset
                        return existing_meta
                    
                    # Still expired, safe to reset
                    existing_meta["processing"] = {
                        "status": "pending",
                        "worker_id": None,
                        "claimed_at": None,
                        "last_heartbeat": None,
                        "completed_at": None,
                        "error": None,
                    }
                    return existing_meta

                update_audio_metadata_locked(
                    backend, user_id, base_name, _reset_updater
                )
                reset_count += 1
                logger.warning(
                    f"Task {user_id}/{base_name} reset to pending due to "
                    f"heartbeat timeout (worker_id={old_worker})"
                )
            except Exception as e:
                logger.error(f"Failed to check stale task {json_file}: {e}")

    return reset_count
