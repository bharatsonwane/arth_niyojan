from typing import Annotated

from fastapi import APIRouter, Depends

from app.api.dependencies import MainDb
from app.core.config import Settings, get_settings
from app.schemas.health import HealthResponse

router = APIRouter(tags=["health"])


@router.get("/health", response_model=HealthResponse)
def health(settings: Annotated[Settings, Depends(get_settings)]) -> HealthResponse:
    return HealthResponse(status="ok", app=settings.app_name, env=settings.app_env)


@router.get("/health/db")
def database_health(connection: MainDb) -> dict[str, str]:
    connection.execute("SELECT 1")
    return {"status": "ok"}
