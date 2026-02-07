"""
Transcription Domain API - 上传凭证生成、转写触发、下载凭证生成
"""
from fastapi import APIRouter, HTTPException, Depends, status
import time

from app.shared.redis import RedisService
from app.shared.blob_storage import BlobStorageService
from app.shared.azure_speech import get_azure_speech_service
from app.shared.auth_middleware import verify_token
from app.shared.config import get_config
from app.shared.logger import setup_logger
from app.transcription.models import (
    UploadTokenRequest, UploadTokenResponse,
    UploadCompleteRequest,
    DownloadTokenRequest, DownloadTokenResponse,
)

router = APIRouter(tags=["Transcription"])
redis_service = RedisService()
blob_service = BlobStorageService()
config = get_config()
logger = setup_logger("api.transcription")


# ── Upload ───────────────────────────────────────────────────

@router.post("/sessions/{session_id}/upload-token", response_model=UploadTokenResponse)
async def get_upload_token(
    session_id: str,
    request: UploadTokenRequest,
    user_id: str = Depends(verify_token),
):
    """
    生成上传临时凭证（零信任核心）
    - 凭证有效期 15 分钟
    - 路径限制: uploads/{user_id}/{conversation_hash}/*
    """
    logger.info(f"Generating upload token for session {session_id}, segment {request.segmentType}")

    session = redis_service.get_session(session_id)
    if not session:
        raise HTTPException(status_code=410, detail={"error": "SESSION_NOT_FOUND"})

    if session.get("userId") != user_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权访问")

    blob_path = f"{user_id}/{request.conversationHash}/{request.segmentType}.m4a"
    upload_url = blob_service.generate_upload_sas_url(blob_path, request.contentType)

    redis_service.update_segment_status(
        session_id,
        request.segmentType,
        upload_status="token_generated",
        conversation_hash=request.conversationHash,
    )

    return UploadTokenResponse(
        sessionId=session_id,
        provider="azure",
        uploadUrl=upload_url,
        blobPath=blob_path,
        expiresAt=f"{int(time.time()) + 900}",
    )


@router.post("/sessions/{session_id}/upload-complete")
async def upload_complete(
    session_id: str,
    request: UploadCompleteRequest,
    user_id: str = Depends(verify_token),
):
    """上传完成通知，触发转录任务"""
    logger.info(f"Upload complete for session {session_id}, segment {request.segmentType}")

    session = redis_service.get_session(session_id)
    if not session:
        raise HTTPException(status_code=410, detail={"error": "SESSION_NOT_FOUND"})

    if session.get("userId") != user_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权访问")

    redis_service.update_segment_status(
        session_id,
        request.segmentType,
        upload_status="completed",
        conversation_hash=request.conversationHash,
    )

    should_transcribe = False
    if request.segmentType in ["header", "footer"] and session.get("requiresPreview"):
        updated_session = redis_service.get_session(session_id)
        segments = updated_session.get("segments", {})
        header_uploaded = segments.get("header", {}).get("uploadStatus") == "completed"
        footer_uploaded = segments.get("footer", {}).get("uploadStatus") == "completed"
        if header_uploaded and footer_uploaded:
            should_transcribe = True
    elif request.segmentType == "full":
        should_transcribe = True

    transcribe_job_id = None

    if should_transcribe:
        try:
            azure_speech_service = get_azure_speech_service()
            blob_url = blob_service.generate_download_sas_url(request.blobPath)
            output_blob_path = f"{user_id}/{request.conversationHash}/{request.segmentType}.json"

            logger.info(f"Starting Azure Speech transcription for {request.blobPath}")

            transcribe_job_id = await azure_speech_service.start_transcription_from_blob(
                user_id=user_id,
                conversation_hash=request.conversationHash,
                segment_type=request.segmentType,
                blob_url=blob_url,
                output_container=config.azure.storage.transcripts_container,
                output_blob_path=output_blob_path,
            )

            logger.info(f"Transcription job started: {transcribe_job_id}")

            redis_service.store_transcribe_job(
                user_id=user_id,
                conversation_hash=request.conversationHash,
                segment_type=request.segmentType,
                transcribe_job_id=transcribe_job_id,
                provider="azure",
            )

            redis_service.update_segment_status(
                session_id,
                request.segmentType,
                transcribe_status="in_progress",
                transcribe_job_id=transcribe_job_id,
            )

        except Exception as e:
            logger.error(f"Failed to start transcription: {type(e).__name__}: {str(e)}")
            redis_service.update_segment_status(
                session_id, request.segmentType, transcribe_status="failed"
            )

    return {
        "sessionId": session_id,
        "segmentType": request.segmentType,
        "status": "transcription_started" if transcribe_job_id else "uploaded",
        "transcribeJobId": transcribe_job_id,
    }


# ── Download ─────────────────────────────────────────────────

@router.post("/sessions/{session_id}/download-token", response_model=DownloadTokenResponse)
async def get_download_token(
    session_id: str,
    request: DownloadTokenRequest,
    user_id: str = Depends(verify_token),
):
    """
    生成下载临时凭证
    - 凭证有效期 15 分钟
    """
    logger.info(f"Generating download token for session {session_id}")

    session = redis_service.get_session(session_id)
    if not session:
        raise HTTPException(status_code=410, detail={"error": "SESSION_NOT_FOUND"})

    if session.get("userId") != user_id:
        raise HTTPException(status_code=403, detail="无权访问")

    blob_path = f"{user_id}/{request.conversationHash}/{request.segmentType}.json"
    download_url = blob_service.generate_download_sas_url(blob_path)

    return DownloadTokenResponse(
        sessionId=session_id,
        provider="azure",
        downloadUrl=download_url,
        blobPath=blob_path,
        expiresAt=f"{int(time.time()) + 900}",
    )
