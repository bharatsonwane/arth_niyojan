from collections.abc import Iterator
from typing import Annotated

import psycopg
from fastapi import Depends

from app.database.management.db_manager import db


def get_main_db() -> Iterator[psycopg.Connection]:
    with db.connection() as connection:
        yield connection


MainDb = Annotated[psycopg.Connection, Depends(get_main_db)]

# A tenant dependency belongs here once login exists: it must check that the
# signed-in user belongs to the tenant, then use db.connection(tenant_id, user_id).
