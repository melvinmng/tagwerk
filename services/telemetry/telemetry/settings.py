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


# Reviewed signed builds with mandatory fresh consent for both channels.
# Never infer eligibility from the intake list or the event schema.
BETA_AGGREGATES_V3: frozenset[tuple[str, int]] = frozenset({("1.0", 24)})


def report_scope() -> frozenset[tuple[str, int]] | None:
    match os.environ.get("DATASET"):
        case "synthetic":
            return None
        case "approved-pilot":
            return frozenset(pair for pair in BETA_AGGREGATES_V3 if pair[0] != "1.0" or pair[1] > 23)
        case _:
            return frozenset()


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

    return Store(connect, report_scope=report_scope())


def reporting_enabled() -> bool:
    return os.environ.get("RELEASE_AGGREGATES") == "approved" and report_scope() != frozenset()
