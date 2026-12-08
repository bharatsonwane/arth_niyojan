# Each module gets a parent permission and one child per action. A trigger on
# the permissions table grants every new permission to the admin role.
MODULES = [("users", "Users"), ("roles", "Roles"), ("tenants", "Tenants")]
ACTIONS = ["create", "read", "update", "archive", "delete"]

INSERT = """
    INSERT INTO permissions
        ("keyName", name, type, "sortOrder", "isSystem", "parentPermissionId")
    VALUES (%s, %s, %s, %s, TRUE, %s)
    ON CONFLICT ("keyName") DO UPDATE SET "keyName" = EXCLUDED."keyName"
    RETURNING id
"""


def up(cursor, schema_name):
    for module_order, (key, label) in enumerate(MODULES, start=1):
        cursor.execute(INSERT, (key, label, "parent", module_order, None))
        parent_id = cursor.fetchone()["id"]

        for order, action in enumerate(ACTIONS, start=1):
            cursor.execute(
                INSERT,
                (
                    f"{key}.{action}",
                    f"{action.title()} {label}",
                    action,
                    order,
                    parent_id,
                ),
            )
