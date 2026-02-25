"""
Hemory Router Configuration
"""
import os
import re
from pathlib import Path
from typing import Any

import yaml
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
    apple_bundle_id: str = "com.hemory.app,com.hemory.app.watch"  # 支持逗号分隔多个 Bundle ID
    apple_pass_through: bool = False
    auth_whitelist_enabled: bool = False
    login_mock: bool = False  # 开发模式：跳过 Apple 验证，使用 /auth/dev-login
    
    # Vault 地址发现
    default_vault_url: str = "https://hemory.net"
    
    # Router 公网地址（用于构造反向代理 URL）
    router_public_url: str = "https://hemory.net"
    
    # Service token（用于 Vault 回调验证）
    service_token: str = ""
    
    # 显式开关：允许 Vault 注册跳过 SERVICE_TOKEN 校验（仅本地开发用）
    vault_register_no_auth: bool = False
    
    # Binding 持久化
    binding_db_path: str = "./data/bindings.db"
    
    # Status Dashboard 配置
    vault_health_url: str = "http://localhost:8034/health"
    worker_health_url: str = "http://localhost:8035/health"
    status_check_timeout: int = 3  # 秒
    
    @property
    def apple_bundle_ids(self) -> list[str]:
        """返回所有允许的 Apple Bundle ID 列表"""
        bundle_ids = [bid.strip() for bid in self.apple_bundle_id.split(",") if bid.strip()]
        if not bundle_ids:
            raise ValueError("APPLE_BUNDLE_ID must contain at least one valid Bundle ID")
        return bundle_ids
    
    redis: RedisConfig = RedisConfig()
    azure: AzureConfig = AzureConfig()
    supabase: SupabaseConfig = SupabaseConfig()
    openrouter: OpenRouterConfig = OpenRouterConfig()

    class Config:
        env_prefix = ""
        env_nested_delimiter = "__"


_config: Config | None = None


def _resolve_env_vars(value: Any) -> Any:
    """解析 YAML 值中的 ${VAR} 占位符，替换为环境变量"""
    if isinstance(value, str):
        def _replace(match):
            var_name = match.group(1)
            return os.getenv(var_name, "")
        return re.sub(r"\$\{(\w+)}", _replace, value)
    return value


def _load_yaml_config() -> dict:
    """读取 config.yaml 文件"""
    # 从项目根目录（router/）查找 config.yaml
    config_path = Path(__file__).resolve().parent.parent.parent / "config.yaml"
    if not config_path.exists():
        return {}
    with open(config_path, "r", encoding="utf-8") as f:
        data = yaml.safe_load(f) or {}
    return data


def _yaml_to_config_kwargs(yaml_data: dict) -> dict:
    """将 config.yaml 的嵌套结构映射为 Config 构造参数"""
    kwargs: dict[str, Any] = {}

    # ── 顶层字段 ──
    cloud = yaml_data.get("cloud", {})
    if "default_provider" in cloud:
        kwargs["cloud_provider"] = _resolve_env_vars(cloud["default_provider"])

    # ── auth ──
    auth = yaml_data.get("auth", {})
    if "enable_whitelist" in auth:
        kwargs["auth_whitelist_enabled"] = auth["enable_whitelist"]
    if "login_mock" in auth:
        kwargs["login_mock"] = auth["login_mock"]
    if "token_ttl" in auth:
        kwargs["refresh_token_ttl"] = auth["token_ttl"]
    if "token_secret" in auth:
        kwargs["token_secret"] = _resolve_env_vars(auth["token_secret"])
    if "default_vault_url" in auth:
        kwargs["default_vault_url"] = _resolve_env_vars(auth["default_vault_url"])
    if "service_token" in auth:
        kwargs["service_token"] = _resolve_env_vars(auth["service_token"])

    # ── redis ──
    redis_cfg = yaml_data.get("redis", {})
    if redis_cfg:
        kwargs["redis"] = RedisConfig(
            host=_resolve_env_vars(redis_cfg.get("host", "localhost")),
            port=int(redis_cfg.get("port", 6379)),
            password=_resolve_env_vars(redis_cfg.get("password", "")) or None,
            db=int(redis_cfg.get("db", 0)),
            tls=redis_cfg.get("tls", False),
        )

    # ── azure ──
    azure_cfg = yaml_data.get("azure", {})
    if azure_cfg:
        storage_cfg = azure_cfg.get("storage", {})
        speech_cfg = azure_cfg.get("speech", {})
        kwargs["azure"] = AzureConfig(
            storage=AzureStorageConfig(
                account_name=_resolve_env_vars(storage_cfg.get("account_name", "")),
                account_key=_resolve_env_vars(storage_cfg.get("account_key", "")) or None,
                audio_container=storage_cfg.get("container_name", "hemory-audio"),
                transcripts_container=storage_cfg.get("transcripts_container", "hemory-transcripts"),
            ),
            speech=AzureSpeechConfig(
                key=_resolve_env_vars(speech_cfg.get("subscription_key", "")) or None,
                region=_resolve_env_vars(speech_cfg.get("region", "eastasia")),
            ),
        )

    # ── llm / openrouter ──
    llm_cfg = yaml_data.get("llm", {})
    if llm_cfg:
        kwargs["openrouter"] = OpenRouterConfig(
            api_key=_resolve_env_vars(llm_cfg.get("api_key", "")) or None,
            base_url=_resolve_env_vars(llm_cfg.get("base_url", "https://openrouter.ai/api/v1")),
        )

    return kwargs


def load_config() -> Config:
    global _config
    if _config is None:
        # 1. 读取 config.yaml 作为基础配置
        yaml_data = _load_yaml_config()
        yaml_kwargs = _yaml_to_config_kwargs(yaml_data)

        # 2. 环境变量覆盖（env var 优先于 yaml）
        def env(key: str, default: Any = None) -> Any:
            """获取环境变量，未设置时返回 yaml 值或 default"""
            val = os.getenv(key)
            if val is not None:
                return val
            return default

        # JWT 密钥：环境变量中 \n 需要还原为真实换行
        jwt_private_key = env("JWT_PRIVATE_KEY", "")
        if isinstance(jwt_private_key, str):
            jwt_private_key = jwt_private_key.replace("\\n", "\n")
        jwt_public_key = env("JWT_PUBLIC_KEY", "")
        if isinstance(jwt_public_key, str):
            jwt_public_key = jwt_public_key.replace("\\n", "\n")

        # 顶层标量字段：env var > yaml > default
        token_secret = env("TOKEN_SECRET") or yaml_kwargs.get("token_secret", "dev-secret")
        environment = env("ENVIRONMENT", yaml_kwargs.get("environment", "development"))
        log_level = env("LOG_LEVEL", yaml_kwargs.get("log_level", "INFO"))
        cloud_provider = env("CLOUD_PROVIDER", yaml_kwargs.get("cloud_provider", "azure"))

        whitelist_env = os.getenv("WHITELIST_ENABLED")
        whitelist_enabled = (
            whitelist_env.lower() == "true" if whitelist_env is not None
            else yaml_kwargs.get("whitelist_enabled", True)
        )

        access_token_ttl = int(env("ACCESS_TOKEN_TTL", yaml_kwargs.get("access_token_ttl", 900)))
        refresh_token_ttl = int(env("REFRESH_TOKEN_TTL", yaml_kwargs.get("refresh_token_ttl", 2592000)))

        apple_bundle_id = env("APPLE_BUNDLE_ID", yaml_kwargs.get("apple_bundle_id", "com.hemory.app,com.hemory.app.watch"))

        apple_pass_env = os.getenv("APPLE_PASS_THROUGH")
        apple_pass_through = (
            apple_pass_env.lower() == "true" if apple_pass_env is not None
            else yaml_kwargs.get("apple_pass_through", False)
        )

        auth_wl_env = os.getenv("AUTH_WHITELIST_ENABLED")
        auth_whitelist_enabled = (
            auth_wl_env.lower() == "true" if auth_wl_env is not None
            else yaml_kwargs.get("auth_whitelist_enabled", False)
        )

        login_mock_env = os.getenv("LOGIN_MOCK")
        login_mock = (
            login_mock_env.lower() == "true" if login_mock_env is not None
            else yaml_kwargs.get("login_mock", False)
        )

        default_vault_url = env("DEFAULT_VAULT_URL", yaml_kwargs.get("default_vault_url", "https://hemory.net"))
        router_public_url = env("ROUTER_PUBLIC_URL", yaml_kwargs.get("router_public_url", "https://hemory.net"))
        service_token = env("SERVICE_TOKEN", yaml_kwargs.get("service_token", ""))
        
        vault_register_no_auth_env = os.getenv("VAULT_REGISTER_NO_AUTH")
        vault_register_no_auth = (
            vault_register_no_auth_env.lower() == "true" if vault_register_no_auth_env is not None
            else yaml_kwargs.get("vault_register_no_auth", False)
        )

        # Binding 持久化
        binding_db_path = env("BINDING_DB_PATH", yaml_kwargs.get("binding_db_path", "./data/bindings.db"))

        # Status Dashboard 配置
        vault_health_url = env("VAULT_HEALTH_URL", "http://localhost:8034/health")
        worker_health_url = env("WORKER_HEALTH_URL", "http://localhost:8035/health")
        status_check_timeout = int(env("STATUS_CHECK_TIMEOUT", 3))

        # ── 嵌套配置：env var > yaml > default ──

        # Redis
        yaml_redis = yaml_kwargs.get("redis", RedisConfig())
        redis = RedisConfig(
            host=env("REDIS_HOST", yaml_redis.host if isinstance(yaml_redis, RedisConfig) else "localhost"),
            port=int(env("REDIS_PORT", yaml_redis.port if isinstance(yaml_redis, RedisConfig) else 6379)),
            password=env("REDIS_PASSWORD", yaml_redis.password if isinstance(yaml_redis, RedisConfig) else None),
            db=int(env("REDIS_DB", yaml_redis.db if isinstance(yaml_redis, RedisConfig) else 0)),
            tls=(
                os.getenv("REDIS_TLS", "").lower() == "true" if os.getenv("REDIS_TLS") is not None
                else (yaml_redis.tls if isinstance(yaml_redis, RedisConfig) else False)
            ),
        )

        # Azure
        yaml_azure = yaml_kwargs.get("azure", AzureConfig())
        if isinstance(yaml_azure, AzureConfig):
            y_storage = yaml_azure.storage
            y_speech = yaml_azure.speech
        else:
            y_storage = AzureStorageConfig()
            y_speech = AzureSpeechConfig()

        azure = AzureConfig(
            storage=AzureStorageConfig(
                connection_string=env("AZURE_STORAGE_CONNECTION_STRING", y_storage.connection_string),
                account_name=env("AZURE_STORAGE_ACCOUNT_NAME", y_storage.account_name),
                account_key=env("AZURE_STORAGE_ACCOUNT_KEY", y_storage.account_key),
                audio_container=env("AZURE_AUDIO_CONTAINER", y_storage.audio_container),
                transcripts_container=env("AZURE_TRANSCRIPTS_CONTAINER", y_storage.transcripts_container),
            ),
            speech=AzureSpeechConfig(
                key=env("AZURE_SPEECH_KEY", y_speech.key),
                region=env("AZURE_SPEECH_REGION", y_speech.region),
            ),
        )

        # Supabase（yaml 中暂无，仅 env）
        supabase = SupabaseConfig(
            url=env("SUPABASE_URL"),
            service_key=env("SUPABASE_SERVICE_ROLE_KEY"),
        )

        # OpenRouter / LLM
        yaml_openrouter = yaml_kwargs.get("openrouter", OpenRouterConfig())
        if isinstance(yaml_openrouter, OpenRouterConfig):
            y_or = yaml_openrouter
        else:
            y_or = OpenRouterConfig()

        openrouter = OpenRouterConfig(
            api_key=env("OPENROUTER_API_KEY", y_or.api_key),
            base_url=env("OPENROUTER_BASE_URL", y_or.base_url),
        )

        _config = Config(
            token_secret=token_secret,
            environment=environment,
            log_level=log_level,
            cloud_provider=cloud_provider,
            whitelist_enabled=whitelist_enabled,
            jwt_private_key=jwt_private_key,
            jwt_public_key=jwt_public_key,
            access_token_ttl=access_token_ttl,
            refresh_token_ttl=refresh_token_ttl,
            apple_bundle_id=apple_bundle_id,
            apple_pass_through=apple_pass_through,
            auth_whitelist_enabled=auth_whitelist_enabled,
            login_mock=login_mock,
            default_vault_url=default_vault_url,
            router_public_url=router_public_url,
            service_token=service_token,
            vault_register_no_auth=vault_register_no_auth,
            binding_db_path=binding_db_path,
            vault_health_url=vault_health_url,
            worker_health_url=worker_health_url,
            status_check_timeout=status_check_timeout,
            redis=redis,
            azure=azure,
            supabase=supabase,
            openrouter=openrouter,
        )
    return _config


def get_config() -> Config:
    return load_config()
