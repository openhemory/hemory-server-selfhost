"""
Hemory Router Configuration
"""
import os
from pydantic import BaseModel
from pydantic_settings import BaseSettings


class RedisConfig(BaseModel):
    host: str = "localhost"
    port: int = 6379
    password: str | None = None
    db: int = 0
    tls: bool = False


class AzureStorageConfig(BaseModel):
    connection_string: str | None = None
    account_name: str | None = None
    account_key: str | None = None
    audio_container: str = "hemory-audio"
    transcripts_container: str = "hemory-transcripts"


class AzureSpeechConfig(BaseModel):
    key: str | None = None
    region: str = "eastasia"


class AzureConfig(BaseModel):
    storage: AzureStorageConfig = AzureStorageConfig()
    speech: AzureSpeechConfig = AzureSpeechConfig()


class SupabaseConfig(BaseModel):
    url: str | None = None
    service_key: str | None = None


class OpenRouterConfig(BaseModel):
    api_key: str | None = None
    base_url: str = "https://openrouter.ai/api/v1"


class Config(BaseSettings):
    token_secret: str = "your-secret-key-change-in-production"
    environment: str = "development"
    log_level: str = "INFO"
    cloud_provider: str = "azure"
    whitelist_enabled: bool = True
    
    # JWT 认证配置
    jwt_private_key: str = ""
    jwt_public_key: str = ""
    access_token_ttl: int = 900  # 15 分钟
    refresh_token_ttl: int = 2592000  # 30 天
    
    # Apple 认证配置
    apple_bundle_id: str = "com.hemory.app"
    apple_pass_through: bool = False
    auth_whitelist_enabled: bool = False
    login_mock: bool = False  # 开发模式：跳过 Apple 验证，使用 /auth/dev-login
    
    redis: RedisConfig = RedisConfig()
    azure: AzureConfig = AzureConfig()
    supabase: SupabaseConfig = SupabaseConfig()
    openrouter: OpenRouterConfig = OpenRouterConfig()

    class Config:
        env_prefix = ""
        env_nested_delimiter = "__"


_config: Config | None = None


def load_config() -> Config:
    global _config
    if _config is None:
        # JWT 密钥：环境变量中 \n 需要还原为真实换行
        jwt_private_key = os.getenv("JWT_PRIVATE_KEY", "").replace("\\n", "\n")
        jwt_public_key = os.getenv("JWT_PUBLIC_KEY", "").replace("\\n", "\n")
        
        _config = Config(
            token_secret=os.getenv("TOKEN_SECRET", "dev-secret"),
            environment=os.getenv("ENVIRONMENT", "development"),
            log_level=os.getenv("LOG_LEVEL", "INFO"),
            cloud_provider=os.getenv("CLOUD_PROVIDER", "azure"),
            whitelist_enabled=os.getenv("WHITELIST_ENABLED", "true").lower() == "true",
            # JWT 认证
            jwt_private_key=jwt_private_key,
            jwt_public_key=jwt_public_key,
            access_token_ttl=int(os.getenv("ACCESS_TOKEN_TTL", "900")),
            refresh_token_ttl=int(os.getenv("REFRESH_TOKEN_TTL", "2592000")),
            # Apple 认证
            apple_bundle_id=os.getenv("APPLE_BUNDLE_ID", "com.hemory.app"),
            apple_pass_through=os.getenv("APPLE_PASS_THROUGH", "false").lower() == "true",
            auth_whitelist_enabled=os.getenv("AUTH_WHITELIST_ENABLED", "false").lower() == "true",
            login_mock=os.getenv("LOGIN_MOCK", "false").lower() == "true",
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
