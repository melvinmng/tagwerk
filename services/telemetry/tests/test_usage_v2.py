"""Cross-layer checks using fictional releases and the disposable socket-only test database."""

import json
import re
from uuid import uuid4

import psycopg
import pytest
from conftest import PACKAGE, RELEASES, ROOT, WIRE, headers, sample
from fastapi.testclient import TestClient

from telemetry.analysis import report
from telemetry.contract import FEATURES, TIMED, USAGE, allowed_releases, parse
from telemetry.database import NotReady, Store
from telemetry.ingestion import create_ingest


def test_catalog_is_complete_and_matches_the_suppression_units():
    catalog = (ROOT / "dashboard/src/catalog.ts").read_text()
    items = re.findall(r"kind: '([a-z_]+)'", catalog)
    assert len(items) == len(set(items)) and set(items) == USAGE
    migration = (ROOT / "usage-v2.sql").read_text()
    assert set(re.findall(r"'v2([a-z_]+)'", migration)) == USAGE
    sources = (PACKAGE.parents[1] / "Tagwerk").rglob("*.swift")
    app = "\n".join(path.read_text() for path in sources)
    for family, kinds in FEATURES.items():
        for kind in kinds:
            prefix, suffix = kind.split("_")
            assert prefix == family
            assert "." + prefix + suffix.capitalize() in app
    assert all(kind.split("_")[0] not in FEATURES for kind in TIMED)


def test_swift_v2_fixture_requires_an_explicit_build_and_unchanged_diagnostic_schema():
    wire = (PACKAGE / "Tests/TagwerkTelemetryTests/Fixtures/usage-v2.json").read_bytes()
    assert parse(wire, allowed_releases("1.0:42:v2")).schema == 2
    with pytest.raises(ValueError):
        allowed_releases("1.0:42,1.0:42:v2")
    for body in (wire, json.dumps({**json.loads(WIRE), "build": 45}).encode()):
        with pytest.raises(ValueError):
            parse(body, RELEASES)
    for kind in (
        "notes_open",
        "capture_open",
        "health_read",
        "faith_open",
        "finance_open",
        "sleep_start",
        "calendar_write",
        "v2focus_start",
        "chat_text",
        "friends_open",
    ):
        item = json.loads(sample("focus_start", None))
        item["events"][0]["kind"] = kind
        with pytest.raises(ValueError):
            parse(json.dumps(item).encode(), RELEASES)


def test_real_pilot_route_enforces_independent_versions_and_no_extra_fields(database):
    store = Store(lambda: database("tw_ingest"))
    with TestClient(create_ingest(store, RELEASES, None, pilot=True)) as app:

        def send(body):
            grant = {"X-Tagwerk-Pilot": "events-v1", "Content-Type": "application/json"}
            result = app.post("/v1/events", content=b"{}", headers={**grant, "X-Tagwerk-Ticket": "request"})
            ticket = result.headers["X-Tagwerk-Ticket"]
            return app.post(
                "/v1/events", content=body, headers={**grant, "X-Tagwerk-Ticket": ticket}
            ).status_code

        assert app.get("/ready").status_code == 204
        assert send(sample("calendar_saved")) == 400
        assert (
            send(json.dumps({**json.loads(sample("calendar_saved")), "build": 45, "schema": 2}).encode())
            == 204
        )
        assert send(sample("calendar_write", channel="diagnostics", build=45)) == 400
        assert send(sample("sync_offline", channel="diagnostics", build=45)) == 204
        action = json.loads(sample("focus_start", None))
        assert send(json.dumps(action).encode()) == 204
        for changes in ({"schema": 1}, {"build": 42}, {"channel": "diagnostics"}, {"query": "private"}):
            assert send(json.dumps({**action, **changes}).encode()) == 400
        for field in ("duration", "title", "id", "task", "calendar", "ciphertext", "context"):
            event = {**action["events"][0], field: "lt250"}
            assert send(json.dumps({**action, "events": [event]}).encode()) == 400


def test_legacy_migration_and_safe_rollback(database, ingest, maintenance, reporting):
    up, down = ((ROOT / name).read_text() for name in ("usage-v2.sql", "usage-v2-down.sql"))
    with database() as db:
        db.execute(down)
    store = Store(lambda: database("tw_ingest"))
    with pytest.raises(NotReady):
        store.require_usage_v2()
    assert ingest.get("/ready").status_code == 503
    body = sample("focus_start", None)
    assert ingest.post("/v1/events", content=body, headers=headers(body)).status_code == 503
    for _ in range(10):
        body = json.dumps({**json.loads(WIRE), "session": str(uuid4()).upper()}).encode()
        assert ingest.post("/v1/events", content=body, headers=headers(body)).status_code == 204
    with database() as db:
        db.execute(up)
    store.require_usage_v2()
    for kind, n in (("focus_start", 10), ("focus_pause", 1), ("tabs_plan", 10)):
        for _ in range(n):
            body = sample(kind, None)
            assert ingest.post("/v1/events", content=body, headers=headers(body)).status_code == 204
    with database() as db:
        db.execute("UPDATE metrics.samples SET received = CURRENT_DATE - 1")
    maintenance.maintain()
    with database() as db, pytest.raises(psycopg.errors.RaiseException):
        db.execute(down)
    window = report(reporting.snapshot(enabled=True), True)["windows"]["7"]
    assert window["summary"]["usageSchemas"] == [1, 2]
    assert window["summary"]["actions"] == 30
    assert window["summary"]["rates"]["cancellation"] is None
    assert [b["usageSchemas"] for b in window["builds"]] == [[2], [1]]
    assert window["builds"][0]["outcomes"] == {"tabs_plan": 10}
    assert "focus" not in json.dumps(window)


def test_external_check_fixtures_are_distinct_and_version_bound():
    from external_check import synthetic_batch

    releases = allowed_releases("1.0:42,1.0:43:v2")
    old, new = (parse(synthetic_batch(schema), releases) for schema in (1, 2))
    assert old.schema == 1 and new.schema == 2 and old.session != new.session
    assert old.build == 42 and new.build == 43 and new.events[-1]["kind"] == "focus_start"


def test_filter_timer_and_label_actions_are_payload_free_and_version_bound():
    kinds = {*FEATURES["labels"], "tasks_filter", "focus_settings"}
    catalog = (ROOT / "dashboard/src/catalog.ts").read_text()
    for kind in kinds:
        body = sample(kind, None)
        assert parse(body, RELEASES).events == [{"seq": 1, "offset": 0, "kind": kind}]
        unit = "request" if kind in {"labels_create", "labels_edit", "labels_delete"} else "once"
        assert re.search(rf"kind: '{kind}', label: '[^']+', unit: '{unit}'", catalog)
        data = json.loads(body)
        for key in (
            "name",
            "color",
            "id",
            "repository",
            "filter",
            "provider",
            "minutes",
            "preset",
            "apps",
            "token",
            "permission",
            "duration",
        ):
            bad = {**data, "events": [{**data["events"][0], key: "lt250"}]}
            with pytest.raises(ValueError):
                parse(json.dumps(bad).encode(), RELEASES)
        for wrong in ({"schema": 1, "build": 42}, {"schema": 1, "channel": "diagnostics"}):
            with pytest.raises(ValueError):
                parse(json.dumps({**data, **wrong}).encode(), RELEASES)


def test_rare_label_action_withholds_only_its_whole_family(database, ingest, maintenance, reporting):
    for kind, count in (
        ("labels_open", 10),
        ("labels_create", 1),
        ("tasks_filter", 10),
        ("focus_settings", 10),
    ):
        for _ in range(count):
            body = sample(kind, None)
            assert ingest.post("/v1/events", content=body, headers=headers(body)).status_code == 204
    with database() as db:
        db.execute("UPDATE metrics.samples SET received = CURRENT_DATE - 1")
    maintenance.maintain()
    summary = report(reporting.snapshot(enabled=True), True)["windows"]["7"]["summary"]
    assert summary["outcomes"] == {"tasks_filter": 10, "focus_settings": 10}
    assert summary["actions"] == 20
    assert summary["timings"] == [] and summary["errors"] == []
    assert all(value is None for value in summary["rates"].values())
