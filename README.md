# Arth Niyojan

**Arth Niyojan** (this app) manages **personal finance**. Company finance is
handled by a separate app, **Arth Prabandhan**.

It is at an early stage: the project setup and database are in place, and there
is no login yet.

## Projects

| Folder | Stack | Runs on | Guide |
| --- | --- | --- | --- |
| `backend/` | Node.js `node_api`, FastAPI `python_api`, Postgres | http://localhost:5100 | [Backend README](./backend/README.md) |
| `frontend/` | React 19, TypeScript, Vite | http://localhost:5177 | [Frontend README](./frontend/README.md) |

## Running locally

Set up each project once by following its README. Then start them in separate
terminals, from this folder.

Backend (`node_api`):

```bash
cd backend/apps/node_api
nvm use
npm run dev
```

Backend (`python_api`):

```bash
cd backend/apps/python_api
uv run uvicorn app.main:app --reload --port 8000
```

Frontend:

```bash
cd frontend
nvm use
npm run dev
```

## Documentation

- [Backend folder structure](./backend/docs/architecture/folder-structure.md)
- [Database and migrations](./backend/docs/architecture/database.md)
- [Getting started](./backend/docs/guides/getting-started.md)
- [Infra tooling](./backend/infra/README.md)
- [Frontend conventions](./frontend/CLAUDE.md)
