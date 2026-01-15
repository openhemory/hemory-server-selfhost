"""
Summary API - 文本摘要生成
"""
from fastapi import APIRouter, HTTPException, Depends
from pydantic import BaseModel, Field
from typing import Optional, List

from app.auth.middleware import verify_token
from app.services.llm_service import get_llm_service
from app.utils.logger import setup_logger

router = APIRouter(prefix="/summary", tags=["Summary"])
logger = setup_logger("api.summary")


class SummaryRequest(BaseModel):
    text: str = Field(..., description="转录文本内容")
    segment_duration_seconds: Optional[int] = Field(180, description="片段时长(秒)")
    max_length: Optional[int] = Field(200, description="摘要最大字数")
    language: str = Field("zh-CN", description="输出语言")


class SummaryResponse(BaseModel):
    summary: str
    tags: List[str]
    category: str
    usage: dict


# 摘要生成的系统提示
SUMMARY_SYSTEM_PROMPT_ZH = """你是一个专业的会议/对话摘要助手。请根据提供的转录文本生成简洁的摘要。

要求：
1. 摘要不超过200字
2. 提取3-5个关键标签
3. 识别对话类型（会议、访谈、讲座、闲聊、电话等）
4. 使用中文输出

输出格式（JSON）：
{
  "summary": "摘要内容",
  "tags": ["标签1", "标签2", "标签3"],
  "category": "对话类型"
}"""

SUMMARY_SYSTEM_PROMPT_EN = """You are a professional meeting/conversation summarization assistant. Generate a concise summary based on the provided transcript.

Requirements:
1. Summary should not exceed 200 words
2. Extract 3-5 key tags
3. Identify conversation type (meeting, interview, lecture, chat, phone call, etc.)
4. Output in English

Output format (JSON):
{
  "summary": "Summary content",
  "tags": ["tag1", "tag2", "tag3"],
  "category": "conversation type"
}"""


@router.post("", response_model=SummaryResponse)
async def generate_summary(request: SummaryRequest, user_id: str = Depends(verify_token)):
    """
    生成文本摘要 (P0: SU-001, SU-002)
    - 生成 ≤200 字摘要
    - 自动识别对话类型和标签
    """
    logger.info(f"Summary request: text_len={len(request.text)}, lang={request.language}")
    
    # 智能截取：如果文本过长，取首尾部分
    text = request.text
    max_input_chars = 8000  # 约2000 tokens
    if len(text) > max_input_chars:
        # 取前4000字 + 后4000字
        half = max_input_chars // 2
        text = text[:half] + "\n\n...[中间内容省略]...\n\n" + text[-half:]
        logger.info(f"Text truncated: {len(request.text)} -> {len(text)}")
    
    # 选择系统提示
    system_prompt = SUMMARY_SYSTEM_PROMPT_ZH if request.language.startswith("zh") else SUMMARY_SYSTEM_PROMPT_EN
    
    messages = [
        {"role": "system", "content": system_prompt},
        {"role": "user", "content": f"请为以下转录文本生成摘要：\n\n{text}"}
    ]
    
    try:
        llm_service = get_llm_service()
        result = llm_service.generate(
            model="anthropic/claude-3.5-sonnet",
            messages=messages,
            temperature=0.3,
            max_tokens=1000
        )
        
        content = result["content"]
        
        # 解析JSON响应
        import json
        try:
            # 尝试提取JSON
            if "```json" in content:
                json_str = content.split("```json")[1].split("```")[0].strip()
            elif "```" in content:
                json_str = content.split("```")[1].split("```")[0].strip()
            else:
                json_str = content.strip()
            
            parsed = json.loads(json_str)
            summary = parsed.get("summary", content[:200])
            tags = parsed.get("tags", [])
            category = parsed.get("category", "未知")
        except (json.JSONDecodeError, IndexError):
            # 解析失败，使用原始内容
            summary = content[:200]
            tags = []
            category = "未知"
        
        return SummaryResponse(
            summary=summary,
            tags=tags,
            category=category,
            usage=result["usage"]
        )
        
    except Exception as e:
        logger.error(f"Summary generation error: {type(e).__name__}: {str(e)}")
        raise HTTPException(status_code=500, detail=f"摘要生成失败: {str(e)}")
