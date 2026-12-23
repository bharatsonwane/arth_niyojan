# =========================
# Stage 1: Base (shared)
# =========================
FROM python:3.14-slim AS base

# uv installs the packages from uv.lock (pinned: change the tag to upgrade it)
COPY --from=ghcr.io/astral-sh/uv:0.13.15 /uv /uvx /bin/

ENV PYTHONDONTWRITEBYTECODE=1 \
  PYTHONUNBUFFERED=1 \
  UV_LINK_MODE=copy \
  UV_PROJECT_ENVIRONMENT=/opt/venv \
  PATH="/opt/venv/bin:$PATH"

WORKDIR /app


# =========================
# Stage 2: Local Development
# =========================
FROM base AS localdev

# The virtual environment lives in /opt/venv, so mounting the source over /app
# (see docker-compose.yml) does not hide it.
COPY pyproject.toml uv.lock ./
RUN uv sync --frozen

COPY . .

EXPOSE 8000

CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--reload"]


# =========================
# Stage 3: Production
# =========================
FROM base AS prod

# Only the packages the app needs: no pytest or ruff
COPY pyproject.toml uv.lock ./
RUN uv sync --frozen --no-dev

COPY app ./app

RUN useradd --system --no-create-home appuser
USER appuser

EXPOSE 8000

CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
