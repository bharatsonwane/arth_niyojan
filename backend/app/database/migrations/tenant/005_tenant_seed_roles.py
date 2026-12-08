ROLES = [
    ("TROL001", "admin", "Admin"),
    ("TROL002", "member", "Member"),
]


def up(cursor, schema_name):
    for order, (code, key_name, name) in enumerate(ROLES, start=1):
        cursor.execute(
            """
            INSERT INTO roles (code, "keyName", name, "sortOrder", "isSystem")
            VALUES (%s, %s, %s, %s, TRUE)
            ON CONFLICT ("keyName") DO NOTHING
            """,
            (code, key_name, name, order),
        )
