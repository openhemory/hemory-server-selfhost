"""
Health Check API
"""
from fastapi import APIRouter

router = APIRouter(tags=["Health"])


@router.get("/health")
async def health_check():
    """健康检查"""
    return {"status": "healthy", "service": "hemory-router"}


@router.get("/ready")
async def readiness_check():
    """就绪检查"""
    return {"status": "ready"}
