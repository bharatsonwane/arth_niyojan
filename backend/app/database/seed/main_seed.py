"""Creates the super admin and a first tenant. Run after migrating.

python -m app.database.seed.main_seed
"""

import logging

import bcrypt

from app.core.config import get_settings
from app.database.management.db_manager import admin_connection, set_search_path
from app.database.management.db_migration_manager import run_migrations

logger = logging.getLogger(__name__)


def seed_main() -> None:
    settings = get_settings()
    email = settings.seed_admin_email.strip().lower()
    password = settings.seed_admin_password.get_secret_value()
    if not email or not password:
        raise SystemExit("Set SEED_ADMIN_EMAIL and SEED_ADMIN_PASSWORD in .env")

    password_hash = bcrypt.hashpw(password.encode(), bcrypt.gensalt(12)).decode()

    with admin_connection() as connection, connection.transaction():
        set_search_path(connection, "main")
        # An existing user keeps their password
        connection.execute(
            """
            INSERT INTO users (
                "statusId", "isSystemUser", code, "firstName", email,
                "hashPassword", "authType", "activatedAt"
            )
            SELECT l.id, TRUE, 'SU0000', 'Super Admin', %s, %s, 'password', NOW()
            FROM lookups l
            JOIN lookup_types t ON t.id = l."lookupTypeId"
            WHERE t."keyName" = 'systemUserStatus' AND l."keyName" = 'active'
            ON CONFLICT (email) DO NOTHING
            """,
            (email, password_hash),
        )
        connection.execute(
            """
            INSERT INTO user_roles_xref ("userId", "roleId")
            SELECT u.id, r.id FROM users u, roles r
            WHERE u.email = %s AND r."keyName" = 'superAdmin'
            ON CONFLICT ("userId", "roleId") DO NOTHING
            """,
            (email,),
        )
        connection.execute(
            """
            INSERT INTO tenants ("keyName", name, code, email, "isActive")
            VALUES ('demo', 'Demo', 'T0001', %s, TRUE)
            ON CONFLICT DO NOTHING
            """,
            (email,),
        )

    # Builds the schema of the new tenant
    run_migrations()
    logger.info("Main seed completed")


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    seed_main()
