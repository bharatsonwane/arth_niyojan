"""Migrates and seeds a throwaway database. Skipped when PostgreSQL is not up."""

import uuid

import psycopg
import pytest

from app.core.config import get_settings
from app.database.management.db_manager import connection_params, db
from app.database.management.db_migration_manager import (
    MigrationError,
    file_md5,
    pending_migrations,
    run_migrations,
)
from app.database.seed.main_seed import seed_main
from app.database.seed.tenant_seed import seed_tenants


@pytest.fixture
def database(monkeypatch):
    name = f"arth_test_{uuid.uuid4().hex[:8]}"
    try:
        admin = psycopg.connect(
            **{**connection_params(), "dbname": "postgres"}, autocommit=True
        )
    except psycopg.OperationalError:
        pytest.skip("PostgreSQL is not available")

    admin.execute(f"CREATE DATABASE {name}")
    monkeypatch.setenv("DB_NAME", name)
    monkeypatch.setenv("SEED_ADMIN_EMAIL", "admin@example.com")
    monkeypatch.setenv("SEED_ADMIN_PASSWORD", "test-only-password")
    get_settings.cache_clear()
    try:
        yield name
    finally:
        db.shutdown()
        get_settings.cache_clear()
        admin.execute(f"DROP DATABASE {name} WITH (FORCE)")
        admin.close()


def test_migrate_seed_and_audit(database):
    run_migrations()
    seed_main()
    seed_tenants()
    run_migrations()  # running again is a no-op

    with db.connection(tenant_id=1, user_id=1) as connection:
        members = connection.execute("SELECT * FROM active_members").fetchall()
        assert [m["roleKeyName"] for m in members] == ["admin"]

        connection.execute("UPDATE roles SET name = 'Owner' WHERE \"keyName\"='admin'")
        audit = connection.execute("SELECT * FROM audit_roles").fetchone()
        assert audit["performedBy"] == "1"
        assert audit["changeSet"]["name"] == "Owner"

        # Tables created later are audited automatically
        connection.execute("CREATE TABLE goals (id SERIAL PRIMARY KEY, name TEXT)")
        assert connection.execute("SELECT * FROM audit_goals").fetchall() == []

        granted = connection.execute(
            "SELECT COUNT(*) AS n FROM role_permissions_xref"
        ).fetchone()
        assert granted["n"] == 12

    # The pool does not carry the user or schema over to the next caller
    with db.connection() as connection:
        row = connection.execute(
            "SELECT current_setting('app.user_id', true) AS user_id, "
            "current_schema() AS schema"
        ).fetchone()
        assert not row["user_id"]
        assert row["schema"] == "main"


def test_changed_or_skipped_migrations_are_rejected(tmp_path):
    first = tmp_path / "001_first.sql"
    first.write_text("SELECT 1;")
    applied = [{"version": 1, "name": first.name, "md5": file_md5(first)}]

    third = tmp_path / "003_third.sql"
    third.write_text("SELECT 3;")
    with pytest.raises(MigrationError, match="version mismatch"):
        pending_migrations([first, third], applied)

    first.write_text("SELECT 2;")
    with pytest.raises(MigrationError, match="modified"):
        pending_migrations([first], applied)
