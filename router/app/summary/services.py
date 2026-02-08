"""
Summary Domain Services
"""
import json

from app.shared.llm import get_llm_service
from app.shared.logger import setup_logger

logger = setup_logger("services.summary")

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

MAX_INPUT_CHARS = 8000  # 约 2000 tokens


def truncate_text(text: str) -> str:
    """智能截取：如果文本过长，取首尾部分"""
    if len(text) <= MAX_INPUT_CHARS:
        return text
    half = MAX_INPUT_CHARS // 2
    truncated = text[:half] + "\n\n...[中间内容省略]...\n\n" + text[-half:]
    logger.info(f"Text truncated: {len(text)} -> {len(truncated)}")
    return truncated


def parse_llm_json(content: str) -> dict:
    """解析 LLM 返回的 JSON 响应"""
    try:
        if "```json" in content:
            json_str = content.split("```json")[1].split("```")[0].strip()
        elif "```" in content:
            json_str = content.split("```")[1].split("```")[0].strip()
        else:
            json_str = content.strip()
        return json.loads(json_str)
    except (json.JSONDecodeError, IndexError):
        return {}


def generate_summary(text: str, language: str = "zh-CN", model: str = "anthropic/claude-3.5-sonnet") -> dict:
    """
    生成文本摘要
    
    Args:
        text: 转录文本
        language: 输出语言
        model: LLM 模型名称
        
    Returns:
        包含 summary, model, tags, category, usage 的字典
    """
    text = truncate_text(text)
    system_prompt = SUMMARY_SYSTEM_PROMPT_ZH if language.startswith("zh") else SUMMARY_SYSTEM_PROMPT_EN

    messages = [
        {"role": "system", "content": system_prompt},
        {"role": "user", "content": f"请为以下转录文本生成摘要：\n\n{text}"}
    ]

    llm_service = get_llm_service()
    result = llm_service.generate(
        model=model,
        messages=messages,
        temperature=0.3,
        max_tokens=1000
    )

    content = result["content"]
    parsed = parse_llm_json(content)

    return {
        "summary": parsed.get("summary", content[:200]),
        "model": model,  # 返回使用的模型名称
        "tags": parsed.get("tags", []),
        "category": parsed.get("category", "未知"),
        "usage": result["usage"]
    }
