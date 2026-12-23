# Getting started

Set up each app once, then start them in separate terminals.

## python_api

The database currently lives here. From `backend/apps/python_api/`:

```bash
uv sync
cp .env.sample .env
```

Set `DB_USER`, `DB_PASSWORD` and `SEED_ADMIN_PASSWORD` in `.env`. If the
database does not exist yet:

```bash
createdb arth_niyojan
uv run python -m app.database.management.db_migrate
uv run python -m app.database.seed.main_seed
uv run python -m app.database.seed.tenant_seed
```

Start the service:

```bash
uv run uvicorn app.main:app --reload --port 8000
```

## node_api

From `backend/apps/node_api/`:

```bash
nvm use
npm install
cp .env.sample .env
npm run dev
```

The frontend proxies `/api` to http://localhost:5100.

## Frontend

From `frontend/`:

```bash
nvm use
npm install
cp .env.example .env
npm run dev
```
