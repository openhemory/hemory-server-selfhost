"""
Voiceprint Service - 声纹管理服务
"""
import time
import uuid
from typing import Optional, List, Dict, Any

from app.config import get_config
from app.utils.logger import setup_logger

logger = setup_logger("services.voiceprint")

# 默认配置
DEFAULT_THRESHOLD = 0.78
DEFAULT_MARGIN = 0.05
DEFAULT_TOP_K = 5
EMBEDDING_DIM = 256


class VoiceprintService:
    """声纹管理服务"""
    
    def __init__(self):
        self.config = get_config()
        self._supabase_client = None
        logger.info("VoiceprintService initialized")
    
    @property
    def supabase(self):
        if self._supabase_client is None:
            from supabase import create_client
            if self.config.supabase.url and self.config.supabase.service_key:
                self._supabase_client = create_client(
                    self.config.supabase.url,
                    self.config.supabase.service_key
                )
        return self._supabase_client

    async def create_user(self, tenant_id: str, external_user_id: Optional[str] = None, 
                          name: Optional[str] = None) -> Dict[str, Any]:
        """创建声纹用户"""
        user_id = str(uuid.uuid4())
        now_ms = int(time.time() * 1000)
        
        user_data = {
            "user_id": user_id,
            "tenant_id": tenant_id,
            "status": "active",
            "created_at": now_ms,
            "updated_at": now_ms
        }
        if external_user_id:
            user_data["external_user_id"] = external_user_id
        if name:
            user_data["name"] = name
        
        if self.supabase:
            self.supabase.table("voiceprint_users").insert(user_data).execute()
        
        logger.info(f"Created voiceprint user: {user_id}")
        return user_data

    async def get_user(self, user_id: str) -> Optional[Dict[str, Any]]:
        """获取用户详情"""
        if not self.supabase:
            return None
        result = self.supabase.table("voiceprint_users").select("*").eq("user_id", user_id).execute()
        return result.data[0] if result.data else None

    async def create_voiceprint(self, user_id: str, tenant_id: str, gender: str = "he",
                                 label: Optional[str] = None, description: Optional[str] = None) -> Dict[str, Any]:
        """创建声纹档案"""
        voiceprint_id = str(uuid.uuid4())
        now_ms = int(time.time() * 1000)
        
        if not label:
            prefix = "He" if gender == "he" else "Her"
            label = f"{prefix}_{voiceprint_id[:4]}"
        
        vp_data = {
            "voiceprint_id": voiceprint_id,
            "user_id": user_id,
            "tenant_id": tenant_id,
            "label": label,
            "status": "active",
            "samples_count": 0,
            "created_at": now_ms,
            "updated_at": now_ms
        }
        if description:
            vp_data["description"] = description
        
        if self.supabase:
            self.supabase.table("voiceprints").insert(vp_data).execute()
        
        logger.info(f"Created voiceprint: {voiceprint_id}")
        return vp_data

    async def get_voiceprint(self, voiceprint_id: str) -> Optional[Dict[str, Any]]:
        """获取声纹详情"""
        if not self.supabase:
            return None
        result = self.supabase.table("voiceprints").select("*").eq("voiceprint_id", voiceprint_id).execute()
        return result.data[0] if result.data else None

    async def update_voiceprint(self, voiceprint_id: str, tenant_id: str,
                                 label: Optional[str] = None, status: Optional[str] = None) -> Optional[Dict[str, Any]]:
        """更新声纹"""
        vp = await self.get_voiceprint(voiceprint_id)
        if not vp or vp.get("tenant_id") != tenant_id:
            return None
        
        updates = {"updated_at": int(time.time() * 1000)}
        if label:
            updates["label"] = label
        if status:
            updates["status"] = status
        
        if self.supabase:
            self.supabase.table("voiceprints").update(updates).eq("voiceprint_id", voiceprint_id).execute()
        
        return await self.get_voiceprint(voiceprint_id)

    async def delete_voiceprint(self, voiceprint_id: str, tenant_id: str) -> bool:
        """删除声纹（软删除）"""
        result = await self.update_voiceprint(voiceprint_id, tenant_id, status="deleted")
        return result is not None

    async def enroll_embedding(self, voiceprint_id: str, tenant_id: str, 
                                embedding: List[float], update_mode: str = "append") -> tuple:
        """注册单个 embedding"""
        return await self.enroll_embeddings(voiceprint_id, tenant_id, [embedding], update_mode)

    async def enroll_embeddings(self, voiceprint_id: str, tenant_id: str,
                                 embeddings: List[List[float]], update_mode: str = "append") -> tuple:
        """批量注册 embeddings"""
        vp = await self.get_voiceprint(voiceprint_id)
        if not vp:
            raise ValueError(f"Voiceprint not found: {voiceprint_id}")
        
        # 验证维度
        for emb in embeddings:
            if len(emb) != EMBEDDING_DIM:
                raise ValueError(f"Invalid embedding dimension: {len(emb)}, expected {EMBEDDING_DIM}")
        
        # 存储到向量数据库
        if self.supabase:
            for emb in embeddings:
                self.supabase.table("voiceprint_embeddings").insert({
                    "voiceprint_id": voiceprint_id,
                    "tenant_id": tenant_id,
                    "embedding": emb
                }).execute()
        
        samples_count = len(embeddings)
        logger.info(f"Enrolled {samples_count} embeddings to {voiceprint_id}")
        return samples_count, EMBEDDING_DIM

    async def search_embedding(self, tenant_id: str, embedding: List[float], top_k: int = 5,
                                threshold: float = 0.78, margin: float = 0.05,
                                return_candidates: bool = False) -> Dict[str, Any]:
        """1:N 声纹检索"""
        # 使用 pgvector 进行相似度搜索
        result = {"tenant_id": tenant_id, "result": {"decision": "NO_MATCH"}}
        
        if self.supabase:
            # 调用 Supabase RPC 函数进行向量搜索
            search_result = self.supabase.rpc("match_voiceprint", {
                "query_embedding": embedding,
                "match_tenant_id": tenant_id,
                "match_threshold": threshold,
                "match_count": top_k
            }).execute()
            
            if search_result.data:
                top_match = search_result.data[0]
                score = top_match.get("similarity", 0)
                second_score = search_result.data[1].get("similarity", 0) if len(search_result.data) > 1 else 0
                
                if score >= threshold and (score - second_score) >= margin:
                    result["result"] = {
                        "decision": "MATCH",
                        "voiceprint_id": top_match.get("voiceprint_id"),
                        "label": top_match.get("label"),
                        "score": score,
                        "second_score": second_score
                    }
                
                if return_candidates:
                    result["candidates"] = search_result.data
        
        return result


_voiceprint_service: Optional[VoiceprintService] = None


def get_voiceprint_service() -> VoiceprintService:
    global _voiceprint_service
    if _voiceprint_service is None:
        _voiceprint_service = VoiceprintService()
    return _voiceprint_service
