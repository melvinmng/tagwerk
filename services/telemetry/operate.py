"""Supervise the system-wide intake. Never initialize storage or change unrelated network routes."""

import json
import os
import signal
import socket
import subprocess
import sys
from pathlib import Path

from deploy import PREFIX, audit
from pilot import ROOT, RUNTIME, STORAGE, encrypted_store, output, require, supported_host, verify

EDGE_SOCKET = Path("/run/tagwerk-edge/tailscaled.sock")
EDGE = ("tailscale", f"--socket={EDGE_SOCKET}")
MAPPER = "tagwerk-telemetry"
DEVICE = Path("/dev/mapper") / MAPPER
IMAGE = Path("/data/tagwerk-telemetry/database.luks")
SOCKET = "unix:/run/tagwerk-pilot/socket/ingest.sock"
CREDENTIAL = Path("/etc/credstore.encrypted/tagwerk-telemetry")
COMPOSE = (
    "docker",
    "--host",
    "unix:///var/run/docker.sock",
    "compose",
    "--env-file",
    "/dev/null",
    "-f",
    "compose.yaml",
    "-f",
    "compose.pilot.yaml",
    "-f",
    "images.json",
    "-p",
    "tagwerk-pilot",
)


def run(*args, timeout=120):
    subprocess.run(
        args,
        cwd=ROOT,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        timeout=timeout,
        check=True,
    )


def own_route(status, dns):
    name = dns.rstrip(".") + ":10000"
    return (
        status.get("TCP", {}).get("10000") == {"HTTPS": True}
        and status.get("Web", {}).get(name) == {"Handlers": {"/": {"Proxy": SOCKET}}}
        and status.get("AllowFunnel", {}).get(name) is True
    )


def exclusive_route(status, dns):
    return own_route(status, dns) and all(
        key in {"TCP", "Web", "AllowFunnel"} and len(value) == 1 for key, value in status.items() if value
    )


def edge_identity():
    require(
        secure(EDGE_SOCKET.parent) and EDGE_SOCKET.is_socket() and secure(EDGE_SOCKET),
        "Missing protected edge socket",
    )
    main = json.loads(output("tailscale", "status", "--json"))["Self"]
    status = json.loads(output(*EDGE, "status", "--json"))
    node = status["Self"]
    dns = node["DNSName"].rstrip(".").lower()
    require(
        status.get("BackendState") == "Running"
        and node.get("Tags") == ["tag:tagwerk-ingest"]
        and not node.get("ExitNodeOption")
        and not status.get("ExitNodeStatus")
        and node["ID"]
        and node["ID"] == os.getenv("PILOT_EDGE_ID")
        and dns.endswith(".ts.net")
        and dns == os.getenv("PILOT_EDGE_DNS")
        and main["ID"]
        and main["ID"] != node["ID"]
        and main["DNSName"]
        and main["DNSName"].rstrip(".").lower() != dns,
        "Unverified or shared intake identity",
    )
    return dns


def recover_route():
    dns = edge_identity()
    # A foreground Funnel normally disappears when the process exits, including on reboot.
    status = json.loads(output(*EDGE, "serve", "status", "--json"))
    if any(status.values()):
        require(exclusive_route(status, dns), "Occupied or ambiguous intake route")
        run(*EDGE, "funnel", "--https=10000", "off")


def secure(path):
    return path.resolve() == path and path.stat().st_uid == 0 and not path.stat().st_mode & 0o077


def unlock(*, initialize=False):
    require(IMAGE.is_file() and secure(IMAGE) and secure(IMAGE.parent), "Missing protected volume")
    require(CREDENTIAL.is_file() and secure(CREDENTIAL), "Missing key")
    require(output("cryptsetup", "luksUUID", IMAGE) == os.environ["PILOT_VOLUME_UUID"], "Wrong volume")
    require(not DEVICE.exists() and not STORAGE.is_mount(), "Storage already in use")
    with subprocess.Popen(
        ["systemd-creds", "decrypt", "--name=tagwerk-telemetry", CREDENTIAL, "-"],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
    ) as reader:
        subprocess.run(
            ["cryptsetup", "open", "--type", "luks2", "--key-file", "-", IMAGE, MAPPER],
            stdin=reader.stdout,
            check=True,
            timeout=90,
        )
        (RUNTIME / "opened").touch()
        require(reader.wait(timeout=10) == 0, "Decryption failed")
    STORAGE.mkdir(mode=0o700, exist_ok=True)
    require(secure(STORAGE), "Unsafe mount point")
    run("mount", "-t", "ext4", "-o", "nodev,nosuid,noexec", DEVICE, STORAGE)
    require(encrypted_store(), "Encrypted volume required")
    if not initialize:
        require((STORAGE / "pgdata/PG_VERSION").read_text().strip() == "16", "Missing initialized database")


def healthy():
    run(*COMPOSE, "exec", "-T", "watchdog", "python", "-m", "telemetry.watchdog", "--check", timeout=15)
    require((RUNTIME / "socket/ingest.sock").is_socket(), "Missing intake socket")


def prepare():
    require(os.environ.get("PILOT_APPROVAL") == "funnel-v1", "Missing operator approval")
    require(
        supported_host() and output("timedatectl", "show", "-p", "NTPSynchronized", "--value") == "yes",
        "Unsupported system or clock",
    )
    require(not os.getenv("PILOT_INITIALIZE"), "Automatic initialization forbidden")
    require(
        not os.getenv("DOCKER_HOST") and not os.getenv("COMPOSE_PROJECT_NAME"), "Invalid Docker settings"
    )
    verify(
        json.loads(output(*COMPOSE, "config", "--format", "json")),
        os.environ["PILOT_RELEASES"],
        os.getenv("PILOT_REPORTS", "held"),
    )
    unlock()
    run("./init-pilot.sh")
    (RUNTIME / "edge-started").touch()
    run("./isolated-edge.sh", "start")
    recover_route()
    (RUNTIME / "started").touch()
    run(*COMPOSE, "up", "--pull", "never", "--no-build", "--wait", "db")
    run(
        *COMPOSE,
        "exec",
        "-T",
        "db",
        "psql",
        "-X",
        "-U",
        "postgres",
        "-d",
        "postgres",
        "-v",
        "ON_ERROR_STOP=1",
        "-c",
        "DO $$ BEGIN IF EXISTS (SELECT FROM pg_database WHERE datname IN ('tagwerk_previous','tagwerk_restore')) "
        "THEN RAISE EXCEPTION 'Unresolved recovery'; END IF; END $$",
    )
    run(
        *COMPOSE,
        "exec",
        "-T",
        "db",
        "psql",
        "-X",
        "-U",
        "postgres",
        "-d",
        "tagwerk",
        "-v",
        "ON_ERROR_STOP=1",
        "-c",
        "SELECT metrics.maintain()",
    )
    run(*COMPOSE, "up", "--pull", "never", "--no-build", "--wait", "--wait-timeout", "150", timeout=180)
    healthy()
    # Startup must observe the current schema, even during the watchdog's runtime grace period.
    run(
        *COMPOSE,
        "exec",
        "-T",
        "watchdog",
        "python",
        "-m",
        "telemetry.watchdog",
        "--require-ingest",
        timeout=15,
    )


def active_edge(dns):
    config = json.loads(output(*EDGE, "serve", "status", "--json"))
    routes = config.get("Foreground") or {}
    require(not any(v for k, v in config.items() if k != "Foreground"), "Unexpected edge route")
    if not routes:
        return False
    require(
        len(routes) == 1 and exclusive_route(next(iter(routes.values())), dns),
        "Unexpected foreground route",
    )
    return True


def notify_ready(edge):
    # Wait for the scoped route, not merely for the Tailscale process to exist.
    dns = edge_identity()
    for _ in range(30):
        if active_edge(dns):
            require(edge.poll() is None, "Public edge stopped")
            address = os.environ["NOTIFY_SOCKET"]
            with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as sender:
                sender.sendto(b"READY=1", "\0" + address[1:] if address.startswith("@") else address)
            return
        try:
            edge.wait(timeout=1)
            break
        except subprocess.TimeoutExpired:
            continue
    raise RuntimeError("Dedicated public route unavailable")


def supervise():
    prepare()
    # Do not persist the route in tailscaled. Only the foreground child owns public exposure.
    edge_identity()
    with subprocess.Popen(
        [*EDGE, "funnel", "--https=10000", SOCKET],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    ) as edge:
        try:
            notify_ready(edge)
            while True:
                try:
                    edge.wait(timeout=60)
                    raise RuntimeError("Intake stopped")
                except subprocess.TimeoutExpired:
                    require(active_edge(edge_identity()), "Lost dedicated intake route")
                    healthy()
        finally:
            if edge.poll() is None:
                edge.send_signal(signal.SIGINT)
                try:
                    edge.wait(timeout=8)
                except subprocess.TimeoutExpired:
                    edge.kill()


def stop():
    if not (RUNTIME / "opened").exists():
        return
    edge_started = RUNTIME / "edge-started"
    if edge_started.exists():
        run("./isolated-edge.sh", "stop")
        edge_started.unlink()
    started = RUNTIME / "started"
    if started.exists():
        run(*COMPOSE, "down", "--timeout", "30")
        started.unlink()
    opened = RUNTIME / "opened"
    if opened.exists():
        if STORAGE.is_mount():
            require(
                output("findmnt", "-nro", "SOURCE", "--mountpoint", STORAGE) == str(DEVICE),
                "Unexpected storage",
            )
            run("umount", STORAGE)
        run("cryptsetup", "close", MAPPER)
        opened.unlink()
    for name in (
        "db_admin",
        "db_ingest",
        "db_maintenance",
        "db_report",
        "dashboard",
        "tls_cert",
        "tls_key",
    ):
        (RUNTIME / "secrets" / name).unlink(missing_ok=True)
    (RUNTIME / "socket/ingest.sock").unlink(missing_ok=True)
    for name in ("socket", "secrets"):
        if (RUNTIME / name).is_dir():
            (RUNTIME / name).rmdir()


if __name__ == "__main__":
    require(os.getuid() == 0 and ROOT.parent == PREFIX, "Requires system installation")
    RUNTIME.mkdir(mode=0o700, exist_ok=True)
    require(secure(RUNTIME), "Unsafe runtime path")
    if sys.argv[1:] == ["--stop"]:
        stop()
    elif len(sys.argv) == 1:
        audit(os.environ["PILOT_COMMIT"])
        supervise()
    else:
        raise SystemExit(2)
