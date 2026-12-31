"""Independent, local-only service checks. The file stores only bounded health counters."""

import http.client
import json
import ssl
import sys
import time
from pathlib import Path

TARGETS = ("ingest", "report", "edge")
ROOT = Path("/status")


def probe(connection: http.client.HTTPConnection, path: str, expected: int) -> bool:
    try:
        connection.request("GET", path)
        return connection.getresponse().status == expected
    finally:
        connection.close()


def available(target: str) -> bool:
    try:
        if target == "edge":
            context = ssl.create_default_context(cafile="/run/secrets/tls_cert")
            # Exercise both TLS listeners without transmitting credentials or generating test events.
            return all(
                probe(http.client.HTTPSConnection("edge", port, timeout=5, context=context), path, status)
                for port, path, status in ((8443, "/v1/events", 405), (9443, "/api/report", 401))
            )
        return probe(http.client.HTTPConnection(target, 8000, timeout=5), "/ready", 204)
    except (OSError, ValueError, http.client.HTTPException):
        return False


def update(root: Path, checks: dict[str, bool]):
    previous = load(root).get("failures", {})
    failures = {name: 0 if checks[name] else min(3, previous.get(name, 0) + 1) for name in TARGETS}
    data = {"minute": int(time.time() // 60), "failures": failures}
    tmp = root / "health.tmp"
    tmp.write_text(json.dumps(data), encoding="ascii")
    tmp.replace(root / "health.json")


def load(root: Path) -> dict:
    try:
        data = json.loads((root / "health.json").read_text(encoding="ascii"))
    except (OSError, ValueError):
        return {}
    if not isinstance(data, dict) or type(data.get("minute")) is not int:
        return {}
    failures = data.get("failures")
    if not isinstance(failures, dict) or failures.keys() != set(TARGETS):
        return {}
    if any(type(n) is not int or not 0 <= n <= 3 for n in failures.values()):
        return {}
    return data


def status(root: Path) -> list[str]:
    data = load(root)
    if not 0 <= int(time.time() // 60) - data.get("minute", 0) <= 3:
        return ["watchdog"]
    return [name for name in TARGETS if data.get("failures", {}).get(name, 3) >= 3]


if __name__ == "__main__":
    if "--require-ingest" in sys.argv:
        sys.exit(0 if available("ingest") else 1)
    if "--check" in sys.argv:
        failures = status(ROOT)
        print("Unavailable: " + ", ".join(failures) if failures else "Healthy")
        sys.exit(int(bool(failures)))
    while True:
        update(ROOT, {name: available(name) for name in TARGETS})
        time.sleep(60)
