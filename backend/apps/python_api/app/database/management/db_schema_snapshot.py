"""Writes reference .sql snapshots of structure, views and lookup data."""

import logging
import os
import subprocess
from pathlib import Path

import psycopg
from psycopg import sql

from app.database.management.db_manager import connection_params

logger = logging.getLogger(__name__)

SNAPSHOT_DIR = Path(__file__).resolve().parent.parent / "db_reference_snapshots"

LOOKUP_COLUMNS = ["id", "code", "lookupTypeId", "keyName", "name", "sortOrder"]
# Only listed columns are written, so secret values and timestamps never are.
# Order is foreign-key safe.
DATA_TABLES = {
    "db_secrets": ["id", "keyName", "description", "isEncrypted", "isSensitive"],
    "lookup_types": ["id", "code", "keyName", "name", "isSystem"],
    "lookup_groups": LOOKUP_COLUMNS,
    "lookups": [*LOOKUP_COLUMNS, "lookupGroupId"],
    "roles": ["id", "code", "keyName", "name", "sortOrder", "isSystem"],
    "permissions": ["id", "keyName", "name", "type", "parentPermissionId"],
}


def _schema_sql(schema_name: str) -> str:
    params = connection_params()
    result = subprocess.run(
        [
            "pg_dump",
            "--schema-only",
            "--no-owner",
            "--no-privileges",
            f"--schema={schema_name}",
        ],
        env={
            **os.environ,
            "PGHOST": params["host"],
            "PGPORT": str(params["port"]),
            "PGDATABASE": params["dbname"],
            "PGUSER": params["user"],
            "PGPASSWORD": params["password"],
            "PGSSLMODE": params["sslmode"],
        },
        capture_output=True,
        text=True,
        check=True,
    )
    # Drop headers and per-run tokens so the file only changes with the schema
    lines: list[str] = []
    for line in result.stdout.splitlines():
        if line.startswith(("--", "SET ", "SELECT pg_catalog.", "\\")):
            continue
        if line or (lines and lines[-1]):
            lines.append(line)
    return "\n".join(lines).rstrip() + "\n"


def _views_sql(connection: psycopg.Connection, schema_name: str) -> str:
    views = connection.execute(
        """
        SELECT viewname, definition FROM pg_views
        WHERE schemaname = %s ORDER BY viewname
        """,
        (schema_name,),
    ).fetchall()
    return "".join(
        f"CREATE VIEW {schema_name}.{view['viewname']} AS\n{view['definition']}\n\n"
        for view in views
    )


def _data_sql(connection: psycopg.Connection, schema_name: str) -> str:
    statements = []
    for table, columns in DATA_TABLES.items():
        names = sql.SQL(", ").join(map(sql.Identifier, columns))
        target = sql.Identifier(schema_name, table)
        rows = connection.execute(
            sql.SQL("SELECT {} FROM {} ORDER BY id").format(names, target)
        ).fetchall()
        for row in rows:
            values = sql.SQL(", ").join(sql.Literal(row[c]) for c in columns)
            statement = sql.SQL("INSERT INTO {} ({}) VALUES ({});").format(
                target, names, values
            )
            statements.append(statement.as_string(connection))
    return "\n".join(statements) + "\n"


def generate_snapshots(connection: psycopg.Connection, schemas: list[str]) -> None:
    SNAPSHOT_DIR.mkdir(exist_ok=True)
    for schema in schemas:
        outputs = {
            f"db_schema_snapshot_{schema}.sql": _schema_sql(schema),
            f"db_data_snapshot_{schema}.sql": _data_sql(connection, schema),
        }
        views = _views_sql(connection, schema)
        if views:
            outputs[f"db_views_snapshot_{schema}.sql"] = views
        for name, content in outputs.items():
            (SNAPSHOT_DIR / name).write_text(content, encoding="utf-8")
            logger.info("Wrote %s", name)
