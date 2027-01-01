"""Exercise a disposable endpoint with synthetic batches only, from outside the tailnet."""

import argparse
import http.client
import json
import plistlib
import re
import ssl
import time
from pathlib import Path
from uuid import uuid4


def synthetic_batch(schema):
    return json.dumps(
        {
            "schema": schema,
            "version": "1.0",
            "build": 43 if schema == 2 else 42,
            "channel": "usage",
            "session": str(uuid4()).upper(),
            "events": [
                {"seq": 1, "offset": 0, "kind": "day_generated", "duration": "lt1000"},
                {"seq": 2, "offset": 1, "kind": "focus_start" if schema == 2 else "proposal_accepted"},
            ],
        }
    ).encode()


def probe(host, schema):
    if not re.fullmatch(r"[a-z0-9-]+\.[a-z0-9-]+\.ts\.net", host):
        raise ValueError("Invalid host")
    context = ssl.create_default_context()
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    route = "/v1/events"

    def send(body=b"{}", token="request", path=route, method="POST", *, reuse=None):
        connection = reuse or http.client.HTTPSConnection(host, 10000, timeout=10, context=context)
        try:
            headers = {"Content-Type": "application/json"}
            if token:
                headers["X-Tagwerk-Ticket"] = token
            connection.request(method, path, body=body, headers=headers)
            response = connection.getresponse()
            response.read(8192)
            return response.status, response.getheader("X-Tagwerk-Ticket")
        finally:
            if reuse is None:
                connection.close()

    def ticket():
        code, token = send()
        assert code == 200 and re.fullmatch("[0-9a-f]{48}", token or "")
        return token

    for path in ("/", "/ready", "/api/report", "/status", "/jira", "/v1/events/", "/v1/../v1/events"):
        assert send(path=path)[0] in (400, 404)
    assert send(path=route + "?extra=x")[0] == 400
    assert send(method="GET")[0] == 405
    assert send(token=None)[0] == 403
    assert send(b"x" * 8193)[0] == 413
    assert send(b'{"note":"synthetic"}', ticket())[0] == 400
    body = synthetic_batch(schema)
    permit = ticket()
    assert send(body, permit)[0] == 204
    assert send(body, permit)[0] == 409
    assert send(body, ticket())[0] == 204
    print(
        "Verified HTTPS, isolated paths, validation and single-use tickets. Check two new rows privately."
    )
    # A slow link may stay below the rate limit. Never increase the traffic budget to force a result.
    connection = http.client.HTTPSConnection(host, 10000, timeout=8, context=context)
    try:
        connection.connect()
        start = time.monotonic()
        for _ in range(16):
            if time.monotonic() - start > 8:
                break
            code, _ = send(reuse=connection)
            if code == 429:
                print("Observed rate limiting.")
                return
            assert code == 200
    finally:
        connection.close()
    raise RuntimeError("Rate limiting not observed in the bounded probe")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", type=Path)
    parser.add_argument("--isolated-synthetic-only", action="store_true", required=True)
    parser.add_argument("--schema", type=int, choices=(1, 2), default=1)
    args = parser.parse_args()
    if not __debug__:
        raise SystemExit("Assertions required")
    try:
        probe(plistlib.loads(args.target.read_bytes())["host"], args.schema)
    except Exception as error:
        raise SystemExit("External synthetic check failed: " + type(error).__name__) from None
