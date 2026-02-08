"""
Agent Service - Agent 配置管理
"""
import os
import yaml
from pathlib import Path
from typing import List, Dict, Any
from pydantic import BaseModel

from app.shared.logger import setup_logger

logger = setup_logger("services.agent")


class AgentParameters(BaseModel):
    temperature: float = 0.7
    max_tokens: int = 2000
    top_p: float = 0.9


class AgentConfig(BaseModel):
    id: str
    name: str
    version: str
    category: str
    enabled: bool = True
    description: str = ""
    default_model: str
    alternative_models: list[str]
    system_prompt: str | None = None
    user_prompt_template: str | None = None
    output_format: str | None = None
    parameters: AgentParameters

    def __init__(self, **data):
        if 'alternative_models' not in data:
            data['alternative_models'] = []
        if 'parameters' not in data:
            data['parameters'] = AgentParameters()
        super().__init__(**data)


class AgentService:
    def __init__(self, agents_dir: str = "agents"):
        self.agents_dir = Path(agents_dir)
        self._cache: Dict[str, AgentConfig] = {}
        logger.info(f"Initializing AgentService with directory: {agents_dir}")
        self._load_all_agents()

    def _load_all_agents(self):
        if not self.agents_dir.exists():
            self.agents_dir.mkdir(parents=True, exist_ok=True)
            return
        
        for yml_file in self.agents_dir.glob("*.yml"):
            agent_id = yml_file.stem
            if agent_id == "config":
                continue
            try:
                config = self._load_agent_config(agent_id, yml_file)
                self._cache[agent_id] = config
                logger.info(f"Loaded agent: {agent_id}")
            except Exception as e:
                logger.error(f"Failed to load agent {agent_id}: {e}")

    def _load_agent_config(self, agent_id: str, yml_file: Path) -> AgentConfig:
        with open(yml_file, 'r', encoding='utf-8') as f:
            data = yaml.safe_load(f)
        
        md_file = self.agents_dir / f"{agent_id}.md"
        description = ""
        if md_file.exists():
            with open(md_file, 'r', encoding='utf-8') as f:
                description = f.read()
        
        return AgentConfig(
            id=agent_id,
            name=data.get('name', agent_id),
            version=data.get('version', '1.0'),
            category=data.get('category', 'general'),
            enabled=data.get('enabled', True),
            description=description,
            default_model=data.get('default_model', 'openai/gpt-4o-mini'),
            alternative_models=data.get('alternative_models', []),
            system_prompt=data.get('system_prompt'),
            user_prompt_template=data.get('user_prompt_template'),
            output_format=data.get('output_format'),
            parameters=AgentParameters(**data.get('parameters', {}))
        )

    def get_all_agents(self, enabled_only: bool = True, language: str = "en") -> List[Dict[str, Any]]:
        agents = []
        for agent_id, config in self._cache.items():
            if enabled_only and not config.enabled:
                continue
            agents.append({
                "id": config.id,
                "name": config.name,
                "category": config.category,
                "version": config.version,
                "enabled": config.enabled,
                "default_model": config.default_model
            })
        return agents

    def get_agent(self, agent_id: str, language: str = "en") -> AgentConfig | None:
        return self._cache.get(agent_id)

    def reload_agents(self):
        self._cache.clear()
        self._load_all_agents()


_agent_service: AgentService | None = None


def get_agent_service() -> AgentService:
    global _agent_service
    if _agent_service is None:
        _agent_service = AgentService()
    return _agent_service
