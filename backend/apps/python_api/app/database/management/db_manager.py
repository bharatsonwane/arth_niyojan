"""PostgreSQL connections, each bound to one schema through search_path."""

from collections.abc import Iterator
from contextlib import contextmanager
from threading import Lock

import psycopg
from psycopg import sql
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool

from app.core.config import get_settings

MAIN_SCHEMA = "main"
TENANT_FOLDER = "tenant"


def tenant_schema_name(tenant_id: int | str) -> str:
    return f"tenant_{int(tenant_id)}"


def connection_params() -> dict:
    settings = get_settings()
    return {
        "host": settings.db_host,
        "port": settings.db_port,
        "dbname": settings.db_name,
        "user": settings.db_user,
        "password": settings.db_password.get_secret_value(),
        "sslmode": settings.db_ssl_mode,
    }


def set_search_path(connection: psycopg.Connection, schema_name: str) -> None:
    connection.execute(
        sql.SQL("SET search_path TO {}").format(sql.Identifier(schema_name))
    )


def admin_connection() -> psycopg.Connection:
    """Dedicated, unpooled connection for migrations and scripts."""
    return psycopg.connect(**connection_params(), autocommit=True, row_factory=dict_row)


def _reset_session(connection: psycopg.Connection) -> None:
    """Runs when a connection returns to the pool, so no state leaks."""
    connection.execute("RESET app.user_id")
    connection.execute("SET search_path TO public")


class DbManager:
    def __init__(self, max_size_setting: str) -> None:
        self._max_size_setting = max_size_setting
        self._pool: ConnectionPool | None = None
        self._lock = Lock()

    def _get_pool(self) -> ConnectionPool:
        with self._lock:
            if self._pool is None:
                settings = get_settings()
                options = (
                    f"-c statement_timeout={settings.db_pool_statement_timeout_ms} "
                    "-c idle_in_transaction_session_timeout="
                    f"{settings.db_pool_idle_in_transaction_timeout_ms}"
                )
                self._pool = ConnectionPool(
                    kwargs={
                        **connection_params(),
                        "options": options,
                        "autocommit": True,
                        "row_factory": dict_row,
                    },
                    min_size=1,
                    max_size=getattr(settings, self._max_size_setting),
                    timeout=settings.db_pool_wait_timeout_ms / 1000,
                    check=ConnectionPool.check_connection,
                    reset=_reset_session,
                    open=True,
                )
            return self._pool

    @contextmanager
    def connection(
        self, tenant_id: int | None = None, user_id: int | None = None
    ) -> Iterator[psycopg.Connection]:
        """Connection on tenant_<id>, or on main when no tenant is given.

        user_id is recorded as "performedBy" in the audit tables.
        Qualify main tables as main.<table> on a tenant connection.
        """
        schema = MAIN_SCHEMA if tenant_id is None else tenant_schema_name(tenant_id)
        with self._get_pool().connection() as connection:
            set_search_path(connection, schema)
            if user_id is not None:
                connection.execute(
                    "SELECT set_config('app.user_id', %s, false)", (str(user_id),)
                )
            yield connection

    @contextmanager
    def transaction(
        self, tenant_id: int | None = None, user_id: int | None = None
    ) -> Iterator[psycopg.Connection]:
        """Commits on success and rolls back on any exception."""
        with self.connection(tenant_id, user_id) as connection:
            with connection.transaction():
                yield connection

    def shutdown(self) -> None:
        with self._lock:
            if self._pool is not None:
                self._pool.close()
                self._pool = None


# Separate pools so background jobs cannot starve API requests
db = DbManager("db_pool_max_connections")
cron_db = DbManager("db_cron_pool_max_connections")
