import json
import re
from unittest.mock import Mock

import pytest
from conftest import KEY, PACKAGE, RELEASES, WIRE, headers, sample
from fastapi.testclient import TestClient

from telemetry.contract import DIAGNOSTICS, TIMED, USAGE, allowed_releases, parse, signature
from telemetry.ingestion import Budget, create_ingest


@pytest.fixture
def client():
    with TestClient(create_ingest(Mock(), RELEASES, KEY)) as test_client:
        yield test_client


def test_swift_and_server_agree_on_fixture_signature_and_vocabulary():
    assert (
        signature(b"{}", KEY, 20000).decode()
        in (PACKAGE / "Tests/TagwerkTelemetryTests/TelemetryTests.swift").read_text()
    )
    assert parse(WIRE, RELEASES).events[1] == {"seq": 2, "offset": 2, "kind": "proposal_accepted"}
    swift = (PACKAGE / "Sources/TagwerkTelemetry/Contract.swift").read_text()
    enum = swift.split("enum Signal:", 1)[1].split("var channel:", 1)[0]
    assert set(re.findall(r'= "([a-z_]+)"', enum)) == USAGE | DIAGNOSTICS
    for kind in USAGE | DIAGNOSTICS:
        channel = "usage" if kind in USAGE else "diagnostics"
        duration = "lt250" if kind in TIMED | DIAGNOSTICS else None
        assert parse(sample(kind, duration, channel), RELEASES).channel == channel


@pytest.mark.parametrize("value", ["", "test:1", "1.0:0", "1.0:1234567", "1.0:1\n", "1.0:1:2"])
def test_malformed_release_configuration_denied(value):
    with pytest.raises(ValueError):
        allowed_releases(value)


@pytest.mark.parametrize(
    "name",
    [
        "name",
        "title",
        "user",
        "url",
        "message",
        "error",
        "account",
        "installation",
        "device",
        "token",
        "ip",
        "prompt",
        "response",
        "model",
        "calendar",
        "contact",
        "image",
        "audio",
        "time",
        "timestamp",
        "locale",
        "religion",
        "health",
        "finance",
        "trace",
        "stack",
        "metadata",
        "extra",
    ],
)
def test_no_arbitrary_fields_at_either_level(client, name, caplog):
    canary = "private-canary@example.invalid"
    for top in (True, False):
        item = json.loads(WIRE)
        target = item if top else item["events"][0]
        target[name] = canary
        body = json.dumps(item).encode()
        response = client.post("/v1/events", content=body, headers=headers(body))
        assert response.status_code == 400
        assert not response.content
    assert canary not in caplog.text


@pytest.mark.parametrize(
    "field,value",
    [
        ("schema", True),
        ("schema", 1.0),
        ("schema", 2),
        ("channel", "diagnostics"),
        ("channel", "any"),
        ("version", "1.0-user"),
        ("build", True),
        ("build", "42"),
        ("build", 99),
        ("session", "00000000-0000-0000-0000-000000000000"),
        ("session", "aa"),
        ("events", []),
        ("events", [{"kind": "task_saved"}] * 21),
        ("events", [None]),
    ],
)
def test_typed_batch(client, field, value):
    body = json.dumps({**json.loads(WIRE), field: value}).encode()
    assert client.post("/v1/events", content=body, headers=headers(body)).status_code == 400


@pytest.mark.parametrize(
    "field,value",
    [
        ("seq", 0),
        ("seq", True),
        ("seq", 121),
        ("seq", 2),
        ("offset", 1),
        ("offset", -1),
        ("offset", 240),
        ("offset", 0.0),
        ("kind", "health_read"),
        ("kind", "bible_open"),
        ("kind", "finance_view"),
        ("kind", "sync_service"),
        ("duration", 250),
        ("duration", None),
        ("duration", "0.5s"),
    ],
)
def test_typed_event(client, field, value):
    data = json.loads(WIRE)
    data["events"][0][field] = value
    body = json.dumps(data).encode()
    assert client.post("/v1/events", content=body, headers=headers(body)).status_code == 400


def test_authentication_bounds_and_no_raw_routes(client):
    assert (
        client.post("/v1/events", content=WIRE, headers={"content-type": "application/json"}).status_code
        == 401
    )
    assert client.post("/v1/events", content=WIRE, headers=headers(WIRE, -1)).status_code == 204
    assert client.post("/v1/events", content=WIRE, headers=headers(WIRE, -2)).status_code == 401
    assert client.post("/v1/events", content=WIRE + b" ", headers=headers(WIRE)).status_code == 401
    for invalid in [
        b"null",
        b"{bad",
        b"[" * 5120,
        b"\xff",
        WIRE.replace(b'"build":42', b'"build":42,"build":42'),
    ]:
        assert client.post("/v1/events", content=invalid, headers=headers(invalid)).status_code == 400
    assert client.post("/v1/events", content=b"a" * 8193, headers=headers(WIRE)).status_code == 413
    assert (
        client.post(
            "/v1/events", content=WIRE, headers={**headers(WIRE), "Content-Type": "text/plain"}
        ).status_code
        == 415
    )
    assert (
        client.post(
            "/v1/events", content=WIRE, headers={**headers(WIRE), "Content-Encoding": "gzip"}
        ).status_code
        == 400
    )
    assert client.post("/v1/events?tag=1", content=WIRE, headers=headers(WIRE)).status_code == 400
    for path in ("/docs", "/openapi.json", "/v1/sessions", "/api/report", "/redoc"):
        assert client.get(path).status_code == 404


def test_abuse_budget_does_not_depend_on_request_identity():
    budget = Budget(2)
    assert [budget.admit(t) for t in (0, 1, 59, 60)] == [True, True, False, True]
    with TestClient(create_ingest(Mock(), RELEASES, KEY, limit=1)) as client:
        assert client.post("/v1/events", content=WIRE, headers=headers(WIRE)).status_code == 204
        assert client.post("/v1/events", content=WIRE, headers=headers(WIRE)).status_code == 429


def test_database_errors_are_opaque(caplog):
    broken = Mock()
    broken.accept.side_effect = RuntimeError("sensitive-canary")
    broken.ready.side_effect = RuntimeError("sensitive-canary")
    with TestClient(create_ingest(broken, RELEASES, KEY)) as client:
        response = client.post("/v1/events", content=WIRE, headers=headers(WIRE))
        assert client.get("/ready").status_code == response.status_code == 503
        assert not response.content
        assert "sensitive-canary" not in caplog.text
