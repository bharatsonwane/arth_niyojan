# Arth Niyojan

**Arth Niyojan** (this app) manages **personal finance**. Company finance will
be handled by a separate app, **Arth Prabandhan**.

It is at an early stage: the project setup and database are in place, and there
is no login yet.

## Projects

| Folder      | Stack                          | Runs on               | Guide                                  |
| ----------- | ------------------------------ | --------------------- | -------------------------------------- |
| `backend/`  | FastAPI, Python 3.14, Postgres | http://localhost:5100 | [Backend README](./backend/README.md)   |
| `frontend/` | React 19, TypeScript, Vite     | http://localhost:5177 | [Frontend README](./frontend/README.md) |

## Running locally

Set up each project once by following its README. Then start them in two
terminals, from this folder.

Backend:

```bash
cd backend
source .venv/bin/activate
uvicorn app.main:app --reload --port 5100
```

Frontend:

```bash
cd frontend
nvm use
npm run dev
```

## Documentation

- [Backend folder structure](./backend/docs/folder-structure.md)
- [Database and migrations](./backend/docs/database.md)
- [Infra tooling](./backend/infra/README.md)
- [Frontend conventions](./frontend/CLAUDE.md)
