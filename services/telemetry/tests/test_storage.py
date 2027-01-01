import asyncio
import json
from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta
from unittest.mock import Mock
from uuid import uuid4

import httpx2 as httpx
import psycopg
import pytest
from conftest import PASSWORD, WIRE, headers, sample
from fastapi.testclient import TestClient

from telemetry.analysis import report
from telemetry.contract import DIAGNOSTICS, TIMED, USAGE
from telemetry.reporting import create_report
from telemetry.watchdog import status, update


def upload(client, body):
    return client.post("/v1/events", content=body, headers=headers(body)).status_code


def close_day(database, days=1):
    with database() as conn:
        conn.execute(
            "UPDATE metrics.samples SET received = CURRENT_DATE - %s WHERE received = CURRENT_DATE", (days,)
        )


def test_qualified_swift_batch_to_private_report_and_concurrent_replay(
    database, ingest, maintenance, reporting, tmp_path
):
    with ThreadPoolExecutor(max_workers=4) as executor:
        assert list(executor.map(lambda _: upload(ingest, WIRE), range(6))) == [204] * 6
    with database() as db:
        assert db.execute("SELECT COUNT(*) FROM metrics.samples").fetchone()[0] == 2
    for _ in range(39):
        item = {**json.loads(WIRE), "session": str(uuid4()).upper()}
        assert upload(ingest, json.dumps(item).encode()) == 204
    maintenance.maintain()
    assert not reporting.snapshot(enabled=True).daily
    close_day(database)
    maintenance.maintain()
    maintenance.maintain()
    assert upload(ingest, WIRE) == 204
    update(tmp_path, {"ingest": True, "report": True, "edge": True})
    (tmp_path / "index.html").write_text("<html>Dashboard</html>")
    with TestClient(create_report(reporting, PASSWORD, tmp_path, tmp_path, enabled=True)) as app:
        for route in ["/", "/api/report", "/api/events", "/assets/index.js"]:
            assert app.get(route).status_code == 401
        auth = ("review", PASSWORD)
        assert app.get("/api/report?session=x", auth=auth).status_code == 400
        assert app.get("/api/events", auth=auth).status_code == 404
        assert app.get("/", auth=auth).status_code == 200
        response = app.get("/api/report", auth=auth)
        assert response.status_code == 200
        assert response.headers["cache-control"] == "no-store"
        assert "frame-ancestors 'none'" in response.headers["content-security-policy"]
        assert "11111111-2222" not in response.text
        assert '"session":' not in response.text and '"offset":' not in response.text
        summary = response.json()["windows"]["7"]["summary"]
        assert summary["actions"] == 80
        assert summary["rates"]["adoption"] == {"num": 40, "den": 40}
        assert summary["rates"]["planning"] == {"num": 40, "den": 40}
        assert summary["timings"][0]["median"] == summary["timings"][0]["p95"] == "lt1000"
    with TestClient(create_report(reporting, PASSWORD, tmp_path, tmp_path)) as app:
        held = app.get("/api/report", auth=auth).json()
        assert held["state"] == "held" and not held["windows"] and not held["findings"]


def test_concurrent_reports_share_one_snapshot_and_never_serve_a_cached_result(
    database, reporting, tmp_path
):
    # Stress the report with every kind and build, even above the daily intake quota.
    usage = {"v2" + kind for kind in USAGE}
    timed = sorted("v2" + kind for kind in TIMED)
    with database() as conn:
        conn.execute(
            """
            INSERT INTO metrics.daily
            SELECT CURRENT_DATE - age, '1.0', build,
                   CASE WHEN kind = ANY(%s) THEN 'usage' ELSE 'diagnostics' END,
                   kind, CASE WHEN kind = ANY(%s) THEN 50 ELSE 10 END,
                   CASE WHEN kind = ANY(%s) THEN ARRAY[10,10,10,10,10] END
            FROM generate_series(1,88) AS age, generate_series(1,32) AS build, unnest(%s::text[]) AS kind
            """,
            (sorted(usage), timed, timed, sorted(usage | DIAGNOSTICS)),
        )
        conn.execute("""
            INSERT INTO metrics.monthly
            SELECT date_trunc('month', CURRENT_DATE) - make_interval(months => age),
                   version, build, channel, kind, n, histogram
            FROM metrics.daily, generate_series(1,22) AS age
            WHERE period = CURRENT_DATE - 1
        """)
    observed = Mock(wraps=reporting)
    app = create_report(observed, PASSWORD, tmp_path, tmp_path, enabled=True)

    async def read_together():
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="https://test", auth=("review", PASSWORD)
        ) as client:
            responses = await asyncio.gather(*(client.get("/api/report") for _ in range(12)))
            assert all(response.status_code == 200 for response in responses)
            assert len({response.content for response in responses}) == 1
            assert observed.snapshot.call_count == 1
            result = responses[0].json()
            day_total = (10 * len(usage) + 40 * len(TIMED)) * 32
            assert len(result["windows"]["84"]["builds"]) == 32
            assert result["windows"]["84"]["summary"]["actions"] == 84 * day_total
            assert len(result["months"]) == 22
            assert all(month["actions"] == day_total for month in result["months"])
            observed.snapshot.side_effect = RuntimeError("sensitive-canary")
            failure = await client.get("/api/report")
            assert failure.status_code == 503 and not failure.content
            observed.snapshot.side_effect = None
            assert (await client.get("/api/report")).status_code == 200
            assert observed.snapshot.call_count == 3

    asyncio.run(read_together())


def test_private_cells_suppress_complements_and_sparse_durations(database, ingest, maintenance, reporting):
    # A high event count in a single session must never unlock reporting.
    repeated = json.loads(WIRE)
    repeated["events"] = [
        {"seq": seq, "kind": "task_saved", "offset": 0, "duration": "lt250"} for seq in range(1, 21)
    ]
    assert upload(ingest, json.dumps(repeated).encode()) == 204
    for number in range(12):
        assert upload(ingest, sample("proposal_accepted", None)) == 204
        assert upload(ingest, sample("day_generated", "lt1000" if number else "gte10000")) == 204
        if number < 9:
            assert upload(ingest, sample("sync_service", "lt1000", "diagnostics")) == 204
    assert upload(ingest, sample("proposal_discarded", None)) == 204
    close_day(database)
    maintenance.maintain()
    rows = reporting.snapshot(enabled=True).daily
    assert [(r["kind"], r["n"], r["histogram"]) for r in rows] == [("day_generated", 12, None)]
    summary = report(reporting.snapshot(enabled=True), True)["windows"]["7"]["summary"]
    assert summary["rates"]["planning"] is None
    assert summary["errors"] == [] and summary["timings"] == []


def test_role_isolation_and_closed_vocabulary(database, ingest):
    for role in ["tw_ingest", "tw_report", "tw_maintenance"]:
        with database(role) as conn, pytest.raises(psycopg.errors.InsufficientPrivilege):
            conn.execute("SELECT * FROM metrics.samples")
    with database("tw_ingest") as conn, pytest.raises(psycopg.errors.InsufficientPrivilege):
        conn.execute("SELECT * FROM metrics.daily")
    with database("tw_report") as conn, pytest.raises(psycopg.errors.InsufficientPrivilege):
        conn.execute("SELECT metrics.maintain()")
    for kind in DIAGNOSTICS | USAGE:
        body = sample(
            kind,
            "lt250" if kind in DIAGNOSTICS | TIMED else None,
            "diagnostics" if kind in DIAGNOSTICS else "usage",
        )
        assert upload(ingest, body) == 204
    with database() as db, pytest.raises(psycopg.errors.CheckViolation):
        db.execute("UPDATE metrics.samples SET kind = 'raw_message'")


def test_no_cross_purpose_session_and_stale_retention_closes_ingestion(database, ingest, reporting):
    assert upload(ingest, WIRE) == 204
    altered = json.loads(sample("sync_offline", "lt250", "diagnostics"))
    altered["session"] = json.loads(WIRE)["session"]
    assert upload(ingest, json.dumps(altered).encode()) == 400
    with database() as db:
        db.execute("UPDATE metrics.budget SET n = 20000")
    assert upload(ingest, sample()) == 429
    with database() as db:
        assert db.execute("SELECT COUNT(*) FROM metrics.samples").fetchone()[0] == 2
        db.execute("UPDATE metrics.health SET maintained_at = now() - interval '25 hours'")
    assert upload(ingest, sample()) == 503
    assert report(reporting.snapshot(enabled=True), True)["state"] == "stale"


def test_retention_utc_boundaries_and_monthly_histogram(database, ingest, maintenance, reporting):
    for _ in range(10):
        assert upload(ingest, sample()) == 204
    with database() as conn:
        conn.execute("UPDATE metrics.samples SET received = CURRENT_DATE - 21")
        conn.execute("""
            INSERT INTO metrics.daily
            SELECT d, '1.0', 43, 'usage', 'task_saved', 40, ARRAY[10,20,10,0,0]
            FROM (VALUES (CURRENT_DATE - 90), (CURRENT_DATE - 89), (CURRENT_DATE - 88),
                        (date_trunc('month', CURRENT_DATE)::date - 1),
                        (date_trunc('month', CURRENT_DATE)::date - 2)) AS dates(d)
        """)
        conn.execute("""
            INSERT INTO metrics.monthly
            SELECT date_trunc('month', CURRENT_DATE) - make_interval(months => m), '1.0', 1,
                   'usage', 'task_saved', 20, ARRAY[20,0,0,0,0] FROM generate_series(22,24) AS m
        """)
    maintenance.maintain()
    maintenance.maintain()
    snapshot = reporting.snapshot(enabled=True)
    with database() as conn:
        assert conn.execute("SELECT count(*) FROM metrics.samples").fetchone()[0] == 0
        assert conn.execute("SELECT max(CURRENT_DATE - period) FROM metrics.daily").fetchone()[0] == 88
        assert conn.execute("SELECT count(*) FROM metrics.monthly WHERE build = 1").fetchone()[0] == 1
        assert conn.execute("SELECT n, histogram FROM metrics.monthly WHERE build = 43").fetchone() == (
            80,
            [20, 40, 20, 0, 0],
        )
        for table in ("daily", "monthly"):
            assert not conn.execute(
                "SELECT column_name FROM information_schema.columns WHERE table_schema='metrics' "
                "AND table_name=%s AND column_name IN ('session','step','received','seq')",
                (table,),
            ).fetchall()
    assert min(row["period"] for row in snapshot.daily) == snapshot.today - timedelta(days=88)
    assert all("build" not in row and row["histogram"] is None for row in snapshot.monthly)
    # The ten build 42 samples aged by 21 days also qualify when they fall in the last closed month.
    includes_previous_batch = (snapshot.today - timedelta(days=21)).month != snapshot.today.month
    expected_actions = 80 + (10 if includes_previous_batch else 0)
    assert report(snapshot, True)["months"][-1]["actions"] == expected_actions


def test_bounded_watchdog_and_recovery(tmp_path):
    assert status(tmp_path) == ["watchdog"]
    for _ in range(2):
        update(tmp_path, {"ingest": False, "report": True, "edge": True})
        assert status(tmp_path) == []
    for _ in range(4):
        update(tmp_path, {"ingest": False, "report": True, "edge": True})
        assert status(tmp_path) == ["ingest"]
    update(tmp_path, {"ingest": True, "report": True, "edge": True})
    assert not status(tmp_path)
    for _ in range(3):
        update(tmp_path, {"ingest": True, "report": True, "edge": False})
    assert status(tmp_path) == ["edge"]
    for malformed in (None, [], {"minute": 0}, {"minute": "invalid"}, {"minute": 0, "failures": []}):
        (tmp_path / "health.json").write_text(json.dumps(malformed))
        assert status(tmp_path) == ["watchdog"]
        update(tmp_path, {"ingest": True, "report": True, "edge": True})
        assert not status(tmp_path)


def test_scheduled_review_is_bounded_revalidated_and_cleared_on_hold(
    database, reporting, maintenance, tmp_path
):
    from telemetry.maintenance import prepare_review

    with database() as conn:
        for age in (1, 2):
            conn.execute(
                "INSERT INTO metrics.daily VALUES(CURRENT_DATE - %s::int,'1.0',42,'diagnostics','sync_offline',11,NULL)",
                (age,),
            )
    update(tmp_path, {"ingest": True, "report": True, "edge": True})
    queue = tmp_path / "review.json"
    with TestClient(create_report(reporting, PASSWORD, tmp_path, tmp_path, enabled=True)) as app:

        def read():
            return app.get("/api/report", auth=("review", PASSWORD)).json()

        assert read()["services"] == ["review"] and read()["findings"] == []
        for _ in range(2):
            prepare_review(maintenance, tmp_path, True)
            assert len(read()["findings"]) == 1
        data = json.loads(queue.read_text())
        assert set(data) == {"minute", "keys", "through"} and len(data["keys"]) == 1
        assert read()["findings"][0]["id"] == data["keys"][0]
        queue.write_text(json.dumps({**data, "keys": ["private test text"]}))
        assert "private test text" not in str(read()) and read()["findings"] == []
        for value in (None, {}, {"minute": "invalid"}, {**data, "minute": 0}):
            queue.write_text(json.dumps(value))
            assert read()["services"] == ["review"] and not read()["findings"]
        prepare_review(maintenance, tmp_path, False)
        assert not queue.exists()
