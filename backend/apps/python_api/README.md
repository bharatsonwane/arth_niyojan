# python_api

[← Backend README](../../README.md)

FastAPI service for Arth Niyojan. It currently owns the PostgreSQL schema,
migrations and seeds. `node_api` is the Node.js API the frontend calls.

Run the commands in this file from `apps/python_api/`. Requires PostgreSQL 14 or
later.

## Getting started

This project uses [uv](https://docs.astral.sh/uv/) to manage Python packages.
Packages are listed in `pyproject.toml` and pinned in `uv.lock`. You need `uv`
(`uv --version`). It also installs Python 3.14 if you don't have it.

```bash
uv sync                      # installs the packages into .venv
cp .env.sample .env
```

In `.env`, set `DB_USER`, `DB_PASSWORD` and `SEED_ADMIN_PASSWORD`. The database
user must be a superuser. Then create the database and start the API:

```bash
createdb arth_niyojan
uv run python -m app.database.management.db_migrate
uv run python -m app.database.seed.main_seed
uv run python -m app.database.seed.tenant_seed
uv run uvicorn app.main:app --reload --port 8000
```

- API docs: http://localhost:8000/api/docs
- Health check: http://localhost:8000/api/health
- Database check: http://localhost:8000/api/health/db

The database `arth_niyojan` is already created if you followed the first
setup.

`.venv/` is the Python equivalent of `node_modules/`. Git and Docker ignore it.
`uv run` uses it automatically, so there is nothing to activate.

## Packages

| Command | Does |
| --- | --- |
| `uv sync` | Install packages from `uv.lock` |
| `uv add <package>` | Add a runtime package |
| `uv add --dev <package>` | Add a test or lint package |
| `uv remove <package>` | Remove a package |

Commit `pyproject.toml` and `uv.lock` together. Never edit `uv.lock` by hand.

## Checks

```bash
uv run pytest
uv run ruff check .
uv run ruff format --check .
```

## Documentation

- [Folder structure](../../docs/architecture/folder-structure.md)
- [Database and migrations](../../docs/architecture/database.md)
