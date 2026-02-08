"""Vault FastAPI application.

Provides the ingest API endpoints and health check.
Referenced by cli.py as "hemory_vault.api.app:create_app".
"""

from __future__ import annotations

import logging
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Optional

from fastapi import BackgroundTasks, Depends, FastAPI, HTTPException

from hemory_vault import __version__
from hemory_vault.ingest.auth import create_auth_dependency
from hemory_vault.ingest.chain import ProcessingChain
from hemory_vault.shared.auth_middleware import verify_jwt_token
from hemory_vault.shared.jwt_verifier import init_jwt_verifier
from hemory_vault.ingest.models import (
    AgentResultRequest,
    AgentResultResponse,
    HealthResponse,
    IngestStatusResponse,
    IngestTranscriptionRequest,
    IngestTranscriptionResponse,
)
from hemory_vault.config import load_config
from hemory_vault.core_data.srt_parser import parse_srt
from hemory_vault.summarize.services import SummarizeEngine
from hemory_vault.voiceprint.services import VoiceprintManager
from hemory_vault.shared.storage.backend import StorageBackend
from hemory_vault.core_data.filesystem import (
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

        yield

        # Shutdown
        voiceprint_mgr.unload_model()
        logger.info("Hemory Vault stopped")

    app = FastAPI(
        title="Hemory Vault",
        description="User core data management service",
        version=__version__,
        lifespan=lifespan,
    )

    # --- Helpers: enforce authenticated user_id ---

    def _enforce_user_id(auth_user_id: Optional[str], req_user_id: str) -> str:
        """Return the authoritative user_id.

        When JWT auth is active, the token's `sub` is the source of truth.
        If the request body carries a different user_id, reject it to
        prevent cross-user data access.

        For legacy shared-secret auth, auth_user_id is None and we fall
        back to the request body (caller is trusted infrastructure).
        """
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
        auth_user_id: Optional[str] = Depends(auth),
    ) -> IngestTranscriptionResponse:
        """Receive raw transcription from Worker and trigger post-processing."""
        user_id = _enforce_user_id(auth_user_id, req.user_id)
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

    # --- GET /ingest/status/{conv_id} ---

    @app.get(
        "/ingest/status/{conv_id}",
        response_model=IngestStatusResponse,
    )
    async def get_ingest_status(
        conv_id: str,
        auth_user_id: Optional[str] = Depends(auth),
    ) -> IngestStatusResponse:
        """Query post-processing chain status for a conversation."""
        # Find user_id that owns this conversation
        user_id = _find_user_for_conv(config.vault_data_path, conv_id)
        if not user_id:
            raise HTTPException(status_code=404, detail=f"Conversation {conv_id} not found")
        
        # If JWT auth is active, verify the authenticated user owns this conversation
        if auth_user_id is not None and user_id != auth_user_id:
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
        auth_user_id: Optional[str] = Depends(auth),
    ) -> dict[str, str]:
        """Retry a specific post-processing step."""
        # Find user_id by scanning vault data path for this conv_id
        user_id = _find_user_for_conv(config.vault_data_path, conv_id)
        if not user_id:
            raise HTTPException(status_code=404, detail=f"Cannot find user for {conv_id}")

        # If JWT auth is active, verify the authenticated user owns this conversation
        if auth_user_id is not None and user_id != auth_user_id:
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
        auth_user_id: Optional[str] = Depends(auth),
    ) -> AgentResultResponse:
        """Receive and store an agent result file."""
        from hemory_vault.core_data.filesystem import conv_dir_path, write_agent_result

        user_id = _enforce_user_id(auth_user_id, req.user_id)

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
