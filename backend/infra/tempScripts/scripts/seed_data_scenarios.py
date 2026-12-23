"""Checks that a freshly migrated and seeded database is usable."""

import sys

from app.database.management.db_manager import admin_connection

CHECKS = {
    "super admin exists": """
        SELECT 1 FROM main.user_roles_xref x
        JOIN main.roles r ON r.id = x."roleId"
        WHERE r."keyName" = 'superAdmin'
    """,
    "tenant_1 has an admin": """
        SELECT 1 FROM tenant_1.user_roles_xref x
        JOIN tenant_1.roles r ON r.id = x."roleId"
        WHERE r."keyName" = 'admin'
    """,
    "currency lookups are seeded": """
        SELECT 1 FROM tenant_1.lookups l
        JOIN tenant_1.lookup_types t ON t.id = l."lookupTypeId"
        WHERE t."keyName" = 'currency'
    """,
}


def main() -> int:
    failures = 0
    with admin_connection() as connection:
        for name, query in CHECKS.items():
            passed = connection.execute(query).fetchone() is not None
            print(f"{'ok  ' if passed else 'FAIL'} {name}")
            failures += not passed
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
