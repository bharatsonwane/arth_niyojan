"""MongoDB connection. Used only when MONGODB_URI is set."""

from collections.abc import Iterator
from contextlib import contextmanager

from pymongo import MongoClient
from pymongo.client_session import ClientSession
from pymongo.database import Database

from app.core.config import get_settings


class MongoDBManager:
    def __init__(self) -> None:
        self._client: MongoClient | None = None

    def client(self) -> MongoClient:
        if self._client is None:
            uri = get_settings().mongodb_uri.get_secret_value()
            if not uri:
                raise RuntimeError("MONGODB_URI is not set")
            self._client = MongoClient(uri)
        return self._client

    def database(self) -> Database:
        """The database named in the connection URI."""
        return self.client().get_default_database()

    @contextmanager
    def transaction(self) -> Iterator[ClientSession]:
        """Needs a replica set. Pass the session to each operation."""
        with self.client().start_session() as session, session.start_transaction():
            yield session

    def shutdown(self) -> None:
        if self._client is not None:
            self._client.close()
            self._client = None


mongodb = MongoDBManager()
