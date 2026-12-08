"""Numbered, checksummed migrations per schema, plus repeatable view scripts."""

import ast
import hashlib
import importlib.util
import logging
import re
from pathlib import Path

import psycopg
from psycopg import sql

from app.database.management.db_manager import (
    MAIN_SCHEMA,
    TENANT_FOLDER,
    admin_connection,
    set_search_path,
    tenant_schema_name,
)

logger = logging.getLogger(__name__)

MIGRATIONS_DIR = Path(__file__).resolve().parent.parent / "migrations"
MIGRATION_NAME = re.compile(r"^(\d+)_[a-z0-9]+(_[a-z0-9]+)*\.(sql|py)$")
VIEW_NAME = re.compile(r"^(\d+)_[a-z0-9]+(_[a-z0-9]+)*\.sql$")
STATE_TABLE = "main.schema_migration_states"


class MigrationError(Exception):
    pass


def _read(path: Path) -> str:
    # Universal newlines, so Windows checkouts produce the same checksum
    return path.read_text(encoding="utf-8")


def file_md5(path: Path) -> str:
    return hashlib.md5(_read(path).encode()).hexdigest()


def version_of(name: str) -> int:
    return int(name.split("_", 1)[0])


def list_scripts(directory: Path, pattern: re.Pattern) -> list[Path]:
    if not directory.is_dir():
        return []
    files = [
        path
        for path in directory.iterdir()
        if path.is_file() and not path.name.startswith(".")
    ]
    for path in files:
        if not pattern.match(path.name):
            raise MigrationError(
                f"Invalid filename: {path.name}. Expected <number>_<snake_case_name>"
            )
    return sorted(files, key=lambda path: (version_of(path.name), path.name))


def pending_migrations(files: list[Path], applied: list[dict]) -> list[Path]:
    """Verifies applied files are unchanged and pending versions have no gaps."""
    by_name = {path.name: path for path in files}
    for row in applied:
        path = by_name.get(row["name"])
        if path is None:
            raise MigrationError(f"Applied migration missing: {row['name']}")
        if file_md5(path) != row["md5"]:
            raise MigrationError(
                f"{row['name']} was modified after it was applied. Add a new "
                "migration instead."
            )

    applied_names = {row["name"] for row in applied}
    pending = [path for path in files if path.name not in applied_names]
    last = max((row["version"] for row in applied), default=0)
    for expected, path in enumerate(pending, start=last + 1):
        if version_of(path.name) != expected:
            raise MigrationError(
                f"Migration version mismatch: expected {expected}, got {path.name}"
            )
    return pending


def validate_python_migration(path: Path) -> None:
    """A migration must be self-contained, with only up() and down() public."""
    functions = set()
    for node in ast.walk(ast.parse(_read(path))):
        if isinstance(node, ast.ImportFrom):
            if node.level or (node.module or "").split(".")[0] == "app":
                raise MigrationError(f"{path.name}: local imports are not allowed")
        if isinstance(node, ast.Import):
            if any(alias.name.split(".")[0] == "app" for alias in node.names):
                raise MigrationError(f"{path.name}: local imports are not allowed")

    for node in ast.parse(_read(path)).body:
        if isinstance(node, ast.FunctionDef) and not node.name.startswith("_"):
            functions.add(node.name)

    if "up" not in functions or functions - {"up", "down"}:
        raise MigrationError(
            f"{path.name}: define up(cursor, schema_name), optionally down(); "
            "prefix helper functions with _"
        )


def _apply_script(connection: psycopg.Connection, path: Path, schema_name: str) -> None:
    if path.suffix == ".sql":
        connection.execute(_read(path))
        return

    validate_python_migration(path)
    spec = importlib.util.spec_from_file_location(f"migration_{path.stem}", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    with connection.cursor() as cursor:
        module.up(cursor, schema_name)


def _drop_all_views(connection: psycopg.Connection) -> None:
    """Retries until none are left, so no dependency order has to be known."""
    connection.execute(
        """
        DO $$
        DECLARE
            pending TEXT[];
            remain  TEXT[];
            nm      TEXT;
        BEGIN
            SELECT COALESCE(array_agg(c.relname::text), '{}') INTO pending
            FROM pg_class c
            WHERE c.relkind = 'v'
              AND c.relnamespace = current_schema()::regnamespace;

            WHILE COALESCE(array_length(pending, 1), 0) > 0 LOOP
                remain := '{}';
                FOREACH nm IN ARRAY pending LOOP
                    BEGIN
                        EXECUTE format('DROP VIEW %I', nm);
                    EXCEPTION WHEN dependent_objects_still_exist THEN
                        remain := remain || nm;
                    END;
                END LOOP;
                IF array_length(remain, 1) = array_length(pending, 1) THEN
                    RAISE EXCEPTION 'could not drop views: %', pending;
                END IF;
                pending := remain;
            END LOOP;
        END
        $$;
        """
    )


def _set_views_md5(
    connection: psycopg.Connection, schema_name: str, md5: str | None
) -> None:
    connection.execute(
        f"""
        INSERT INTO {STATE_TABLE} ("schemaName", "viewsMd5", "updatedAt")
        VALUES (%s, %s, NOW())
        ON CONFLICT ("schemaName") DO UPDATE SET
            "viewsMd5" = EXCLUDED."viewsMd5",
            "updatedAt" = NOW()
        """,
        (schema_name, md5),
    )


def _rebuild_audit_column_registry(
    connection: psycopg.Connection, schema_name: str
) -> None:
    """Table OIDs change on a dump restore; re-register before any rename."""
    exists = connection.execute(
        """
        SELECT 1 FROM pg_proc p
        JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = %s AND p.proname = 'rebuildAuditColumnRegistry'
        """,
        (schema_name,),
    ).fetchone()
    if exists:
        connection.execute(
            sql.SQL('SELECT {}."rebuildAuditColumnRegistry"(%s)').format(
                sql.Identifier(schema_name)
            ),
            (schema_name,),
        )


def run_schema_migration(
    connection: psycopg.Connection, schema_name: str, folder: str
) -> None:
    connection.execute(
        sql.SQL("CREATE SCHEMA IF NOT EXISTS {}").format(sql.Identifier(schema_name))
    )
    set_search_path(connection, schema_name)
    connection.execute(
        """
        CREATE TABLE IF NOT EXISTS migrations (
            version BIGINT PRIMARY KEY,
            name TEXT NOT NULL,
            md5 TEXT NOT NULL,
            run_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
        )
        """
    )
    applied = connection.execute(
        "SELECT version, name, md5 FROM migrations ORDER BY version"
    ).fetchall()
    pending = pending_migrations(
        list_scripts(MIGRATIONS_DIR / folder, MIGRATION_NAME), applied
    )
    _rebuild_audit_column_registry(connection, schema_name)

    # Views are dropped before migrations change the tables under them. Only
    # folders with a <folder>-views directory have their views managed.
    views_dir = MIGRATIONS_DIR / f"{folder}-views"
    views = list_scripts(views_dir, VIEW_NAME)
    views_md5 = hashlib.md5(
        "".join(f"{path.name}\n{_read(path)}\n" for path in views).encode()
    ).hexdigest()
    rebuild_views = False
    if views_dir.is_dir():
        state = None
        if applied:
            state = connection.execute(
                f'SELECT "viewsMd5" FROM {STATE_TABLE} WHERE "schemaName" = %s',
                (schema_name,),
            ).fetchone()
        rebuild_views = bool(pending) or not state or state["viewsMd5"] != views_md5
    if rebuild_views and applied:
        with connection.transaction():
            _set_views_md5(connection, schema_name, None)
            _drop_all_views(connection)

    for path in pending:
        with connection.transaction():
            _apply_script(connection, path, schema_name)
            connection.execute(
                "INSERT INTO migrations (version, name, md5) VALUES (%s, %s, %s)",
                (version_of(path.name), path.name, file_md5(path)),
            )
        logger.info("Applied %s: %s", schema_name, path.name)

    if rebuild_views:
        with connection.transaction():
            _drop_all_views(connection)
            for path in views:
                connection.execute(_read(path))
                logger.info("Applied view %s: %s", schema_name, path.name)
            _set_views_md5(connection, schema_name, views_md5)


def _mark_started(connection: psycopg.Connection, schema_name: str) -> None:
    connection.execute(
        f"""
        INSERT INTO {STATE_TABLE} ("schemaName", "lastMigrationStartedAt")
        VALUES (%s, NOW())
        ON CONFLICT ("schemaName") DO UPDATE SET
            "lastMigrationStartedAt" = NOW(),
            "lastMigrationEndedAt" = NULL,
            "lastMigrationError" = NULL,
            "updatedAt" = NOW()
        """,
        (schema_name,),
    )


def _mark_ended(
    connection: psycopg.Connection, schema_name: str, error: str | None = None
) -> None:
    connection.execute(
        f"""
        INSERT INTO {STATE_TABLE}
            ("schemaName", "lastMigrationEndedAt", "lastMigrationError")
        VALUES (%s, NOW(), %s)
        ON CONFLICT ("schemaName") DO UPDATE SET
            "lastMigrationEndedAt" = NOW(),
            "lastMigrationError" = EXCLUDED."lastMigrationError",
            "updatedAt" = NOW()
        """,
        (schema_name, error[:2000] if error else None),
    )


def _mark_tenant(connection: psycopg.Connection, tenant_id: int, status: str) -> None:
    connection.execute(
        """
        UPDATE main.tenants SET "systemAccessStatus" = %s, "updatedAt" = NOW()
        WHERE id = %s
        """,
        (status, tenant_id),
    )


def run_migrations() -> None:
    """Migrates main, then every non-archived tenant.

    A failing tenant does not stop the others; MigrationError is raised at the end.
    """
    failed: list[str] = []
    with admin_connection() as connection:
        try:
            _mark_started(connection, MAIN_SCHEMA)
        except psycopg.errors.UndefinedTable:
            pass  # created by main/001 on a fresh database

        try:
            run_schema_migration(connection, MAIN_SCHEMA, MAIN_SCHEMA)
        except Exception as error:
            try:
                _mark_ended(connection, MAIN_SCHEMA, str(error))
            except psycopg.Error:
                logger.exception("Could not record the main migration failure")
            raise
        _mark_ended(connection, MAIN_SCHEMA)

        tenants = connection.execute(
            """
            SELECT id, name, "systemAccessStatus" FROM main.tenants
            WHERE NOT "isArchived" ORDER BY id
            """
        ).fetchall()

        for tenant in tenants:
            schema_name = tenant_schema_name(tenant["id"])
            update_status = tenant["systemAccessStatus"] != "enabled"
            try:
                _mark_started(connection, schema_name)
                if update_status:
                    _mark_tenant(connection, tenant["id"], "migration_in_progress")
                run_schema_migration(connection, schema_name, TENANT_FOLDER)
                _mark_ended(connection, schema_name)
                if update_status:
                    _mark_tenant(connection, tenant["id"], "enabled")
            except Exception as error:
                logger.exception("Failed to migrate %s", schema_name)
                _mark_ended(connection, schema_name, str(error))
                if update_status:
                    _mark_tenant(connection, tenant["id"], "migration_failed")
                failed.append(schema_name)

    if failed:
        raise MigrationError(f"Tenant migrations failed: {', '.join(failed)}")
