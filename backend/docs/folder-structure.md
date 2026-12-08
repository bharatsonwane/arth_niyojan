# Backend folder structure

The layout to follow in the FastAPI backend. Items marked **(planned)** don't exist yet: create them when the first feature needs them.

```
backend/
├── app/
│   ├── main.py                 # Creates the app and adds middleware
│   ├── api/
│   │   ├── router.py           # Mounts every route module under /api
│   │   ├── dependencies.py     # Shared dependencies: database connection
│   │   └── routes/
│   │       └── health.py       # One module per resource
│   ├── core/
│   │   ├── config.py           # Settings from environment / .env
│   │   └── security.py         # Password hashing and tokens (planned)
│   ├── schemas/
│   │   └── health.py           # Pydantic request and response models
│   ├── services/               # Business rules and calculations (planned)
│   ├── repositories/           # SQL queries (planned)
│   └── database/               # Connections, migrations, seeds (see database.md)
├── tests/
│   └── test_health.py
├── infra/                      # Tooling outside the app (see infra/README.md)
├── docs/                       # Project documentation
├── requirements.txt            # Runtime packages
├── requirements-dev.txt        # Test and lint packages
├── pyproject.toml              # pytest and ruff settings
├── Dockerfile
└── .env.example                # Copy to .env
```

## Layers

A request passes through these in order:

```
routes  →  services  →  repositories  →  database
```

| Layer           | Does                                              | Does not                  |
| --------------- | ------------------------------------------------- | ------------------------- |
| `api/routes/`   | Read the request, call a service, return a schema | Hold business rules or queries |
| `services/`     | Apply business rules and calculations             | Know about HTTP           |
| `repositories/` | Run SQL against the database                      | Decide business rules     |

- `schemas/` defines what goes in and out of the API.
- `core/` holds app-wide code that doesn't belong to one resource.
- A route that has no business rules or data, such as `health`, needs no service or repository.

## Naming

Files and folders use `snake_case`. Name every file after its resource. For a resource called `goal`:

| File                                  | Contains                                        |
| ------------------------------------- | ----------------------------------------------- |
| `app/api/routes/goals.py`             | `router`                                        |
| `app/schemas/goal.py`                 | `GoalCreate`, `GoalUpdate`, `GoalResponse`      |
| `app/services/goal_service.py`        | Business functions                              |
| `app/repositories/goal_repository.py` | Query functions                                 |
| `tests/test_goals.py`                 | Tests for the resource                          |

URL paths are plural and lowercase, with hyphens between words: `/api/goals`, `/api/expense-categories`.

## Adding a resource

1. Define the schemas in `app/schemas/`.
2. Add a migration, if it stores data. See [database.md](./database.md).
3. Add the repository and service, if needed.
4. Add the routes in `app/api/routes/`.
5. Register the router in `app/api/router.py`:

   ```python
   api_router.include_router(goals.router)
   ```

6. Add tests in `tests/`, then run `pytest` and `ruff check .`.
