"""Session advisory locks, so only one instance runs a job on a resource."""

from collections.abc import Iterator
from contextlib import contextmanager

import psycopg


def _to_int32(value: int) -> int:
    value &= 0xFFFFFFFF
    return value - 0x100000000 if value >= 0x80000000 else value


def resource_to_lock_key(resource: int | str) -> int:
    """Numbers are used as they are; other strings are hashed (djb2)."""
    text = str(resource).strip()
    if text.lstrip("-").isdigit():
        return _to_int32(int(text))

    result = 5381
    for char in text:
        result = _to_int32((result * 33) ^ ord(char))
    return result


@contextmanager
def advisory_lock(
    connection: psycopg.Connection, lock_id: int, resource: int | str
) -> Iterator[bool]:
    """Yields False, without waiting, when another session holds the lock.

    with advisory_lock(connection, lock_id, f"tenantId:{tenant_id}") as acquired:
        if acquired:
            ...
    """
    key = (lock_id, resource_to_lock_key(resource))
    row = connection.execute(
        "SELECT pg_try_advisory_lock(%s, %s) AS acquired", key
    ).fetchone()
    acquired = bool(row["acquired"])
    try:
        yield acquired
    finally:
        if acquired:
            connection.execute("SELECT pg_advisory_unlock(%s, %s)", key)
