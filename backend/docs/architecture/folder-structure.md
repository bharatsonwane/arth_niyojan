# Backend folder structure

The layout to follow in the Arth Niyojan backend. It matches the Axis Hub
backend: apps live in `apps/`, shared documentation in `docs/`, and tooling in
`infra/`.

```
backend/
├── apps/
│   ├── node_api/                 # Node.js API (see apps/node_api/README.md)
│   │   ├── src/
│   │   │   ├── server.ts
│   │   │   ├── config/
│   │   │   ├── controllers/
│   │   │   ├── routes/
│   │   │   ├── services/
│   │   │   ├── middleware/
│   │   │   ├── schemaTypes/
│   │   │   ├── database/
│   │   │   └── utils/
│   │   └── public/
│   └── python_api/               # FastAPI service (see apps/python_api/README.md)
│       ├── app/
│       │   ├── main.py
│       │   ├── api/
│       │   ├── core/
│       │   ├── schemas/
│       │   └── database/
│       └── tests/
├── docs/
├── infra/
└── docker-compose.yml
```

Items marked **(planned)** inside an app don't exist yet: create them when the
first feature needs them.

## node_api layers

```
routes  →  controllers  →  services  →  database
```

| Layer            | Does                                              | Does not                       |
| ---------------- | ------------------------------------------------- | ------------------------------ |
| `routes/`        | Mount paths and call a controller                 | Hold business rules or queries |
| `controllers/`   | Read the request and return a response            | Run SQL                        |
| `services/`      | Apply business rules and calculations             | Know about HTTP                |
| `database/`      | Connections, migrations, seeds                    | Decide business rules          |

## python_api layers

A request passes through these in order:

```
routes  →  services  →  repositories  →  database
```

| Layer           | Does                                              | Does not                  |
| --------------- | ------------------------------------------------- | ------------------------- |
| `api/routes/`   | Read the request, call a service, return a schema | Hold business rules or queries |
| `services/`     | Apply business rules and calculations             | Know about HTTP           |
| `repositories/` | Run SQL against the database                      | Decide business rules     |

## Naming

`node_api` files use camelCase with a suffix: `health.routes.ts`,
`health.controller.ts`. `python_api` files and folders use `snake_case`.

URL paths are plural and lowercase, with hyphens between words: `/api/goals`.
