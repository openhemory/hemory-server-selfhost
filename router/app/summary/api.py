"""
Summary Domain API - 文本摘要生成
"""
from fastapi import APIRouter, HTTPException, Depends

from app.shared.auth_middleware import verify_token
from app.shared.logger import setup_logger
from app.summary.models import SummaryRequest, SummaryResponse
from app.summary.services import generate_summary

router = APIRouter(prefix="/summary", tags=["Summary"])
logger = setup_logger("api.summary")


@router.post("", response_model=SummaryResponse)
async def create_summary(request: SummaryRequest, user_id: str = Depends(verify_token)):
    """
    生成文本摘要
    - 生成 ≤200 字摘要
    - 自动识别对话类型和标签
    """
    logger.info(f"Summary request: text_len={len(request.text)}, lang={request.language}")

    try:
        result = generate_summary(
            text=request.text,
            language=request.language,
            model="anthropic/claude-3.5-sonnet"
        )

        return SummaryResponse(
            summary=result["summary"],
            model=result["model"],
            tags=result.get("tags"),
            category=result.get("category"),
            usage=result.get("usage")
        )

    except Exception as e:
        logger.error(f"Summary generation error: {type(e).__name__}: {str(e)}")
        raise HTTPException(status_code=500, detail=f"摘要生成失败: {str(e)}")
