"""Run both TLS listeners with the shipping directives, replacing only addresses and sandbox paths."""

import base64
import http.client
import json
import shutil
import socket
import ssl
import subprocess
import time
from contextlib import contextmanager
from uuid import uuid4

import pytest
from conftest import PASSWORD, ROOT, WIRE, headers
from http_server import serve

from telemetry.reporting import create_report


@contextmanager
def gateway(root, ingest, report):
    shutil.copy(ROOT / "init-test-secrets.sh", root)
    subprocess.run(["sh", root / "init-test-secrets.sh"], cwd=root, check=True, capture_output=True)
    config = (
        (ROOT / "nginx.conf")
        .read_text()
        .replace("/tmp/", f"{root}/")
        .replace("/run/secrets/", f"{root}/secrets/")
    )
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
        assert config.count("listen 127.0.0.1:") == config.count("listen ") == 2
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
