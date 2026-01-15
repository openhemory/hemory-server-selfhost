"""
Download API - 下载凭证生成
"""
from fastapi import APIRouter, HTTPException, Depends
from pydantic import BaseModel
import time

from app.services.redis_service import RedisService
from app.services.blob_storage_service import BlobStorageService
from app.auth.middleware import verify_token
from app.utils.logger import setup_logger

router = APIRouter(tags=["Download"])
redis_service = RedisService()
blob_service = BlobStorageService()
logger = setup_logger("api.download")


class DownloadTokenRequest(BaseModel):
    segmentType: str
    conversationHash: str


class DownloadTokenResponse(BaseModel):
    sessionId: str
    provider: str
    downloadUrl: str
    blobPath: str
    expiresAt: str


@router.post("/sessions/{session_id}/download-token", response_model=DownloadTokenResponse)
async def get_download_token(
    session_id: str,
    request: DownloadTokenRequest,
    user_id: str = Depends(verify_token)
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
    
    # 生成 blob 路径 (转录结果)
    blob_path = f"{user_id}/{request.conversationHash}/{request.segmentType}.json"
    
    # 生成 SAS URL
    download_url = blob_service.generate_download_sas_url(blob_path)
    
    return DownloadTokenResponse(
        sessionId=session_id,
        provider="azure",
        downloadUrl=download_url,
        blobPath=blob_path,
        expiresAt=f"{int(time.time()) + 900}"
    )
