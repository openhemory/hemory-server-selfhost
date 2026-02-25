"""
Hemory Router - FastAPI Application
零信任架构的音频转写系统 Router 服务
"""
from fastapi import FastAPI, Request, status
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.exceptions import RequestValidationError
from dotenv import load_dotenv
import os
import time

# 加载 .env 文件（必须在导入 config 之前）
load_dotenv()

# 记录启动时间
APP_START_TIME = time.time()

from app.auth.api import router as auth_router
from app.transcription.api import router as transcription_router
from app.agent.api import router as agent_router
from app.voiceprint.api import router as voiceprint_router
from app.summary.api import router as summary_router
from app.health.api import router as health_router
from app.vault.api import router as vault_router
from app.vault.binding_api import router as vault_binding_router
from app.status.api import router as status_router
from app.shared.config import load_config
from app.shared.logger import setup_logger

# 加载配置
config = load_config()
log_level = os.getenv("LOG_LEVEL", "INFO").upper()
logger = setup_logger("main", log_level)

# 创建 FastAPI 应用
app = FastAPI(
    title="Hemory Router API",
    version="2.0.0",
    description="零信任架构的音频转写系统 Router 服务"
)

# CORS 配置
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# 注册路由
app.include_router(auth_router, prefix="/api/v1")
app.include_router(transcription_router, prefix="/api/v1")
app.include_router(agent_router, prefix="/api/v1")
app.include_router(voiceprint_router, prefix="/api/v1/voiceprint")
app.include_router(summary_router, prefix="/api/v1")
app.include_router(vault_router, prefix="/api/v1")
app.include_router(vault_binding_router, prefix="/api/v1")
app.include_router(health_router)
app.include_router(status_router)


@app.exception_handler(RequestValidationError)
async def validation_exception_handler(request: Request, exc: RequestValidationError):
    """处理 422 请求验证错误"""
    errors = []
    for error in exc.errors():
        field_path = ".".join(str(loc) for loc in error.get("loc", []))
        errors.append({
            "field": field_path,
            "message": error.get("msg"),
            "type": error.get("type")
        })
    
    return JSONResponse(
        status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
        content={"error": "VALIDATION_ERROR", "message": "Request validation failed", "errors": errors}
    )


@app.on_event("startup")
async def startup_event():
    logger.info("=" * 60)
    logger.info("Hemory Router Application Starting...")
    logger.info(f"Environment: {config.environment}")
    logger.info("=" * 60)

    # 从 SQLite 恢复绑定关系到 Redis
    from app.shared.binding_store import init_binding_db
    from app.vault.binding_service import BindingService
    init_binding_db()
    try:
        BindingService().restore_bindings_to_redis()
    except Exception as e:
        logger.warning("Failed to restore bindings to Redis (will retry on demand): %s", e)


@app.on_event("shutdown")
async def shutdown_event():
    logger.info("Hemory Router Application Shutting Down...")


@app.get("/")
async def root():
    return {"service": "Hemory Router", "version": "2.0.0", "architecture": "Zero Trust"}


if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="0.0.0.0", port=8033)
