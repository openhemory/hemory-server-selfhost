"""
Agent Domain API - AI 智能对话
"""
from fastapi import APIRouter, HTTPException, Depends
from fastapi.responses import StreamingResponse
from typing import Optional, List, Dict, Any
import json

from app.shared.auth_middleware import verify_token
from app.shared.llm import get_llm_service
from app.shared.redis import RedisService
from app.shared.logger import setup_logger
from app.agent.services import get_agent_service
from app.agent.models import (
    ChatRequest,
    GenerateImageRequest,
)

router = APIRouter(tags=["Agents"])
redis_service = RedisService()
logger = setup_logger("api.agents")


# ── Agent Endpoints ──────────────────────────────────────────

@router.get("/agents")
async def list_agents(language: str = "zh-CN", user_id: str = Depends(verify_token)):
    """获取可用的 Agent 列表"""
    service = get_agent_service()
    agents = service.get_all_agents(enabled_only=True, language=language)
    return {"agents": agents}


@router.get("/agents/{agent_id}")
async def get_agent(agent_id: str, language: str = "zh-CN", user_id: str = Depends(verify_token)):
    """获取 Agent 详情"""
    service = get_agent_service()
    agent = service.get_agent(agent_id, language=language)
    if not agent:
        raise HTTPException(status_code=404, detail="Agent not found")
    return agent


@router.post("/agents/{agent_id}/chat")
async def chat(agent_id: str, request: ChatRequest, user_id: str = Depends(verify_token)):
    """执行 AI 对话（支持流式）"""
    logger.info(f"Chat request for agent {agent_id}, conversation {request.conversation_id}")

    service = get_agent_service()
    agent = service.get_agent(agent_id, language=request.language)
    if not agent:
        raise HTTPException(status_code=404, detail="Agent not found")

    system_prompt = agent.get("system_prompt", "You are a helpful assistant.")
    messages = [{"role": "system", "content": system_prompt}]
    for msg in request.messages:
        messages.append({"role": msg.role, "content": msg.content})

    model = agent.get("model", "anthropic/claude-3.5-sonnet")
    max_tokens = agent.get("max_tokens", 4096)
    temperature = agent.get("temperature", 0.7)

    llm_service = get_llm_service()

    if request.stream:

        async def generate():
            yield f"data: {json.dumps({'type': 'start', 'agent_id': agent_id})}\n\n"
            try:
                full_content = ""
                async for token in llm_service.generate_stream(
                    model=model,
                    messages=messages,
                    temperature=temperature,
                    max_tokens=max_tokens,
                ):
                    full_content += token
                    yield f"data: {json.dumps({'type': 'token', 'content': token})}\n\n"
                yield f"data: {json.dumps({'type': 'done', 'content': full_content})}\n\n"
            except Exception as e:
                logger.error(f"LLM stream error: {type(e).__name__}: {str(e)}")
                yield f"data: {json.dumps({'type': 'error', 'message': str(e)})}\n\n"

        return StreamingResponse(generate(), media_type="text/event-stream")
    else:
        try:
            result = llm_service.generate(
                model=model,
                messages=messages,
                temperature=temperature,
                max_tokens=max_tokens,
            )
            return {
                "agent_id": agent_id,
                "conversation_id": request.conversation_id,
                "response": result["content"],
                "usage": result["usage"],
            }
        except Exception as e:
            logger.error(f"LLM error: {type(e).__name__}: {str(e)}")
            raise HTTPException(status_code=500, detail=f"LLM调用失败: {str(e)}")


@router.post("/agents/{agent_id}/generate_image")
async def generate_image(
    agent_id: str, request: GenerateImageRequest, user_id: str = Depends(verify_token)
):
    """异步图片生成"""
    logger.info(f"Image generation request for agent {agent_id}")

    service = get_agent_service()
    agent = service.get_agent(agent_id)
    if not agent:
        raise HTTPException(status_code=404, detail="Agent not found")

    image_model = agent.get("image_model", "google/gemini-2.0-flash-exp:free")

    try:
        llm_service = get_llm_service()
        result = llm_service.generate_image(
            model=image_model,
            prompt=request.prompt,
            style=request.style,
        )
        return {
            "agent_id": agent_id,
            "conversation_id": request.conversation_id,
            "status": "completed",
            "image_data": result.get("image_data"),
            "image_url": result.get("image_url"),
            "usage": result.get("usage"),
        }
    except Exception as e:
        logger.error(f"Image generation error: {type(e).__name__}: {str(e)}")
        raise HTTPException(status_code=500, detail=f"图像生成失败: {str(e)}")
