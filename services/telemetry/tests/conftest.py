"""Tests own a temporary PostgreSQL cluster on a private Unix socket. Never use a configured database."""

import json
import shutil
import subprocess
import tempfile
import time
from pathlib import Path
from uuid import uuid4

import psycopg
import pytest
from fastapi.testclient import TestClient

from telemetry.contract import LEGACY_USAGE, USAGE, allowed_releases, signature
from telemetry.database import Store
from telemetry.ingestion import create_ingest

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT.parents[1] / "app/Packages/TagwerkTelemetry"
WIRE = (PACKAGE / "Tests/TagwerkTelemetryTests/Fixtures/usage.json").read_bytes().strip()
KEY = b"A" * 32
PASSWORD = "r" * 32
RELEASES = allowed_releases("1.0:42,1.0:43,1.0:45:v2")


def headers(body: bytes, shift: int = 0):
    return {
        "Content-Type": "application/json",
        "X-Tagwerk-Signature": signature(body, KEY, int(time.time() // 86400) + shift).decode(),
    }


def sample(kind="day_generated", duration="lt1000", channel="usage", build=42):
    data = json.loads(WIRE)
    data.update(session=str(uuid4()).upper(), channel=channel, build=build)
    data["events"] = [{"seq": 1, "offset": 0, "kind": kind}]
    if kind in USAGE - LEGACY_USAGE:
        data.update(schema=2, build=45)
    if duration:
        data["events"][0]["duration"] = duration
    return json.dumps(data).encode()


@pytest.fixture(scope="session")
def cluster():
    for tool in ("initdb", "pg_ctl"):
        if not shutil.which(tool):
            pytest.fail(f"{tool} missing. Add the PostgreSQL bin directory to PATH.")
    with tempfile.TemporaryDirectory(prefix="tw-") as directory:
        root = Path(directory).resolve()
        data = root / "pg"
        subprocess.run(
            [
                "initdb",
                "-D",
                data,
                "-U",
                "postgres",
                "--auth-local=trust",
                "--auth-host=reject",
                "--locale=C",
                "-E",
                "UTF8",
            ],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        with (data / "postgresql.conf").open("a") as conf:
            conf.write(f"""
listen_addresses = ''
timezone = 'UTC'
port = 5432
unix_socket_directories = '{root}'
unix_socket_permissions = 0700
shared_buffers = '16MB'
max_connections = 16
log_statement = 'none'
log_min_messages = 'panic'
log_min_error_statement = 'panic'
log_parameter_max_length = 0
log_parameter_max_length_on_error = 0
""")
        subprocess.run(["pg_ctl", "-D", data, "-l", root / "pg.log", "-w", "start"], check=True)
        try:

            def connect(role="postgres"):
                conn = psycopg.connect(host=str(root), dbname="postgres", user="postgres", port=5432)
                if role != "postgres":
                    assert role in {"tw_report", "tw_ingest", "tw_maintenance"}
                    conn.execute(psycopg.sql.SQL("SET ROLE {}").format(psycopg.sql.Identifier(role)))
                return conn

            with connect() as db:
                db.execute((ROOT / "schema.sql").read_text())
            with connect() as db:
                db.execute((ROOT / "usage-v2.sql").read_text())
            yield connect
        finally:
            subprocess.run(["pg_ctl", "-D", data, "-m", "fast", "-w", "stop"], check=True)


@pytest.fixture
def database(cluster):
    with cluster() as conn:
        conn.execute(
            "TRUNCATE metrics.samples, metrics.daily, metrics.monthly, metrics.budget, metrics.health"
        )
        conn.execute("SELECT metrics.maintain()")
    return cluster


@pytest.fixture
def ingest(database):
    with TestClient(create_ingest(Store(lambda: database("tw_ingest")), RELEASES, KEY)) as client:
        yield client


@pytest.fixture
def maintenance(database):
    return Store(lambda: database("tw_maintenance"), report_scope=None)


@pytest.fixture
def reporting(database):
    return Store(lambda: database("tw_report"), report_scope=None)
