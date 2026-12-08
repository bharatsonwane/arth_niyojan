"""Seed: lookup types, lookup groups and lookups (main schema).

A lookup type may list "groups". A lookup joins one with "group": <group keyName>.
Rows are keyed by keyName and ids are assigned on insert.
"""

# fmt: off
LOOKUP_TYPE_LIST = [
    {
        "code": "LTSUS",
        "keyName": "systemUserStatus",
        "name": "System User Status",
        "isSystem": True,
        "lookups": [
            {"code": "SUS001", "keyName": "active", "name": "Active", "sortOrder": 1, "isSystem": True},
            {"code": "SUS002", "keyName": "inactive", "name": "Inactive", "sortOrder": 2, "isSystem": True},
            {"code": "SUS003", "keyName": "pending", "name": "Pending", "sortOrder": 3, "isSystem": True},
            {"code": "SUS004", "keyName": "suspended", "name": "Suspended", "sortOrder": 4, "isSystem": True},
        ],
    },
    {
        "code": "LTTZ",
        "keyName": "timezone",
        "name": "Timezone",
        "isSystem": True,
        "lookups": [
            {"code": "TZ001", "keyName": "Asia/Kolkata", "name": "India Standard Time", "sortOrder": 1, "isSystem": True},
            {"code": "TZ002", "keyName": "UTC", "name": "Coordinated Universal Time", "sortOrder": 2, "isSystem": True},
        ],
    },
    {
        "code": "LTCFG",
        "keyName": "configType",
        "name": "Config Type",
        "isSystem": True,
        "lookups": [
            {"code": "CFG001", "keyName": "general", "name": "General", "sortOrder": 1, "isSystem": True},
        ],
    },
]
# fmt: on


def up(cursor, schema_name):
    for lookup_type in LOOKUP_TYPE_LIST:
        cursor.execute(
            """
            INSERT INTO lookup_types (code, "keyName", name, "isSystem")
            VALUES (%(code)s, %(keyName)s, %(name)s, %(isSystem)s)
            ON CONFLICT ("keyName") DO UPDATE SET "keyName" = EXCLUDED."keyName"
            RETURNING id
            """,
            lookup_type,
        )
        type_id = cursor.fetchone()["id"]

        group_ids = {}
        for group in lookup_type.get("groups", []):
            cursor.execute(
                """
                INSERT INTO lookup_groups
                    (code, "lookupTypeId", "keyName", name, "sortOrder", "isSystem")
                VALUES (%(code)s, %(lookupTypeId)s, %(keyName)s, %(name)s,
                        %(sortOrder)s, %(isSystem)s)
                ON CONFLICT ("lookupTypeId", "keyName")
                    DO UPDATE SET "keyName" = EXCLUDED."keyName"
                RETURNING id
                """,
                {**group, "lookupTypeId": type_id},
            )
            group_ids[group["keyName"]] = cursor.fetchone()["id"]

        for lookup in lookup_type["lookups"]:
            # A misspelt group name raises KeyError and rolls the migration back
            group_id = group_ids[lookup["group"]] if "group" in lookup else None
            cursor.execute(
                """
                INSERT INTO lookups
                    (code, "lookupTypeId", "lookupGroupId", "keyName", name,
                     description, "sortOrder", "isSystem")
                VALUES (%(code)s, %(lookupTypeId)s, %(lookupGroupId)s, %(keyName)s,
                        %(name)s, %(description)s, %(sortOrder)s, %(isSystem)s)
                ON CONFLICT ("lookupTypeId", "keyName") DO NOTHING
                """,
                {
                    "description": None,
                    **lookup,
                    "lookupTypeId": type_id,
                    "lookupGroupId": group_id,
                },
            )
