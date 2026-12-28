from datetime import date, timedelta

from telemetry.analysis import quantile, report, summarize
from telemetry.database import Snapshot


def row(day, kind, n, build=1, histogram=None):
    return {
        "period": day,
        "version": "1.0",
        "build": build,
        "kind": kind,
        "n": n,
        "channel": "diagnostics" if kind == "sync_offline" else "usage",
        "histogram": histogram,
    }


def test_numerators_and_exclusions_for_decisions_cancellations_and_independent_errors():
    day = date(2026, 12, 21)
    inputs = {
        "day_generated": 50,
        "day_empty": 20,
        "assisted_generated": 30,
        "assisted_cancelled": 10,
        "assisted_failed": 10,
        "proposal_accepted": 30,
        "proposal_discarded": 10,
        "proposal_failed": 20,
        "calendar_system_saved": 20,
        "calendar_cancelled": 10,
        "task_saved": 40,
        "sync_offline": 500,
    }
    summary = summarize([row(day, kind, n) for kind, n in inputs.items()])
    assert summary["rates"] == {
        "planning": {"num": 80, "den": 120},
        "adoption": {"num": 30, "den": 40},
        "cancellation": {"num": 20, "den": 190},
    }
    assert summary["actions"] == 250
    assert summary["errors"] == [{"kind": "sync_offline", "n": 500, "days": 1}]
    assert summarize([row(day, "day_generated", 29)])["rates"]["planning"] is None
    assert quantile([20, 10, 0, 10, 0], 50) == "lt250"
    assert quantile([20, 10, 0, 10, 0], 95) == "lt10000"


def test_repeated_findings_are_stable_bounded_and_withheld_when_not_eligible():
    today = date(2026, 12, 23)
    day = today - timedelta(days=3)
    daily = [
        row(day, "day_generated", 80, 1, [80, 0, 0, 0, 0]),
        row(day, "day_empty", 20, 1),
        row(day, "day_generated", 60, 2, [0, 0, 60, 0, 0]),
        row(day, "day_empty", 40, 2),
        row(day, "sync_offline", 10),
        row(day + timedelta(days=1), "sync_offline", 12),
    ]
    snapshot = Snapshot(today, True, daily, [])
    findings = report(snapshot, True)["findings"]
    assert {item["category"] for item in findings} == {"weekly", "recurring", "rate", "latency"}
    assert report(snapshot, True)["findings"] == findings
    assert len({item["id"] for item in findings}) == len(findings)
    assert report(snapshot, False)["findings"] == []
    assert not report(Snapshot(today, False, daily, []), True)["windows"]
    low = [row(day, "sync_offline", 20), row(day, "day_generated", 20), row(day, "day_empty", 10, 2)]
    assert not report(Snapshot(today, True, low, []), True)["findings"]


def test_repeated_reports_cannot_be_used_to_query_a_user_or_arbitrary_durations():
    today = date(2026, 12, 1)
    day = today - timedelta(days=1)
    data = report(Snapshot(today, True, [row(day, "task_saved", 40, 1, [10, 20, 10, 0, 0])], []), True)
    assert set(data["windows"]) == {"7", "28", "84"}
    item = data["windows"]["28"]["summary"]["timings"][0]
    assert item["median"] == "lt1000" and item["p95"] == "lt3000"
