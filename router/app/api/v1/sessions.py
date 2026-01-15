"""
Sessions API - 转录会话管理
"""
from fastapi import APIRouter, HTTPException, Depends, status
from pydantic import BaseModel, Field
from typing import Optional, Dict, Any
import time
import asyncio

from app.services.redis_service import RedisService
from app.services.azure_speech_service import get_azure_speech_service
from app.auth.middleware import verify_token
from app.config import get_config
from app.utils.validators import generate_session_id
from app.utils.logger import setup_logger

router = APIRouter(prefix="/sessions", tags=["Sessions"])
redis_service = RedisService()
config = get_config()
logger = setup_logger("api.sessions")


class CreateSessionRequest(BaseModel):
    duration: int = Field(..., ge=1, le=18360, description="音频时长(秒)，最大5.1小时")
    startTime: int = Field(..., description="录音开始时间戳")
    metadata: Optional[Dict[str, Any]] = None
    language: str = "zh-CN"


class CreateSessionResponse(BaseModel):
    sessionId: str
    status: str
    requiresPreview: bool
    expiresAt: str


class TranscribeStatusResponse(BaseModel):
    sessionId: str
    segmentType: str
    transcribeJobId: Optional[str] = None
    status: str
    progress: int = 0
    languageCode: Optional[str] = None
    completionTime: Optional[str] = None
    failureReason: Optional[str] = None
    transcriptFileUri: Optional[str] = None
    mediaFormat: Optional[str] = None
    mediaSampleRateHertz: Optional[int] = None
    settings: Optional[Dict[str, Any]] = None


@router.post("", response_model=CreateSessionResponse, status_code=201)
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
            "full": {"uploadStatus": "pending", "transcribeStatus": "pending"}
        }
    }
    
    redis_service.store_session(session_id, session_data)
    logger.info(f"Session {session_id} created, preview: {requires_preview}")
    
    return CreateSessionResponse(
        sessionId=session_id,
        status="created",
        requiresPreview=requires_preview,
        expiresAt=f"{int(time.time()) + 82800}"
    )


@router.get("/{session_id}")
async def get_session(session_id: str, user_id: str = Depends(verify_token)):
    """获取会话详情"""
    session = redis_service.get_session(session_id)
    if not session:
        raise HTTPException(status_code=410, detail={"error": "SESSION_NOT_FOUND", "session_id": session_id})
    
    if session.get("userId") != user_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权访问此会话")
    
    return session


@router.delete("/{session_id}", status_code=204)
async def delete_session(session_id: str, user_id: str = Depends(verify_token)):
    """删除会话"""
    session = redis_service.get_session(session_id)
    if not session:
        raise HTTPException(status_code=410, detail={"error": "SESSION_NOT_FOUND"})
    
    if session.get("userId") != user_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权删除此会话")
    
    redis_service.delete_session(session_id)
    return None


@router.get("/{session_id}/transcribe-status/{segment_type}", response_model=TranscribeStatusResponse)
async def get_transcribe_status(
    session_id: str,
    segment_type: str,
    conversation_hash: str,
    user_id: str = Depends(verify_token)
):
    """查询转录任务状态"""
    session = redis_service.get_session(session_id)
    if not session:
        raise HTTPException(status_code=410, detail={"error": "SESSION_NOT_FOUND"})
    
    if session.get("userId") != user_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权访问")
    
    # 优先使用session中存储的conversation_hash
    segments = session.get("segments", {})
    segment = segments.get(segment_type, {})
    stored_hash = segment.get("conversationHash")
    final_hash = stored_hash if stored_hash else conversation_hash
    
    # 获取转录任务信息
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
        
        status_value = job.get('TranscriptionJobStatus', 'UNKNOWN')
        logger.info(f"Transcription {transcribe_job_id}: {status_value}")
        
        # 如果转录完成，触发后台下载
        if status_value == 'COMPLETED':
            job_data = redis_service.get_transcribe_job(user_id, final_hash, segment_type)
            already_downloaded = job_data and job_data.get("status") == "completed"
            
            if not already_downloaded:
                async def download_results():
                    try:
                        output_path = f"{user_id}/{final_hash}/{segment_type}.json"
                        await azure_speech_service.download_and_save_results(
                            transcription_url=transcribe_job_id,
                            output_container=config.azure.storage.transcripts_container,
                            output_blob_path=output_path
                        )
                        redis_service.update_transcribe_job_status(user_id, final_hash, segment_type, "completed")
                        logger.info(f"Background download completed: {output_path}")
                    except Exception as e:
                        logger.error(f"Background download failed: {e}")
                        redis_service.update_transcribe_job_status(user_id, final_hash, segment_type, "failed")
                
                asyncio.create_task(download_results())
        
        # 进度估算
        progress = {"QUEUED": 0, "IN_PROGRESS": 50, "COMPLETED": 100, "FAILED": 100}.get(status_value, 0)
        
        return TranscribeStatusResponse(
            sessionId=session_id,
            segmentType=segment_type,
            transcribeJobId=transcribe_job_id,
            status=status_value,
            progress=progress,
            languageCode="zh-CN",
            completionTime=job.get('CompletionTime'),
            failureReason=job.get('FailureReason'),
            transcriptFileUri=job.get('ResultsUrl'),
            mediaFormat="m4a"
        )
        
    except Exception as e:
        logger.error(f"Failed to get transcribe status: {type(e).__name__}: {str(e)}")
        raise HTTPException(status_code=500, detail=f"查询转写状态失败: {str(e)}")
