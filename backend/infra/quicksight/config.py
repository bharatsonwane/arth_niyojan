"""Settings and AWS clients, read from the .env file beside this script."""

import os
from dataclasses import dataclass
from pathlib import Path

import boto3
from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parent
load_dotenv(ROOT / ".env")


@dataclass(frozen=True)
class Account:
    account_id: str
    region: str
    access_key_id: str
    secret_access_key: str
    session_token: str | None

    def client(self):
        return boto3.client(
            "quicksight",
            region_name=self.region,
            aws_access_key_id=self.access_key_id,
            aws_secret_access_key=self.secret_access_key,
            aws_session_token=self.session_token,
        )


def required(name: str) -> str:
    value = os.environ.get(name)
    if not value:
        raise SystemExit(f"Missing required environment variable: {name}")
    return value


def optional(name: str, fallback: str = "") -> str:
    return os.environ.get(name) or fallback


def account(side: str) -> Account:
    """side is "SOURCE" or "TARGET"."""
    return Account(
        account_id=required(f"QS_{side}_ACCOUNT_ID"),
        region=required(f"QS_{side}_REGION"),
        access_key_id=required(f"QS_{side}_ACCESS_KEY_ID"),
        secret_access_key=required(f"QS_{side}_SECRET_ACCESS_KEY"),
        session_token=optional(f"QS_{side}_SESSION_TOKEN") or None,
    )


def bundle_dir() -> Path:
    return Path(optional("QS_BUNDLE_DIR", str(ROOT / "tmp")))
