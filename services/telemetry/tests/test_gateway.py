"""Run both TLS listeners with the shipping directives, replacing only addresses and sandbox paths."""

import base64
import http.client
import json
import shutil
import socket
import ssl
import subprocess
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path
from uuid import uuid4

import pytest
from conftest import PASSWORD, RELEASES, ROOT, WIRE, headers, sample
from fastapi.testclient import TestClient
from http_server import serve

from telemetry.database import Store
from telemetry.ingestion import Tickets, create_ingest
from telemetry.reporting import create_report


@contextmanager
def gateway(root, ingest, report, pilot_socket=None):
    shutil.copy(ROOT / "init-test-secrets.sh", root)
    subprocess.run(["sh", root / "init-test-secrets.sh"], cwd=root, check=True, capture_output=True)
    config = (
        (ROOT / "nginx.conf")
        .read_text()
        .replace("/tmp/", f"{root}/")
        .replace("/run/secrets/", f"{root}/secrets/")
    )
    include = "include /etc/nginx/tagwerk-*.conf;"
    snippet = ""
    if pilot_socket:
        snippet = (
            (ROOT / "pilot-nginx.conf").read_text().replace("/run/pilot/ingest.sock", str(pilot_socket))
        )
    config = config.replace(include, snippet)
    config = config.replace("ingest:8000", ingest.removeprefix("http://")).replace(
        "report:8000", report.removeprefix("http://")
    )
    with socket.socket() as first, socket.socket() as second:
        first.bind(("127.0.0.1", 0))
        second.bind(("127.0.0.1", 0))
        intake, dashboard = first.getsockname()[1], second.getsockname()[1]
        config = config.replace("listen 8443 ", f"listen 127.0.0.1:{intake} ").replace(
            "listen 9443 ", f"listen 127.0.0.1:{dashboard} "
        )
        assert config.count("listen 127.0.0.1:") == 2
        assert config.count("listen ") == 2 + int(pilot_socket is not None)
        (root / "nginx.conf").write_text(config)
    context = ssl.create_default_context(cafile=root / "secrets/tls_cert")

    def request(port, path, method="GET", body=None, fields=None):
        client = http.client.HTTPSConnection("127.0.0.1", port, context=context, timeout=3)
        try:
            client.request(method, path, body=body, headers=fields or {})
            response = client.getresponse()
            return response.status, response.read()
        finally:
            client.close()

    nginx = subprocess.Popen(
        ["nginx", "-e", "/dev/null", "-p", str(root), "-c", str(root / "nginx.conf"), "-g", "daemon off;"],
        cwd=root,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    try:
        until = time.monotonic() + 6
        while nginx.poll() is None and time.monotonic() < until:
            try:
                assert request(intake, "/v1/events")[0] == 405
                break
            except ConnectionRefusedError:
                time.sleep(0.05)
        else:
            pytest.fail("Private TLS listeners did not start")
        yield request, intake, dashboard
    finally:
        if nginx.poll() is None:
            nginx.terminate()
        out, err = nginx.communicate(timeout=6)
        assert not out and not err
        assert not list(root.rglob("*.log"))


@pytest.mark.skipif(not shutil.which("nginx"), reason="Requires Nginx with TLS and OpenSSL")
def test_gateway_boundaries_and_signed_delivery(database, ingest, maintenance, reporting, tmp_path):
    (tmp_path / "static").mkdir()
    (tmp_path / "static/index.html").write_text("<html>Dashboard</html>")
    app = create_report(reporting, PASSWORD, tmp_path / "static", tmp_path, enabled=True)
    authorization = {"Authorization": "Basic " + base64.b64encode(("review:" + PASSWORD).encode()).decode()}
    with serve(ingest.app) as intake, serve(app) as review, gateway(tmp_path, intake, review) as ports:
        send, first, second = ports
        assert send(first, "/api/report", fields=authorization)[0] == 404
        assert send(first, "/ready")[0] == send(second, "/ready")[0] == 404
        assert send(second, "/v1/events", "POST", WIRE, headers(WIRE))[0] == 405
        assert send(second, "/api/report")[0] == send(second, "/")[0] == 401
        assert send(second, "/", fields=authorization)[0] == 200
        assert send(first, "/v1/events?private=secret", "POST", WIRE, headers(WIRE))[0] == 400
        assert send(first, "/v1/events", "POST", b"!" * 8193, headers(WIRE))[0] == 413
        encoded = {**headers(WIRE), "Content-Encoding": "gzip"}
        assert send(first, "/v1/events", "POST", WIRE, encoded)[0] == 415
        invalid = b'{"title":"sensitive test value"}'
        assert send(first, "/v1/events", "POST", invalid, headers(invalid)) == (400, b"")
        assert send(first, "/v1/events", "POST", invalid, headers(WIRE)) == (401, b"")
        for _ in range(2):
            assert send(first, "/v1/events", "POST", WIRE, headers(WIRE)) == (204, b"")
        with database() as db:
            assert db.execute("SELECT COUNT(*) FROM metrics.samples").fetchone()[0] == 2
        for _ in range(9):
            body = json.dumps({**json.loads(WIRE), "session": str(uuid4()).upper()}).encode()
            assert ingest.post("/v1/events", content=body, headers=headers(body)).status_code == 204
        with database() as db:
            db.execute("UPDATE metrics.samples SET received = CURRENT_DATE - 1")
        maintenance.maintain()
        code, result = send(second, "/api/report", fields=authorization)
        assert code == 200 and b"11111111-2222" not in result and b"sensitive" not in result
        assert json.loads(result)["windows"]["7"]["summary"]["actions"] == 20


def pilot_request(path, body, fields, target="/v1/events"):
    connection = http.client.HTTPConnection("localhost", timeout=4)
    with socket.socket(socket.AF_UNIX) as sock:
        sock.settimeout(4)
        sock.connect(str(path))
        connection.sock = sock
        connection.request("POST", target, body, headers={"Content-Type": "application/json", **fields})
        response = connection.getresponse()
        return response.status, response.read(), response.getheader("X-Tagwerk-Ticket")


def ticket(path):
    code, body, permit = pilot_request(path, b"{}", {"X-Tagwerk-Ticket": "request"})
    assert code == 200 and not body and permit
    return {"X-Tagwerk-Ticket": permit}


def test_permits_are_bounded_single_use_and_expire():
    tickets = Tickets()
    first = tickets.issue(10)
    assert tickets.consume(first, 11)
    assert not tickets.consume(first, 12)
    expired = tickets.issue(12)
    assert not tickets.consume(expired, 72)
    assert all(tickets.issue(75) for _ in range(60))
    assert tickets.issue(76) is None
    assert tickets.issue(135)


@pytest.mark.skipif(not shutil.which("nginx"), reason="Requires Nginx with TLS and OpenSSL")
def test_public_pilot_gateway_to_dashboard(database, maintenance, reporting, tmp_path):
    store = Store(lambda: database("tw_ingest"))
    pilot = create_ingest(store, RELEASES, None, pilot=True)
    dashboard = create_report(
        reporting, PASSWORD, ROOT / "dashboard/dist", tmp_path, enabled=True, synthetic=False
    )
    auth = {"Authorization": "Basic " + base64.b64encode(("review:" + PASSWORD).encode()).decode()}
    with (
        tempfile.TemporaryDirectory(dir="/tmp") as directory,
        serve(pilot) as intake,
        serve(dashboard) as report,
        gateway(tmp_path, intake, report, Path(directory) / "pilot.sock") as ports,
    ):
        send, internal, private = ports
        path = Path(directory) / "pilot.sock"
        assert pilot_request(path, WIRE, {})[0] == 403
        assert pilot_request(path, WIRE, {"X-Tagwerk-Pilot": "events-v1"})[0] == 403
        assert pilot_request(path, WIRE, {"Tailscale-App-Capabilities": "{}"})[0] == 403
        for target in ["/api/report", "/ready", "/", "/status", "/v1/events/"]:
            assert pilot_request(path, WIRE, {}, target)[0] == 404
        assert pilot_request(path, WIRE, {}, "/v1/events?extra=x")[0] == 400
        assert send(internal, "/v1/events", "POST", WIRE, headers(WIRE))[0] == 403
        assert send(private, "/api/report")[0] == 401
        assert pilot_request(path, sample("calendar_saved"), ticket(path))[0] == 400
        assert pilot_request(path, sample("calendar_write", channel="diagnostics"), ticket(path))[0] == 400
        assert pilot_request(path, b'{"note":"synthetic"}', ticket(path))[0] == 400
        # Stay under the real global two-request-per-second budget.
        for index in range(10):
            body = (
                WIRE
                if not index
                else json.dumps({**json.loads(WIRE), "session": str(uuid4()).upper()}).encode()
            )
            time.sleep(1)
            grant = ticket(path)
            assert pilot_request(path, body, grant) == (204, b"", None)
        assert pilot_request(path, body, grant)[0] == 409
        assert pilot_request(path, WIRE, ticket(path))[0] == 204
        assert 429 in [pilot_request(path, b"{}", {"X-Tagwerk-Ticket": "request"})[0] for _ in range(15)]
        with database() as db:
            assert db.execute("SELECT COUNT(*) FROM metrics.samples").fetchone()[0] == 20
            db.execute("UPDATE metrics.samples SET received = CURRENT_DATE - 1")
        maintenance.maintain()
        code, result = send(private, "/api/report", fields=auth)
        assert code == 200 and b'"session"' not in result and b"11111111-2222" not in result
        data = json.loads(result)
        assert data["synthetic"] is False
        assert data["windows"]["7"]["summary"]["outcomes"] == {"day_generated": 10, "proposal_accepted": 10}


def test_pilot_cannot_fall_back_to_shared_test_key(database, ingest):
    store = Store(lambda: database("tw_ingest"))
    for key, pilot in ((None, False), (b"x" * 32, True)):
        with pytest.raises(ValueError):
            create_ingest(store, RELEASES, key, pilot=pilot)
    with TestClient(create_ingest(store, RELEASES, None, pilot=True)) as client:
        for attempt in (
            headers(WIRE),
            {"Content-Type": "application/json"},
            {**headers(WIRE), "X-Tagwerk-Pilot": "events-v1"},
        ):
            assert client.post("/v1/events", content=WIRE, headers=attempt).status_code == 403
        grant = {"X-Tagwerk-Pilot": "events-v1", "Content-Type": "application/json"}
        assert ingest.post("/v1/events", content=WIRE, headers=grant).status_code == 401

        def permit():
            result = client.post(
                "/v1/events", content=b"{}", headers={**grant, "X-Tagwerk-Ticket": "request"}
            )
            assert result.status_code == 200
            return {**grant, "X-Tagwerk-Ticket": result.headers["X-Tagwerk-Ticket"]}

        assert client.post("/v1/events", content=WIRE, headers=grant).status_code == 403
        for invalid in (sample(build=44), sample("calendar_failed", None), b'{"note":"synthetic"}'):
            assert client.post("/v1/events", content=invalid, headers=permit()).status_code == 400
        assert (
            client.post(
                "/v1/events", content=sample("sync_offline", channel="diagnostics"), headers=permit()
            ).status_code
            == 204
        )
