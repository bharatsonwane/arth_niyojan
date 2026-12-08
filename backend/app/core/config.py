from functools import lru_cache

from pydantic import SecretStr
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    app_name: str = "Arth Niyojan"
    app_env: str = "dev"
    cors_origins: list[str] = ["http://localhost:5177"]

    db_host: str = "localhost"
    db_port: int = 5432
    db_name: str = "arth_niyojan"
    db_user: str = "postgres"
    db_password: SecretStr = SecretStr("")
    db_ssl_mode: str = "prefer"
    db_pool_max_connections: int = 10
    db_cron_pool_max_connections: int = 3
    db_pool_wait_timeout_ms: int = 20_000
    db_pool_statement_timeout_ms: int = 60_000
    db_pool_idle_in_transaction_timeout_ms: int = 60_000

    mongodb_uri: SecretStr = SecretStr("")

    seed_admin_email: str = ""
    seed_admin_password: SecretStr = SecretStr("")


@lru_cache
def get_settings() -> Settings:
    return Settings()
