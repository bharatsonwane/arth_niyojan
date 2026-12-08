"""Drops every app schema and migrates again. Development only.

python -m app.database.management.db_migrate_reset
"""

import logging

import psycopg
from psycopg import sql

from app.core.config import get_settings
from app.database.management import db_migrate
from app.database.management.db_manager import (
    MAIN_SCHEMA,
    admin_connection,
    tenant_schema_name,
)

logger = logging.getLogger(__name__)


def drop_schemas() -> None:
    if get_settings().app_env != "dev":
        raise SystemExit("Reset is only allowed when APP_ENV=dev")

    with admin_connection() as connection:
        schemas = []
        try:
            # Read tenants before main is dropped, or their schemas are orphaned
            rows = connection.execute("SELECT id FROM main.tenants").fetchall()
            schemas = [tenant_schema_name(row["id"]) for row in rows]
        except psycopg.errors.UndefinedTable:
            logger.info("No existing tenant schemas")

        for schema in [*schemas, MAIN_SCHEMA]:
            logger.info("Dropping schema %s", schema)
            connection.execute(
                sql.SQL("DROP SCHEMA IF EXISTS {} CASCADE").format(
                    sql.Identifier(schema)
                )
            )


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    drop_schemas()
    db_migrate.main()
