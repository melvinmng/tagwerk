"""Start exactly one role with a single rate budget. Error responses and logs must contain no request details."""

import logging
import os
from pathlib import Path

import uvicorn

from .contract import allowed_releases
from .ingestion import create_ingest
from .settings import admission_key, reporting_enabled, secret, store_for


def main():
    logging.disable(logging.CRITICAL)
    role = os.environ["ROLE"]
    if role == "ingest":
        pilot = os.environ.get("DATASET") == "approved-pilot"
        app = create_ingest(
            store_for(role),
            allowed_releases(os.environ["RELEASES"]),
            None if pilot else admission_key(),
            pilot=pilot,
        )
    elif role == "report":
        from .reporting import create_report

        app = create_report(
            store_for(role),
            secret("dashboard"),
            Path("/srv/dist"),
            Path("/status"),
            enabled=reporting_enabled(),
            synthetic=os.environ.get("DATASET") != "approved-pilot",
        )
    else:
        raise ValueError("Unknown role")
    uvicorn.run(
        app,
        host="0.0.0.0",
        port=8000,
        access_log=False,
        log_config=None,
        proxy_headers=False,
        server_header=False,
        date_header=False,
        limit_concurrency=12,
        timeout_keep_alive=3,
        ws="none",
    )


if __name__ == "__main__":
    try:
        main()
    except Exception:
        raise SystemExit("Service could not start") from None
