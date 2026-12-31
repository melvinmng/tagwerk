"""Build and verify a disposable, loopback-only Compose project. Never open the configured database."""

import base64
import http.client
import json
import os
import shutil
import socket
import ssl
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from uuid import uuid4

from telemetry.contract import signature

ROOT = Path(__file__).resolve().parent
FIXTURE = ROOT.parents[1] / "app/Packages/TagwerkTelemetry/Tests/TagwerkTelemetryTests/Fixtures/usage.json"


def wait_until(check, message, timeout=90):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        try:
            if check():
                return
        except (OSError, http.client.HTTPException):
            pass
        time.sleep(1)
    raise RuntimeError(message)


def verify(project, folder):
    with socket.socket() as a, socket.socket() as b:
        a.bind(("127.0.0.1", 0))
        b.bind(("127.0.0.1", 0))
        intake, dashboard = a.getsockname()[1], b.getsockname()[1]
    env = {k: v for k, v in os.environ.items() if not k.startswith("COMPOSE_")}
    env.update(
        INGEST_PORT=str(intake), REPORT_PORT=str(dashboard), RELEASES="1.0:42", RELEASE_AGGREGATES="held"
    )
    command = ["docker", "compose", "-p", project, "-f", "compose.yaml"]

    def compose(*args, capture=False, check=True):
        return subprocess.run(
            [*command, *args], cwd=folder, env=env, check=check, text=True, capture_output=capture
        ).stdout

    def sql(statement):
        return compose(
            "exec",
            "-T",
            "db",
            "psql",
            "-v",
            "ON_ERROR_STOP=1",
            "-U",
            "postgres",
            "-d",
            "tagwerk",
            "-Atqc",
            statement,
            capture=True,
        ).strip()

    for name in (
        "Dockerfile",
        ".dockerignore",
        "bootstrap.sql",
        "compose.yaml",
        "init-test-secrets.sh",
        "nginx.conf",
        "requirements.txt",
        "schema.sql",
        "usage-v2.sql",
    ):
        shutil.copy(ROOT / name, folder)
    for name in ("telemetry", "dashboard"):
        shutil.copytree(
            ROOT / name,
            folder / name,
            ignore=shutil.ignore_patterns("node_modules", "dist", "__pycache__", ".*", "*.pem", "secrets"),
        )
    subprocess.run(["sh", "init-test-secrets.sh"], cwd=folder, check=True)
    config = json.loads(compose("config", "--format", "json", capture=True))
    for name, service in config["services"].items():
        assert service["logging"]["driver"] == "none"
        if name == "edge":
            assert len(service["ports"]) == 2 and all(p["host_ip"] == "127.0.0.1" for p in service["ports"])
        else:
            assert not service.get("ports")
    secrets = folder / "secrets"
    key = base64.b64decode((secrets / "admission").read_bytes())
    login = b"review:" + (secrets / "dashboard").read_bytes().strip()
    auth = {"Authorization": "Basic " + base64.b64encode(login).decode()}
    tls = ssl.create_default_context(cafile=secrets / "tls_cert")

    def get(port, path, headers=None, body=None):
        client = http.client.HTTPSConnection("127.0.0.1", port, context=tls, timeout=5)
        try:
            client.request("POST" if body else "GET", path, body=body, headers=headers or {})
            response = client.getresponse()
            return response.status, response.read()
        finally:
            client.close()

    def upload(body):
        fields = {
            "Content-Type": "application/json",
            "X-Tagwerk-Signature": signature(body, key, int(time.time() // 86400)).decode(),
        }
        code, result = get(intake, "/v1/events", fields, body)
        assert not result and code == 204, f"Unexpected upload status {code}"

    def report_ready(target):
        code, body = get(dashboard, "/api/report", auth)
        return code == 200 and json.loads(body)["state"] == target

    try:
        compose("build", "ingest", "report")
        compose("up", "--no-build", "-d")
        wait_until(lambda: report_ready("held"), "The protected report did not become ready")
        wait_until(
            lambda: get(intake, "/v1/events", {"Content-Type": "application/json"}, b"{}")[0] == 401,
            "The admission service did not become ready",
        )
        assert get(intake, "/api/report", auth)[0] == 404
        assert get(dashboard, "/api/report")[0] == 401
        code, html = get(dashboard, "/", auth)
        assert code == 200 and b"/assets/" in html
        fixture = FIXTURE.read_bytes().strip()
        upload(fixture)
        upload(fixture)
        for _ in range(9):
            upload(json.dumps({**json.loads(fixture), "session": str(uuid4()).upper()}).encode("ascii"))
        assert sql("SELECT count(*) FROM metrics.samples") == "20"
        sql("UPDATE metrics.samples SET received = CURRENT_DATE - 1; SELECT metrics.maintain()")
        assert report_ready("held")
        env["RELEASE_AGGREGATES"] = "approved"
        compose("up", "--no-build", "--no-deps", "-d", "report", "maintenance")
        wait_until(lambda: report_ready("ready"), "The synthetic report did not become available")
        code, data = get(dashboard, "/api/report", auth)
        assert code == 200 and b"11111111-2222" not in data and b'"session"' not in data
        assert json.loads(data)["windows"]["7"]["summary"]["actions"] == 20
        # The monitor must have completed a real check of both listeners after the report restart.
        compose(
            "exec",
            "-T",
            "watchdog",
            "python",
            "-c",
            "from telemetry.watchdog import TARGETS, available; assert all(map(available, TARGETS))",
        )
        wait_until(
            lambda: json.loads(get(dashboard, "/api/report", auth)[1])["services"] == [],
            "The internal checks failed",
        )
        sql("UPDATE metrics.samples SET received = CURRENT_DATE - 30; SELECT metrics.maintain()")
        assert sql("SELECT count(*) FROM metrics.samples") == "0"
        assert sql("SELECT sum(n) FROM metrics.daily") == "20"
        print("Verified TLS, isolation, credentials, replay protection, closed aggregates and retention.")

        if sys.platform == "linux":
            # Use only the disposable project and its existing images. No public listener or real data.
            compose("down", "--volumes", "--timeout", "8")
            shutil.copy(ROOT / "pilot-nginx.conf", folder)
            overlay = (ROOT / "compose.pilot.yaml").read_text()
            overlay = overlay.replace("/run/tagwerk-pilot/", str(folder) + "/").replace(
                "127.0.0.1:19443:", f"127.0.0.1:{dashboard}:"
            )
            # Exercise persistence using a disposable Docker volume in place of the host LUKS mount.
            start = overlay.index("      - type: bind")
            end = overlay.index("      - ./schema.sql", start)
            overlay = overlay[:start] + "      - database:/var/lib/postgresql/data\n" + overlay[end:]
            (folder / "compose.pilot.yaml").write_text(overlay)
            directory = folder / "socket"
            directory.mkdir()
            # This directory is inside the private temporary root, inaccessible to other host accounts.
            directory.chmod(0o777)
            command.extend(["-f", "compose.pilot.yaml"])
            env.update(PILOT_RELEASES="1.0:42", PILOT_REPORTS="held")
            compose("up", "--no-build", "-d")
            wait_until(lambda: report_ready("held"), "Pilot did not start with reporting held")

            def send_pilot(fields, body=fixture):
                with socket.socket(socket.AF_UNIX) as sock:
                    sock.settimeout(5)
                    sock.connect(str(directory / "ingest.sock"))
                    connection = http.client.HTTPConnection("localhost", timeout=5)
                    connection.sock = sock
                    connection.request(
                        "POST", "/v1/events", body, {"Content-Type": "application/json", **fields}
                    )
                    response = connection.getresponse()
                    response.read()
                    return response.status, response.getheader("X-Tagwerk-Ticket")

            assert send_pilot({})[0] == 403
            assert send_pilot({"X-Tagwerk-Pilot": "events-v1"})[0] == 403
            status, ticket = send_pilot({"X-Tagwerk-Ticket": "request"}, b"{}")
            assert status == 200 and ticket
            permit = {"X-Tagwerk-Ticket": ticket}
            assert send_pilot(permit)[0] == 204
            assert send_pilot(permit)[0] == 409
            assert sql("SELECT count(*) FROM metrics.samples") == "2"
            compose("restart", "db")
            wait_until(lambda: report_ready("held"), "Pilot database restart failed")
            assert sql("SELECT count(*) FROM metrics.samples") == "2"
            print("Verified isolated pilot ingress, default hold and persistent database restart.")
    finally:
        compose("down", "--volumes", "--timeout", "8")
        for role in ("service", "report"):
            subprocess.run(
                ["docker", "image", "rm", f"{project}-{role}:local"], check=False, capture_output=True
            )


def main():
    if not __debug__:
        raise SystemExit("Run the test without Python optimisation.")
    socket_url = (
        os.environ.get("DOCKER_HOST")
        or subprocess.check_output(
            ["docker", "context", "inspect", "--format", "{{.Endpoints.docker.Host}}"], text=True
        ).strip()
    )
    if not socket_url.startswith("unix://"):
        raise SystemExit("The test requires a local Docker socket.")
    version = subprocess.check_output(["docker", "version", "--format", "{{.Server.Version}}"], text=True)
    if int(version.split(".")[0]) < 28:
        raise SystemExit("The test requires Docker Engine 28 or newer for loopback isolation.")
    project = "tw-test-" + uuid4().hex[:12]
    print(f"Starting disposable test project {project}", flush=True)
    with tempfile.TemporaryDirectory(prefix=project) as temp:
        verify(project, Path(temp))


if __name__ == "__main__":
    main()
