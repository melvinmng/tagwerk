"""Use only ephemeral credentials and a disposable PostgreSQL cluster."""

import os
import shutil
import subprocess
import sys
import time

import pytest
from conftest import ROOT, WIRE, headers


@pytest.mark.skipif(sys.platform != "linux", reason="Linux checkpoint timer")
def test_first_timer_tick_after_install_and_discard(tmp_path):
    script = ROOT / "checkpoint.sh"
    tmp_path.chmod(0o700)
    env = dict(os.environ, CHECKPOINT_DIR=str(tmp_path), PATH=f"{tmp_path}:{os.environ['PATH']}")
    for tool, command in {
        "systemctl": "exit 0",
        "docker": "printf synthetic",
        "age": "cat > .partial",
    }.items():
        stub = tmp_path / tool
        stub.write_text(f"#!/bin/sh\n{command}\n")
        stub.chmod(0o700)
    (tmp_path / "recipient").write_text("synthetic")
    sealed = tmp_path / "tagwerk.pgdump.age"
    for _ in range(2):
        assert not sealed.exists()
        for operation in ("expire", "scheduled"):
            subprocess.run([script, operation], env=env, check=True)
        assert sealed.read_bytes() == b"synthetic"
        timestamp = sealed.stat().st_mtime_ns
        subprocess.run([script, "scheduled"], env=env, check=True)
        assert sealed.stat().st_mtime_ns == timestamp
        subprocess.run([script, "discard"], env=env, check=True)


@pytest.mark.skipif(sys.platform != "linux" or not shutil.which("age-keygen"), reason="Linux with age")
def test_encrypted_restore_and_expiry(database, ingest, tmp_path):
    script = ROOT / "checkpoint.sh"
    with database() as db:
        directory = db.info.host
        db.autocommit = True
        db.execute("CREATE DATABASE tagwerk TEMPLATE postgres")
    env = dict(os.environ, CHECKPOINT_DIR=str(tmp_path), PGHOST=directory)
    tmp_path.chmod(0o700)
    try:
        private = subprocess.check_output(["age-keygen"], stderr=subprocess.DEVNULL)
        (tmp_path / "recipient").write_bytes(subprocess.check_output(["age-keygen", "-y"], input=private))
        # Restore to an empty database with the same reviewed schema, never to the source.
        assert ingest.post("/v1/events", content=WIRE, headers=headers(WIRE)).status_code == 204
        with database() as db:
            db.autocommit = True
            db.execute("ALTER DATABASE tagwerk RENAME TO restored")
            db.execute("CREATE DATABASE tagwerk TEMPLATE postgres")
        subprocess.run([script, "save"], env=env, check=True)
        sealed = tmp_path / "tagwerk.pgdump.age"
        assert sealed.read_bytes().startswith(b"age-encryption.org")
        subprocess.run([script, "verify"], input=private, env=env, check=True)
        archive = subprocess.check_output(["age", "-d", "-i", "-", sealed], input=private)
        subprocess.run(
            ["pg_restore", "-h", directory, "-U", "postgres", "-d", "restored", "-1"],
            input=archive,
            check=True,
        )
        result = subprocess.check_output(
            [
                "psql",
                "-h",
                directory,
                "-U",
                "postgres",
                "-d",
                "restored",
                "-Atqc",
                "SELECT metrics.maintain(); SELECT count(*) FROM metrics.samples",
            ]
        )
        assert result.strip() == b"2"
        then = time.time() - 43201
        os.utime(sealed, (then, then))
        assert subprocess.run([script, "verify"], input=private, env=env).returncode != 0
        subprocess.run([script, "expire"], env=env, check=True)
        assert not sealed.exists()
    finally:
        with database() as db:
            db.autocommit = True
            db.execute("DROP DATABASE IF EXISTS restored")
            db.execute("DROP DATABASE IF EXISTS tagwerk")


def test_restore_candidate_and_atomic_swap(database, ingest, monkeypatch, tmp_path):
    import storage

    with database() as db:
        directory = db.info.host
        db.autocommit = True
        db.execute("CREATE DATABASE tagwerk TEMPLATE postgres")
    try:
        # A local executable shim replaces only docker exec. All SQL, pg_dump and pg_restore are real.
        wrapper = tmp_path / "postgres-command"
        wrapper.write_text('#!/bin/sh\nset -eu\nshift 3\nexec "$@"\n')
        wrapper.chmod(0o700)
        monkeypatch.setattr(storage, "COMPOSE", (str(wrapper),))
        monkeypatch.setenv("PGHOST", directory)
        monkeypatch.setenv("PILOT_REPORTS", "held")
        monkeypatch.setattr(storage, "STORAGE", tmp_path)
        storage.migrate_usage("rollback-usage")
        storage.migrate_usage("upgrade-usage")
        assert ingest.post("/v1/events", content=WIRE, headers=headers(WIRE)).status_code == 204
        archive = subprocess.check_output(
            [
                "pg_dump",
                "-U",
                "postgres",
                "-d",
                "postgres",
                "--schema=metrics",
                "--data-only",
                "--format=custom",
                "--exclude-table=metrics.health",
            ]
        )
        archive_path = tmp_path / "synthetic.pgdump"
        archive_path.write_bytes(archive)
        with archive_path.open("rb") as stream:
            storage.restore(stream)

        def count(name):
            return storage.output(*storage.sql(name, "SELECT count(*) FROM metrics.samples"))

        assert count("tagwerk") == "0" and count("tagwerk_restore") == "2"
        storage.swap("promote")
        assert count("tagwerk") == "2" and count("tagwerk_previous") == "0"
        storage.swap("revert")
        assert count("tagwerk") == "0" and count("tagwerk_restore") == "2"
    finally:
        with database() as db:
            db.autocommit = True
            for name in ("tagwerk_restore", "tagwerk_previous", "tagwerk"):
                db.execute("DROP DATABASE IF EXISTS " + name)
