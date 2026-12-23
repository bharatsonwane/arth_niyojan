# Database

PostgreSQL, queried with plain SQL through `psycopg` (no ORM).

## Setup

Needs PostgreSQL 14 or later. The migration user must be a **superuser**, because
the audit framework creates event triggers.

```bash
createdb arth_niyojan
# set DB_USER, DB_PASSWORD and SEED_ADMIN_* in .env, then:
uv run python -m app.database.management.db_migrate
uv run python -m app.database.seed.main_seed
uv run python -m app.database.seed.tenant_seed
```

## Commands

All are run as `uv run python -m <module>` from `backend/apps/python_api/`.

| Module                                  | Does                                      |
| --------------------------------------- | ----------------------------------------- |
| `app.database.management.db_migrate`    | Migrates `main`, then every tenant        |
| `app.database.management.db_migrate_reset` | Drops all schemas and migrates (`APP_ENV=dev` only) |
| `app.database.management.db_snapshot`   | Rewrites the reference snapshots          |
| `app.database.seed.main_seed`           | Super admin and a demo tenant             |
| `app.database.seed.tenant_seed`         | Makes the super admin a tenant admin      |

## Schemas

| Schema        | Holds                                                    |
| ------------- | -------------------------------------------------------- |
| `main`        | Users, tenants, system roles, permissions, lookups       |
| `tenant_<id>` | One per tenant: its roles, members, lookups and data     |

On a tenant connection, write main tables as `main.<table>`.

## Layout

```
app/database/
├── management/              # Connections, migration runner, snapshots, locks, MongoDB
├── migrations/
│   ├── main/                # Numbered migrations for main
│   ├── tenant/              # Numbered migrations run in every tenant schema
│   └── tenant-views/        # Views, rebuilt when changed (main-views/ works the same)
├── seed/
├── scripts/                 # One-off SQL, run by hand
└── db_reference_snapshots/  # Generated; do not edit
```

## Writing a migration

- Name it `<next number>_<snake_case_name>.sql` or `.py`. Numbers have no gaps.
- **Never edit an applied migration.** The runner compares checksums and stops.
- Each file runs in its own transaction.
- A `.py` file defines `up(cursor, schema_name)`, optionally `down()`. It cannot
  import from `app`, and helper functions start with `_`.
- Don't schema-qualify tables in the current schema; `search_path` is already set.
- Column names are camelCase and quoted: `"createdAt"`.
- New tables follow the existing ones: `"createdAt"`, `"createdBy"`,
  `"updatedAt"`, `"updatedBy"`, `"isArchived"`, `"archivedAt"`, `"archivedBy"`.

After migrating in development, commit the updated snapshots with the migration.

## Querying

```python
from app.database.management.db_manager import db

with db.connection(tenant_id=1, user_id=user.id) as connection:
    rows = connection.execute(
        "SELECT * FROM roles WHERE id = %s", (role_id,)
    ).fetchall()

with db.transaction(tenant_id=1, user_id=user.id) as connection:
    ...  # commits on success, rolls back on an exception
```

Always pass values as `%s` parameters, never by formatting them into the SQL.
Background jobs use `cron_db`, and `db_pg_lock.advisory_lock` stops two
instances running the same job.

## Audit trail

Every table with a primary key gets an `audit_<table>` table automatically.
Updates and deletes are recorded; inserts are not. `"performedBy"` is the
`user_id` given to the connection.
