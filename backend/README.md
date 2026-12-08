# Arth Niyojan — Backend

FastAPI application. Requires Python 3.14.

## Getting started

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements-dev.txt
cp .env.example .env
uvicorn app.main:app --reload --port 5100
```

- API docs: http://localhost:5100/api/docs
- Health check: http://localhost:5100/api/health

## Database

See [docs/database.md](./docs/database.md).

## Checks

```bash
pytest
ruff check .
ruff format --check .
```

## Layout

See [docs/folder-structure.md](./docs/folder-structure.md).
