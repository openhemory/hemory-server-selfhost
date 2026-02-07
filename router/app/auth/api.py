"""
Auth Domain API - Apple ID 登录 + 会话管理
"""
from fastapi import APIRouter, HTTPException, Depends, status
from typing import Optional, Dict, Any
import time
import asyncio

from app.shared.redis import RedisService
from app.shared.azure_speech import get_azure_speech_service
from app.shared.auth_middleware import verify_token
from app.shared.config import get_config
from app.shared.validators import generate_session_id
from app.shared.logger import setup_logger
from app.auth.models import (
    AppleLoginRequest, AppleLoginResponse,
    CreateSessionRequest, CreateSessionResponse,
    TranscribeStatusResponse,
)
from app.auth.services import generate_token

router = APIRouter(tags=["Authentication"])
redis_service = RedisService()
config = get_config()
logger = setup_logger("api.auth")


# ── Apple Login ──────────────────────────────────────────────

@router.post("/auth/apple-login", response_model=AppleLoginResponse)
async def apple_login(request: AppleLoginRequest):
    """
    Apple ID 白名单认证

    - Apple User ID 必须以 '00' 开头
    - Token 有效期 24 小时，滑动过期
    """
    logger.info(f"Apple login attempt: {request.appleUserId[:10]}...")

    # 验证 Apple User ID 格式
    if not request.appleUserId.startswith("00"):
        logger.warning(f"Invalid Apple User ID format: {request.appleUserId[:10]}...")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid Apple User ID format",
        )

    # 检查是否已有 token
    existing_token = redis_service.get_user_token(request.appleUserId)
    if existing_token:
        redis_service.get_user_id_by_token(existing_token, extend_ttl=True)
        logger.info(f"Extended existing token for user: {request.appleUserId[:10]}...")
        redis_service.store_user_language(request.appleUserId, request.language)
        return AppleLoginResponse(
            token=existing_token,
            userId=request.appleUserId,
            expiresAt="2099-12-31T23:59:59Z",
        )

    # 生成新 token
    token = generate_token(request.appleUserId)

    redis_service.store_token(token, request.appleUserId)
    redis_service.store_user_token(request.appleUserId, token)
    redis_service.store_user_language(request.appleUserId, request.language)

    if request.deviceInfo:
        redis_service.log_login(request.appleUserId, request.deviceInfo)

    logger.info(f"New token generated for user: {request.appleUserId[:10]}...")

    return AppleLoginResponse(
        token=token,
        userId=request.appleUserId,
        expiresAt="2099-12-31T23:59:59Z",
    )


# ── Sessions ─────────────────────────────────────────────────

@router.post("/sessions", response_model=CreateSessionResponse, status_code=201)
async def create_session(request: CreateSessionRequest, user_id: str = Depends(verify_token)):
    """
    创建转录会话
    - duration >= 1500秒 (25分钟) 时启用预览模式
    - 会话 23 小时滑动过期
    """
    logger.info(f"Creating session for user: {user_id[:10]}...")

    session_id = generate_session_id()
    requires_preview = request.duration >= 1500

    session_data = {
        "sessionId": session_id,
        "userId": user_id,
        "duration": request.duration,
        "startTime": request.startTime,
        "requiresPreview": requires_preview,
        "status": "created",
        "createdAt": int(time.time()),
        "metadata": request.metadata,
        "language": request.language,
        "segments": {
            "header": {"uploadStatus": "pending", "transcribeStatus": "pending"},
            "footer": {"uploadStatus": "pending", "transcribeStatus": "pending"},
            "full": {"uploadStatus": "pending", "transcribeStatus": "pending"},
        },
    }

    redis_service.store_session(session_id, session_data)
    logger.info(f"Session {session_id} created, preview: {requires_preview}")

    return CreateSessionResponse(
        sessionId=session_id,
        status="created",
        requiresPreview=requires_preview,
        expiresAt=f"{int(time.time()) + 82800}",
    )


@router.get("/sessions/{session_id}")
async def get_session(session_id: str, user_id: str = Depends(verify_token)):
    """获取会话详情"""
    session = redis_service.get_session(session_id)
    if not session:
        raise HTTPException(status_code=410, detail={"error": "SESSION_NOT_FOUND", "session_id": session_id})

    if session.get("userId") != user_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权访问此会话")

    return session


@router.delete("/sessions/{session_id}", status_code=204)
async def delete_session(session_id: str, user_id: str = Depends(verify_token)):
    """删除会话"""
    session = redis_service.get_session(session_id)
    if not session:
        raise HTTPException(status_code=410, detail={"error": "SESSION_NOT_FOUND"})

    if session.get("userId") != user_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权删除此会话")

    redis_service.delete_session(session_id)
    return None


@router.get(
    "/sessions/{session_id}/transcribe-status/{segment_type}",
    response_model=TranscribeStatusResponse,
)
async def get_transcribe_status(
    session_id: str,
    segment_type: str,
    conversation_hash: str,
    user_id: str = Depends(verify_token),
):
    """查询转录任务状态"""
    session = redis_service.get_session(session_id)
    if not session:
        raise HTTPException(status_code=410, detail={"error": "SESSION_NOT_FOUND"})

    if session.get("userId") != user_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权访问")

    segments = session.get("segments", {})
    segment = segments.get(segment_type, {})
    stored_hash = segment.get("conversationHash")
    final_hash = stored_hash if stored_hash else conversation_hash

    transcribe_job = redis_service.get_transcribe_job(user_id, final_hash, segment_type)
    if not transcribe_job:
        transcribe_job_id = segment.get("transcribeJobId")
        if not transcribe_job_id:
            raise HTTPException(status_code=404, detail="该片段尚未开始转录")
    else:
        transcribe_job_id = transcribe_job.get("transcribeJobId")

    try:
        azure_speech_service = get_azure_speech_service()
        job = await azure_speech_service.get_transcription_status(transcribe_job_id)

        status_value = job.get("TranscriptionJobStatus", "UNKNOWN")
        logger.info(f"Transcription {transcribe_job_id}: {status_value}")

        if status_value == "COMPLETED":
            job_data = redis_service.get_transcribe_job(user_id, final_hash, segment_type)
            already_downloaded = job_data and job_data.get("status") == "completed"

            if not already_downloaded:

                async def download_results():
                    try:
                        output_path = f"{user_id}/{final_hash}/{segment_type}.json"
                        await azure_speech_service.download_and_save_results(
                            transcription_url=transcribe_job_id,
                            output_container=config.azure.storage.transcripts_container,
                            output_blob_path=output_path,
                        )
                        redis_service.update_transcribe_job_status(user_id, final_hash, segment_type, "completed")
                        logger.info(f"Background download completed: {output_path}")
                    except Exception as e:
                        logger.error(f"Background download failed: {e}")
                        redis_service.update_transcribe_job_status(user_id, final_hash, segment_type, "failed")

                asyncio.create_task(download_results())

        progress = {"QUEUED": 0, "IN_PROGRESS": 50, "COMPLETED": 100, "FAILED": 100}.get(status_value, 0)

        return TranscribeStatusResponse(
            sessionId=session_id,
            segmentType=segment_type,
            transcribeJobId=transcribe_job_id,
            status=status_value,
            progress=progress,
            languageCode="zh-CN",
            completionTime=job.get("CompletionTime"),
            failureReason=job.get("FailureReason"),
            transcriptFileUri=job.get("ResultsUrl"),
            mediaFormat="m4a",
        )

    except Exception as e:
        logger.error(f"Failed to get transcribe status: {type(e).__name__}: {str(e)}")
        raise HTTPException(status_code=500, detail=f"查询转写状态失败: {str(e)}")
