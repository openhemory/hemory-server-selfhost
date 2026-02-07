"""
Hemory Router Configuration
"""
import os
from typing import Optional
from pydantic import BaseModel
from pydantic_settings import BaseSettings


class RedisConfig(BaseModel):
    host: str = "localhost"
    port: int = 6379
    password: Optional[str] = None
    db: int = 0
    tls: bool = False


class AzureStorageConfig(BaseModel):
    connection_string: Optional[str] = None
    account_name: Optional[str] = None
    account_key: Optional[str] = None
    audio_container: str = "hemory-audio"
    transcripts_container: str = "hemory-transcripts"


class AzureSpeechConfig(BaseModel):
    key: Optional[str] = None
    region: str = "eastasia"


class AzureConfig(BaseModel):
    storage: AzureStorageConfig = AzureStorageConfig()
    speech: AzureSpeechConfig = AzureSpeechConfig()


class SupabaseConfig(BaseModel):
    url: Optional[str] = None
    service_key: Optional[str] = None


class OpenRouterConfig(BaseModel):
    api_key: Optional[str] = None
    base_url: str = "https://openrouter.ai/api/v1"


class Config(BaseSettings):
    token_secret: str = "your-secret-key-change-in-production"
    environment: str = "development"
    log_level: str = "INFO"
    cloud_provider: str = "azure"
    whitelist_enabled: bool = True
    
    redis: RedisConfig = RedisConfig()
    azure: AzureConfig = AzureConfig()
    supabase: SupabaseConfig = SupabaseConfig()
    openrouter: OpenRouterConfig = OpenRouterConfig()

    class Config:
        env_prefix = ""
        env_nested_delimiter = "__"


_config: Optional[Config] = None


def load_config() -> Config:
    global _config
    if _config is None:
        _config = Config(
            token_secret=os.getenv("TOKEN_SECRET", "dev-secret"),
            environment=os.getenv("ENVIRONMENT", "development"),
            log_level=os.getenv("LOG_LEVEL", "INFO"),
            cloud_provider=os.getenv("CLOUD_PROVIDER", "azure"),
            whitelist_enabled=os.getenv("WHITELIST_ENABLED", "true").lower() == "true",
            redis=RedisConfig(
                host=os.getenv("REDIS_HOST", "localhost"),
                port=int(os.getenv("REDIS_PORT", "6379")),
                password=os.getenv("REDIS_PASSWORD"),
                db=int(os.getenv("REDIS_DB", "0")),
                tls=os.getenv("REDIS_TLS", "false").lower() == "true"
            ),
            azure=AzureConfig(
                storage=AzureStorageConfig(
                    connection_string=os.getenv("AZURE_STORAGE_CONNECTION_STRING"),
                    account_name=os.getenv("AZURE_STORAGE_ACCOUNT_NAME"),
                    account_key=os.getenv("AZURE_STORAGE_ACCOUNT_KEY"),
                    audio_container=os.getenv("AZURE_AUDIO_CONTAINER", "hemory-audio"),
                    transcripts_container=os.getenv("AZURE_TRANSCRIPTS_CONTAINER", "hemory-transcripts")
                ),
                speech=AzureSpeechConfig(
                    key=os.getenv("AZURE_SPEECH_KEY"),
                    region=os.getenv("AZURE_SPEECH_REGION", "eastasia")
                )
            ),
            supabase=SupabaseConfig(
                url=os.getenv("SUPABASE_URL"),
                service_key=os.getenv("SUPABASE_SERVICE_ROLE_KEY")
            ),
            openrouter=OpenRouterConfig(
                api_key=os.getenv("OPENROUTER_API_KEY"),
                base_url=os.getenv("OPENROUTER_BASE_URL", "https://openrouter.ai/api/v1")
            )
        )
    return _config


def get_config() -> Config:
    return load_config()
