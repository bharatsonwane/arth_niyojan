# Arth Niyojan — Backend

[← Project README](../README.md)

**Arth Niyojan** (this app) manages **personal finance**. Company finance will
be handled by a separate app, **Arth Prabandhan**.

FastAPI application. Requires Python 3.14 and PostgreSQL 14 or later.

## Getting started

Run these from `backend/`.

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements-dev.txt
cp .env.example .env
```

In `.env`, set `DB_USER`, `DB_PASSWORD` and `SEED_ADMIN_PASSWORD`. The database
user must be a superuser. Then create the database and start the API:

```bash
createdb arth_niyojan
python -m app.database.management.db_migrate
python -m app.database.seed.main_seed
python -m app.database.seed.tenant_seed
uvicorn app.main:app --reload --port 5100
```

- API docs: http://localhost:5100/api/docs
- Health check: http://localhost:5100/api/health
- Database check: http://localhost:5100/api/health/db

## Checks

```bash
pytest
ruff check .
ruff format --check .
```

## Documentation

- [Folder structure](./docs/folder-structure.md)
- [Database and migrations](./docs/database.md)
- [Infra tooling](./infra/README.md)
