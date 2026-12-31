"""A signed Swift fixture travels through the real routes, role-scoped PostgreSQL, rollups and built React page."""

import json
import os
from pathlib import Path
from uuid import uuid4

from conftest import PASSWORD, ROOT, WIRE, headers
from http_server import serve
from offline_demo import write_demo
from playwright.sync_api import expect, sync_playwright

from telemetry.maintenance import prepare_review
from telemetry.reporting import create_report
from telemetry.watchdog import update


def populate(database, ingest, maintenance):
    # Exercise the real wire first. Only the owner of the ephemeral test cluster advances the receipt day.
    for index in range(40):
        body = (
            WIRE
            if index == 0
            else json.dumps({**json.loads(WIRE), "session": str(uuid4()).upper()}).encode()
        )
        response = ingest.post("/v1/events", content=body, headers=headers(body))
        assert response.status_code == 204
    with database() as db:
        db.execute("UPDATE metrics.samples SET received = CURRENT_DATE - 1")
    maintenance.maintain()
    # Other closed cells cover every view while keeping this test quick on a Pi.
    with database() as db:
        rows = []
        # Include four complete preceding months. Derive their totals from the same outcomes as the day views.
        first_day = db.execute(
            "SELECT CURRENT_DATE - (date_trunc('month', CURRENT_DATE) - interval '4 months')::date"
        ).fetchone()[0]
        for days in range(1, first_day + 1):
            if days % 28 in (5, 23):
                continue
            scale = (days * 37) % 65 + 40
            build = 43 if days <= 10 else 42 if days <= 28 else 41
            high = build == 43
            for kind, count, hist in [
                ("day_generated", scale, [0, 0, scale, 0, 0] if high else [scale, 0, 0, 0, 0]),
                ("day_empty", 30 if high else 10, None),
                ("task_saved", scale + 20, [scale, 20, 0, 0, 0]),
                ("task_cancelled", 10, None),
                ("assisted_generated", scale - 10, [0, 0, scale - 30, 20, 0]),
                ("assisted_cancelled", 11, None),
                ("proposal_accepted", scale, None),
                ("proposal_discarded", 30 if high else 10, None),
                ("calendar_saved", scale - 20, [0, scale - 20, 0, 0, 0]),
                ("calendar_system_saved", 10, None),
                ("v2focus_start", 12 if high else 0, None),
                ("sync_completed", scale + 30, [scale - 10, 20, 10, 10, 0]),
                ("sync_offline", 10 + (days % 4), None),
                ("calendar_write", 10 if days in (3, 9, 13) else 0, None),
            ]:
                if count:
                    channel = "diagnostics" if kind in {"sync_offline", "calendar_write"} else "usage"
                    if high and channel == "usage" and not kind.startswith("v2"):
                        kind = "v2" + kind
                    rows.append((days, build, channel, kind, count, hist))
        with db.cursor() as cur:
            cur.executemany(
                "INSERT INTO metrics.daily VALUES(CURRENT_DATE - %s::int,'1.0', %s,%s,%s,%s,%s)", rows
            )
        db.execute(
            "INSERT INTO metrics.monthly SELECT date_trunc('month', period)::date, version, build, channel, "
            "kind, sum(n), NULL FROM metrics.daily WHERE period < date_trunc('month', CURRENT_DATE) "
            "GROUP BY 1, 2, 3, 4, 5 ON CONFLICT DO NOTHING"
        )
        db.execute("DELETE FROM metrics.daily WHERE period <= CURRENT_DATE - 89")


def test_dashboard_mobile_and_desktop(database, ingest, maintenance, reporting, tmp_path):
    static = ROOT / "dashboard/dist"
    assert (static / "index.html").is_file(), "Build the dashboard before running this test."
    prepare_review(maintenance, tmp_path, enabled=True)
    update(tmp_path, {"ingest": True, "report": True, "edge": True})
    app = create_report(reporting, PASSWORD, static, tmp_path, enabled=True)
    screenshots = Path(os.environ.get("DASHBOARD_SCREENSHOTS", tmp_path))
    screenshots.mkdir(parents=True, exist_ok=True)
    with serve(app) as base, sync_playwright() as playwright:
        browser = playwright.chromium.launch(channel=os.environ.get("CHROME_CHANNEL"))
        try:
            context = browser.new_context(http_credentials={"username": "review", "password": PASSWORD})
            page = context.new_page()
            errors, external = [], []
            page.on("pageerror", lambda error: errors.append(str(error)))
            page.on(
                "request",
                lambda request: (
                    external.append(request.url) if not request.url.startswith(base + "/") else None
                ),
            )
            page.goto(base, wait_until="networkidle")
            expect(page.get_by_text("No usage group", exact=False)).to_be_visible()
            populate(database, ingest, maintenance)
            prepare_review(maintenance, tmp_path, enabled=True)
            page.get_by_role("button", name="Refresh report").click()
            expect(page.get_by_role("heading", name="Feature use")).to_be_visible()
            expect(page.get_by_text("Synthetic data")).to_be_visible()
            expect(page.locator(".total strong")).not_to_have_text("—")
            page.evaluate("document.fonts.ready")
            for width in (1440, 768, 390, 320):
                page.set_viewport_size({"width": width, "height": 920})
                assert page.evaluate(
                    "document.documentElement.scrollWidth <= document.documentElement.clientWidth"
                )
                last_day = page.locator(".columns button").last.get_attribute("aria-label").split(",")[0]
                expect(page.locator(".axis span:visible").last).to_have_text(last_day)
                assert page.locator("table:visible").evaluate_all(
                    "(tables) => tables.every(t => t.scrollWidth <= t.parentElement.clientWidth + 1)"
                )
                page.screenshot(path=screenshots / f"dashboard-{width}.png", full_page=True)
                expect(page.locator("nav a").last).to_be_in_viewport()
            page.get_by_role("button", name="7 days").click()
            expect(page.locator(".columns button")).to_have_count(7)
            page.locator(".columns button").first.focus()
            page.keyboard.press("ArrowRight")
            expect(page.locator(".columns button").nth(1)).to_be_focused()
            page.keyboard.press("End")
            expect(page.locator(".columns button").last).to_be_focused()
            page.keyboard.press("Home")
            expect(page.locator(".columns button").first).to_be_focused()
            page.locator(".filters select").select_option(label="1.0 (42)")
            expect(page.locator(".total strong")).to_have_text("80")
            page.locator(".rate summary").first.click()
            expect(page.get_by_text("Runs with a new proposal", exact=False)).to_be_visible()
            page.get_by_role("button", name="84 days").click()
            expect(page.locator(".columns button")).to_have_count(84)
            expect(page.locator(".filters select option")).to_have_count(4)
            page.get_by_label("Filter features").fill("Focus timer")
            expect(page.locator(".feature summary")).to_have_count(1)
            page.locator(".feature summary").click()
            expect(page.locator(".feature dd").first).not_to_have_text("—")
            expect(page.locator(".feature dd").nth(1)).to_have_text("0")
            page.locator("#builds select").first.select_option("focus_pause")
            cells = page.locator('#builds td[data-label="Feature"]')
            expect(cells.first).to_have_text("0")
            expect(cells.last).to_have_text("Outside scope")
            page.locator(".feature summary").click()
            page.get_by_label("Filter features").fill("")
            page.locator(".feature summary").first.click()
            expect(page.locator(".feature[open] dl")).to_be_visible()
            page.locator(".months summary").click()
            expect(page.locator(".months tbody tr")).to_have_count(4)
            page.get_by_text("Review GitHub issue draft").first.click()
            with page.expect_download() as downloaded:
                page.get_by_role("button", name="Save Markdown draft").first.click()
            path = downloaded.value.path()
            text = path.read_text()
            assert "Synthetic test" in text and "11111111-2222" not in text
            assert not external and not errors
            # An optional standalone acceptance copy uses only this disposable cluster's fixture.
            demo = tmp_path / "review.html"
            payload = page.request.get(base + "/api/report").json()
            write_demo(static, payload, demo)
            offline = browser.new_page(viewport={"width": 390, "height": 844}, offline=True)
            offline.on("pageerror", lambda error: errors.append(str(error)))
            offline.on(
                "request",
                lambda request: external.append(request.url) if request.url.startswith("http") else None,
            )
            offline.goto(demo.as_uri())
            expect(offline.get_by_role("heading", name="Feature use")).to_be_visible()
            expect(offline.get_by_text("Synthetic data")).to_be_visible()
            offline.get_by_role("button", name="7 days").click()
            expect(offline.locator(".columns button")).to_have_count(7)
            assert offline.locator(".brand img").evaluate("img => img.naturalWidth > 0")
            offline.get_by_text("Review GitHub issue draft").first.click()
            with offline.expect_download() as downloaded:
                offline.get_by_role("button", name="Save Markdown draft").first.click()
            assert "Synthetic test" in downloaded.value.path().read_text()
            assert not external and not errors
            if os.environ.get("DASHBOARD_EXPORT") == "1":
                (ROOT / "dashboard/review.html").write_bytes(demo.read_bytes())
            offline.close()
            page.route("**/api/report", lambda route: route.abort())
            page.get_by_role("button", name="Refresh report").click()
            expect(page.get_by_role("alert")).to_contain_text("Report unavailable")
        finally:
            browser.close()
