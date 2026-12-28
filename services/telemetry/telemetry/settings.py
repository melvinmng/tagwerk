import base64
import os
from pathlib import Path

import psycopg

from .database import Store

SECRETS = Path("/run/secrets")


def secret(name: str) -> str:
    value = (SECRETS / name).read_text(encoding="ascii").strip()
    if not 32 <= len(value) <= 128:
        raise ValueError("Invalid service secret")
    return value


def admission_key() -> bytes:
    return base64.b64decode(secret("admission"), validate=True)


def store_for(role: str) -> Store:
    if role not in {"ingest", "maintenance", "report"}:
        raise ValueError("Invalid role")
    password = secret("db_" + role)

    def connect():
        return psycopg.connect(
            host="db",
            dbname="tagwerk",
            user="tw_" + role,
            password=password,
            connect_timeout=3,
            options="-c statement_timeout=60000" if role == "maintenance" else "-c statement_timeout=5000",
        )

    return Store(connect)


def reporting_enabled() -> bool:
    return os.environ.get("RELEASE_AGGREGATES") == "approved"
