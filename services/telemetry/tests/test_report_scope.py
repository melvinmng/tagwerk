"""Only synthetic releases in a temporary cluster. No pilot credentials or network access."""

import pytest

from telemetry import settings
from telemetry.database import Store


def test_reporting_requires_a_reviewed_release(monkeypatch):
    monkeypatch.setenv("RELEASE_AGGREGATES", "approved")
    monkeypatch.delenv("DATASET", raising=False)
    assert not settings.reporting_enabled()
    monkeypatch.setenv("DATASET", "approved-pilot")
    monkeypatch.setattr(settings, "BETA_AGGREGATES_V3", frozenset({("1.0", 23)}))
    assert not settings.reporting_enabled()
    monkeypatch.setenv("DATASET", "synthetic")
    assert settings.reporting_enabled()


@pytest.mark.parametrize("role", ["report", "maintenance"])
def test_filter_before_monthly_totals_and_daily_findings(database, monkeypatch, role):
    with database() as db:
        for version, build in [("1.0", 23), ("1.0", 42), ("2.0", 43), ("1.0", 43), ("2.0", 42)]:
            db.execute(
                "INSERT INTO metrics.daily VALUES "
                "(CURRENT_DATE - 1, %s, %s, 'usage', 'day_generated', 20, NULL), "
                "(CURRENT_DATE - 1, %s, %s, 'diagnostics', 'sync_offline', 20, NULL)",
                (version, build, version, build),
            )
            db.execute(
                "INSERT INTO metrics.monthly VALUES "
                "(date_trunc('month', CURRENT_DATE) - interval '1 month', %s, %s, "
                "'usage', 'day_generated', 20, NULL)",
                (version, build),
            )
    monkeypatch.setenv("DATASET", "approved-pilot")
    monkeypatch.setenv("RELEASE_AGGREGATES", "approved")
    monkeypatch.setattr(settings, "secret", lambda _: "unused")
    store = settings.store_for(role)
    store.connect = lambda: database("tw_" + role)
    held = store.snapshot(enabled=True)
    assert held.healthy and not held.daily and not held.monthly
    allowed = frozenset({("1.0", 42), ("2.0", 43)})
    monkeypatch.setattr(settings, "BETA_AGGREGATES_V3", allowed | {("1.0", 23)})
    assert settings.reporting_enabled()
    scoped = Store(store.connect, report_scope=settings.report_scope())
    report = scoped.snapshot(enabled=True)
    assert {(r["version"], r["build"], r["channel"]) for r in report.daily} == {
        (version, build, channel) for version, build in allowed for channel in ("usage", "diagnostics")
    }
    assert [r["n"] for r in report.monthly] == [40]
    monkeypatch.setenv("RELEASE_AGGREGATES", "held")
    assert not settings.reporting_enabled()
    hidden = scoped.snapshot(enabled=False)
    assert not hidden.daily and not hidden.monthly


@pytest.mark.parametrize("role", ["report", "maintenance"])
def test_build_24_excludes_previous_policy_and_unreviewed_pairs(database, monkeypatch, role):
    monkeypatch.setenv("DATASET", "approved-pilot")
    monkeypatch.setenv("RELEASE_AGGREGATES", "approved")
    monkeypatch.setattr(settings, "secret", lambda _: "unused")
    with database() as db:
        for version, build in [("1.0", 23), ("1.0", 24), ("1.0", 25), ("2.0", 24)]:
            db.execute(
                "INSERT INTO metrics.daily VALUES "
                "(CURRENT_DATE - 1, %s, %s, 'usage', 'day_generated', 20, NULL)",
                (version, build),
            )
            db.execute(
                "INSERT INTO metrics.monthly VALUES "
                "(date_trunc('month', CURRENT_DATE) - interval '1 month', %s, %s, "
                "'usage', 'day_generated', 20, NULL)",
                (version, build),
            )
    store = settings.store_for(role)
    store.connect = lambda: database("tw_" + role)
    assert settings.reporting_enabled()
    report = store.snapshot(enabled=True)
    assert [(r["version"], r["build"], r["n"]) for r in report.daily] == [("1.0", 24, 20)]
    assert [r["n"] for r in report.monthly] == [20]
    monkeypatch.setenv("RELEASE_AGGREGATES", "held")
    assert not settings.reporting_enabled()
