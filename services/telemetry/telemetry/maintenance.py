"""Close UTC periods, prune old data and prepare a bounded review queue even without a dashboard reader."""

import json
import time
from pathlib import Path

from .analysis import report
from .database import Store
from .settings import reporting_enabled, store_for

QUEUE = Path("/status")


def review_keys(payload: dict) -> dict:
    return {"through": payload["through"], "keys": sorted(item["id"] for item in payload["findings"])}


def prepare_review(store: Store, folder: Path, enabled: bool):
    target = folder / "review.json"
    if not enabled:
        target.unlink(missing_ok=True)
        return
    assessment = report(store.snapshot(enabled=True), True)
    if assessment["state"] != "ready":
        target.unlink(missing_ok=True)
        return
    # Only current, deduplicated keys are kept. No history, draft text, counts or evidence goes into this file.
    state = {**review_keys(assessment), "minute": int(time.time() // 60)}
    temporary = folder / "review.tmp"
    temporary.write_text(json.dumps(state), encoding="ascii")
    temporary.replace(target)


def review_current(folder: Path, payload: dict) -> bool:
    try:
        state = json.loads((folder / "review.json").read_text(encoding="ascii"))
        if not isinstance(state, dict) or type(state.get("minute")) is not int:
            return False
        elapsed = int(time.time() // 60) - state.pop("minute")
        # Always reconstruct the evidence from eligible cells. Nothing from the file is reflected back to a reader.
        return 0 <= elapsed <= 180 and state == review_keys(payload)
    except (OSError, ValueError):
        return False


def main():
    store = store_for("maintenance")
    while True:
        try:
            store.maintain()
            prepare_review(store, QUEUE, reporting_enabled())
        except Exception:
            time.sleep(60)
        else:
            time.sleep(3600)


if __name__ == "__main__":
    try:
        main()
    except Exception:
        raise SystemExit("Maintenance unavailable") from None
