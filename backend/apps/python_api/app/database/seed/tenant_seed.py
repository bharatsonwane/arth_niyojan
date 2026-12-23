"""Makes the super admin an admin of every tenant. Run after main_seed.

python -m app.database.seed.tenant_seed
"""

import logging

from app.core.config import get_settings
from app.database.management.db_manager import (
    admin_connection,
    set_search_path,
    tenant_schema_name,
)

logger = logging.getLogger(__name__)


def seed_tenants() -> None:
    email = get_settings().seed_admin_email.strip().lower()

    with admin_connection() as connection:
        tenants = connection.execute(
            """
            SELECT id FROM main.tenants
            WHERE NOT "isArchived" AND "systemAccessStatus" = 'enabled'
            """
        ).fetchall()
        for tenant in tenants:
            schema = tenant_schema_name(tenant["id"])
            set_search_path(connection, schema)
            connection.execute(
                """
                INSERT INTO user_roles_xref ("userId", "roleId")
                SELECT u.id, r.id FROM main.users u, roles r
                WHERE u.email = %s AND r."keyName" = 'admin'
                ON CONFLICT ("userId", "roleId") DO NOTHING
                """,
                (email,),
            )
            logger.info("Seeded %s", schema)


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    seed_tenants()
