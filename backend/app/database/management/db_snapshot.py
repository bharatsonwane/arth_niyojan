"""python -m app.database.management.db_snapshot"""

import logging

from app.database.management.db_manager import (
    MAIN_SCHEMA,
    admin_connection,
    tenant_schema_name,
)
from app.database.management.db_schema_snapshot import generate_snapshots


def take_snapshots() -> None:
    """Tenant schemas are identical, so only the first one is captured."""
    with admin_connection() as connection:
        schemas = [MAIN_SCHEMA]
        tenant = connection.execute(
            'SELECT id FROM main.tenants WHERE NOT "isArchived" ORDER BY id LIMIT 1'
        ).fetchone()
        if tenant:
            schemas.append(tenant_schema_name(tenant["id"]))
        generate_snapshots(connection, schemas)


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    take_snapshots()
