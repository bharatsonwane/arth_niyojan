# Arth Niyojan — Backend

[← Project README](../README.md)

The backend applications of Arth Niyojan, one per folder in `apps/`.

## Repository structure

```text
backend/
├── apps/
│   ├── node_api/          Node.js API: src/, public/, package.json, Dockerfile
│   └── python_api/        FastAPI service: app/, tests/, Dockerfile
├── docs/                  documentation
├── infra/                 scripts and infrastructure tools
└── docker-compose.yml     local and production containers
```

## Apps

Each app has its own README with setup and commands.

| App | What it is | Port |
| --- | --- | --- |
| [node_api](./apps/node_api/README.md) | Node.js (TypeScript) API used by the frontend | 5100 |
| [python_api](./apps/python_api/README.md) | FastAPI service; owns migrations and seeds for now | 8000 |

To run the apps in containers, create each app's `.env` first, then run from this folder:

```bash
docker compose --profile localdev up --build
```

### Adding an app

1. Create `apps/<app_name>/`, using `snake_case` for the folder name.
2. Give it its own dependency file, `Dockerfile`, `.dockerignore`, `.env.sample`
   and `README.md`. Never commit `.env`.
3. Add a health check endpoint.
4. Add the app to `docker-compose.yml`, on a port no other app uses.
5. Add the app to the Apps table above and to the structure tree.

### Rules

- An app does not import code from another app. Apps talk over HTTP.
- `python_api` currently owns the database schema and runs migrations. Move that
  to `node_api` when the Node API takes over persistence.

## Documentation

- [Folder structure](./docs/architecture/folder-structure.md)
- [Database and migrations](./docs/architecture/database.md)
- [Getting started](./docs/guides/getting-started.md)
- [Infra tooling](./infra/README.md)
