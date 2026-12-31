"""Provision only a new bounded file or operate on a verified, stopped telemetry project."""

import argparse
import hashlib
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from deploy import PREFIX, audit
from operate import COMPOSE, CREDENTIAL, DEVICE, IMAGE, MAPPER, RUNTIME, STORAGE, run, secure, stop, unlock
from pilot import ROOT, output, require, supported_host

RECIPIENT = Path("/etc/tagwerk-telemetry/recipient")
CHECKPOINTS = IMAGE.parent / "checkpoints"


def provision():
    require(output("findmnt", "-nro", "TARGET", "--mountpoint", "/data") == "/data", "Missing SSD")
    require(RECIPIENT.is_file() and secure(RECIPIENT), "Missing trusted recovery recipient")
    IMAGE.parent.mkdir(mode=0o700, exist_ok=True)
    require(secure(IMAGE.parent), "Insecure backing directory")
    CHECKPOINTS.mkdir(mode=0o700, exist_ok=True)
    require(secure(CHECKPOINTS), "Insecure backup directory")
    recipient = CHECKPOINTS / "recipient"
    if not recipient.exists():
        recipient.write_bytes(RECIPIENT.read_bytes())
    require(secure(recipient) and recipient.read_bytes() == RECIPIENT.read_bytes(), "Unexpected recipient")
    recovery = IMAGE.parent / "unlock.age"
    if IMAGE.exists():
        require(secure(IMAGE) and secure(CREDENTIAL) and secure(recovery), "Incomplete provisioning")
        run("cryptsetup", "isLuks", "--type", "luks2", IMAGE)
        print("Existing encrypted volume retained.")
        return
    require(
        not DEVICE.exists() and not CREDENTIAL.exists() and not recovery.exists(), "Existing key material"
    )
    CREDENTIAL.parent.mkdir(mode=0o700, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=IMAGE.parent) as tmp:
        candidate = Path(tmp) / "new.luks"
        with candidate.open("xb") as stream:
            os.posix_fallocate(stream.fileno(), 0, 4 * 1024**3)
        # One recovery recipient plus a local boot credential. Never put key bytes in argv or on disk.
        key = os.urandom(64)
        subprocess.run(["age", "-R", RECIPIENT, "-o", recovery], input=key, check=True)
        subprocess.run(
            ["systemd-creds", "encrypt", "--with-key=host", "--name=tagwerk-telemetry", "-", CREDENTIAL],
            input=key,
            check=True,
        )
        CREDENTIAL.chmod(0o600)
        subprocess.run(
            ["cryptsetup", "luksFormat", "--batch-mode", "--type", "luks2", "--key-file", "-", candidate],
            input=key,
            check=True,
        )
        subprocess.run(
            ["cryptsetup", "open", "--type", "luks2", "--key-file", "-", candidate, MAPPER],
            input=key,
            check=True,
        )
        try:
            # The mapper was exclusively created from the fresh file above.
            run("mkfs.ext4", "-q", DEVICE)
            STORAGE.mkdir(mode=0o700, exist_ok=True)
            require(secure(STORAGE) and not STORAGE.is_mount(), "Unsafe mount point")
            run("mount", "-t", "ext4", "-o", "nodev,nosuid,noexec", DEVICE, STORAGE)
            try:
                STORAGE.chmod(0o700)
            finally:
                run("umount", STORAGE)
        finally:
            run("cryptsetup", "close", MAPPER)
        os.link(candidate, IMAGE)
    print("New encrypted volume prepared. Verify the encrypted unlock copy before initialization.")


def sql(db, query):
    return (
        *COMPOSE,
        "exec",
        "-T",
        "db",
        "psql",
        "-X",
        "-U",
        "postgres",
        "-d",
        db,
        "-Atq",
        "-v",
        "ON_ERROR_STOP=1",
        "-c",
        query,
    )


def restore(archive):
    # Build a candidate beside the live database. Never restore over the original.
    run(*sql("postgres", "CREATE DATABASE tagwerk_restore TEMPLATE template0"))
    schema = subprocess.check_output(
        [
            *COMPOSE,
            "exec",
            "-T",
            "db",
            "pg_dump",
            "-U",
            "postgres",
            "-d",
            "tagwerk",
            "--schema-only",
            "--schema=metrics",
        ]
    )
    subprocess.run(
        [
            *COMPOSE,
            "exec",
            "-T",
            "db",
            "psql",
            "-X",
            "-U",
            "postgres",
            "-d",
            "tagwerk_restore",
            "-q",
            "-v",
            "ON_ERROR_STOP=1",
        ],
        input=schema,
        check=True,
    )
    subprocess.run(
        [
            *COMPOSE,
            "exec",
            "-T",
            "db",
            "pg_restore",
            "-U",
            "postgres",
            "--exit-on-error",
            "--single-transaction",
            "--data-only",
            "--schema=metrics",
            "-d",
            "tagwerk_restore",
        ],
        stdin=archive,
        check=True,
    )
    run(*sql("tagwerk_restore", "SELECT metrics.maintain()"))
    print(output(*sql("tagwerk_restore", "SELECT count(*) FROM metrics.samples")), "restored samples")
    print("Candidate ready for review. Original database unchanged.")


def swap(operation):
    if operation == "promote":
        run(*sql("tagwerk_restore", "SELECT metrics.maintain()"))
        run(
            *sql(
                "postgres",
                "BEGIN; ALTER DATABASE tagwerk RENAME TO tagwerk_previous; "
                "ALTER DATABASE tagwerk_restore RENAME TO tagwerk; COMMIT",
            )
        )
    elif operation == "revert":
        run(
            *sql(
                "postgres",
                "BEGIN; ALTER DATABASE tagwerk RENAME TO tagwerk_restore; "
                "ALTER DATABASE tagwerk_previous RENAME TO tagwerk; COMMIT",
            )
        )


def generation():
    copy = CHECKPOINTS / "tagwerk.pgdump.age"
    marker = CHECKPOINTS / ".generation"
    require(
        secure(copy) and secure(marker) and 0 <= time.time() - copy.stat().st_mtime < 43200,
        "Missing or expired checkpoint",
    )
    with copy.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    require(digest == marker.read_text().strip(), "Checkpoint changed or discarded")
    return digest


def recover(operation):
    current = generation()
    receipt = STORAGE / "restored-generation"
    if operation == "restore":
        require(not sys.stdin.isatty(), "Supply the recovery identity on stdin")
        with tempfile.TemporaryFile(dir=STORAGE) as archive:
            subprocess.run(
                ["age", "-d", "-i", "-", CHECKPOINTS / "tagwerk.pgdump.age"],
                stdin=sys.stdin.buffer,
                stdout=archive,
                check=True,
            )
            require(generation() == current, "Checkpoint changed")
            archive.seek(0)
            restore(archive)
        receipt.write_text(current)
        return
    require(secure(receipt) and receipt.read_text() == current, "Stale recovery candidate")
    swap(operation)


def migrate_usage(operation):
    scripts = {"upgrade-usage": "usage-v2.sql", "rollback-usage": "usage-v2-down.sql"}
    require(os.getenv("PILOT_REPORTS", "held") == "held", "Pause reporting before migration")
    require(not (STORAGE / "restored-generation").exists(), "Resolve pending recovery first")
    run(
        *sql(
            "postgres",
            "DO $$ BEGIN IF EXISTS (SELECT FROM pg_database WHERE datname IN ('tagwerk_previous','tagwerk_restore')) "
            "THEN RAISE EXCEPTION 'Unresolved recovery'; END IF; END $$",
        )
    )
    # The reviewed bundle determines both scripts. Never accept a path or SQL from configuration.
    run(*sql("tagwerk", (ROOT / scripts[operation]).read_text()))


def offline(operation):
    require(os.environ["PILOT_APPROVAL"] == "funnel-v1", "Missing operator approval")
    require(not os.getenv("PILOT_INITIALIZE"), "Unexpected bootstrap override")
    try:
        unlock(initialize=operation == "initialize")
        if operation == "initialize":
            if (STORAGE / "pgdata/PG_VERSION").exists():
                require((STORAGE / "pgdata/PG_VERSION").read_text().strip() == "16", "Wrong database")
            else:
                require(not (STORAGE / "pgdata").exists(), "Incomplete initialization")
                os.environ["PILOT_INITIALIZE"] = "fresh"
        run("./init-pilot.sh")
        (RUNTIME / "started").touch()
        run(*COMPOSE, "up", "--pull", "never", "--no-build", "--wait", "db")
        if operation in ("upgrade-usage", "rollback-usage"):
            migrate_usage(operation)
        elif operation in ("restore", "promote", "revert"):
            recover(operation)
        elif operation in ("discard-candidate", "discard-previous"):
            database = "tagwerk_restore" if operation == "discard-candidate" else "tagwerk_previous"
            run(*sql("postgres", "DROP DATABASE " + database))
            (STORAGE / "restored-generation").unlink(missing_ok=True)
        run(*sql("tagwerk", "SELECT metrics.maintain()"))
        print("Database verified. Intake remains closed.")
    finally:
        stop()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "operation",
        choices=(
            "create",
            "initialize",
            "upgrade-usage",
            "rollback-usage",
            "restore",
            "promote",
            "revert",
            "discard-candidate",
            "discard-previous",
        ),
    )
    args = parser.parse_args()
    require(os.getuid() == 0 and ROOT.parent == PREFIX and supported_host(), "Use a reviewed installation")
    require(
        subprocess.run(["systemctl", "is-active", "--quiet", "tagwerk-telemetry.service"]).returncode == 3,
        "Stop the service first",
    )
    require(not DEVICE.exists() and not STORAGE.is_mount(), "Active mapping")
    os.umask(0o077)
    RUNTIME.mkdir(mode=0o700, exist_ok=True)
    require(secure(RUNTIME) and not (RUNTIME / "opened").exists(), "Unsafe runtime state")
    audit(os.environ["PILOT_COMMIT"])
    if args.operation == "create":
        provision()
    else:
        offline(args.operation)


if __name__ == "__main__":
    main()
