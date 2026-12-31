import secrets
import time
from collections import deque
from threading import Lock

import psycopg
from fastapi import FastAPI, Request, Response
from starlette.concurrency import run_in_threadpool

from .contract import DIAGNOSTICS, FAMILIES, MAX_BYTES, authenticated, parse
from .database import Store

PILOT_EVENTS = frozenset(
    kind for name in ("day", "assisted", "proposal", "task", "sync") for kind in FAMILIES[name]
) | (DIAGNOSTICS - {"calendar_write"})


class Budget:
    """One bounded process-wide window, independent of client address, session and header values."""

    def __init__(self, limit: int):
        self.limit = limit
        self.window = deque()
        self.lock = Lock()

    def admit(self, now: float) -> bool:
        with self.lock:
            while self.window and self.window[0] <= now - 60:
                self.window.popleft()
            if len(self.window) >= self.limit:
                return False
            self.window.append(now)
            return True


class Tickets:
    """One-use delivery permits, independent of user, IP or device. Never attest app identity."""

    def __init__(self):
        self.pending: dict[str, float] = {}

    def issue(self, now: float) -> str | None:
        self.pending = {token: expiry for token, expiry in self.pending.items() if expiry > now}
        if len(self.pending) >= 60:
            return None
        token = secrets.token_hex(24)
        self.pending[token] = now + 60
        return token

    def consume(self, token: str, now: float) -> bool:
        return len(token) == 48 and self.pending.pop(token, 0) > now


def application() -> FastAPI:
    return FastAPI(
        docs_url=None,
        redoc_url=None,
        openapi_url=None,
        redirect_slashes=False,
        debug=False,
    )


def create_ingest(
    store: Store,
    releases: dict[tuple[str, int], int],
    key: bytes | None,
    limit: int = 120,
    *,
    pilot: bool = False,
) -> FastAPI:
    valid_admission = key is None if pilot else key is not None and len(key) == 32
    if not releases or not valid_admission:
        raise ValueError("Missing admission configuration")
    app = application()
    budget = Budget(limit)
    tickets = Tickets()

    @app.get("/ready")
    def ready():
        try:
            store.ready()
            if 2 in releases.values():
                store.require_usage_v2()
            return Response(status_code=204)
        except Exception:
            return Response(status_code=503)

    @app.post("/v1/events")
    async def accept(request: Request):
        if not budget.admit(time.monotonic()):
            return Response(status_code=429, headers={"Retry-After": "60"})
        headers = request.headers
        if request.scope["query_string"] or "content-encoding" in headers or "transfer-encoding" in headers:
            return Response(status_code=400)
        if headers.getlist("content-type") != ["application/json"]:
            return Response(status_code=415)
        sizes = headers.getlist("content-length")
        if len(sizes) != 1 or not sizes[0].isascii() or not sizes[0].isdecimal() or len(sizes[0]) > 4:
            return Response(status_code=413)
        size = int(sizes[0])
        if size < 1 or size > MAX_BYTES:
            return Response(status_code=413)
        signatures = headers.getlist("x-tagwerk-signature")
        permit = headers.getlist("x-tagwerk-pilot")
        if pilot:
            if signatures or permit != ["events-v1"]:
                return Response(status_code=403)
        elif permit or len(signatures) != 1:
            return Response(status_code=401)
        body = bytearray()
        try:
            async for chunk in request.stream():
                if len(body) + len(chunk) > size:
                    return Response(status_code=413)
                body.extend(chunk)
            if len(body) != size:
                return Response(status_code=400)
            if pilot:
                # Single event loop, no await between lookup and removal. A restart invalidates all tickets.
                values = headers.getlist("x-tagwerk-ticket")
                if values == ["request"] and body == b"{}":
                    token = tickets.issue(time.monotonic())
                    if token is None:
                        return Response(status_code=429)
                    return Response(headers={"X-Tagwerk-Ticket": token, "Cache-Control": "no-store"})
                if len(values) != 1 or not values[0]:
                    return Response(status_code=403)
                if not tickets.consume(values[0], time.monotonic()):
                    return Response(status_code=409)
            if key is not None and not authenticated(
                bytes(body),
                signatures[0].encode("latin-1"),
                key,
                int(time.time() // 86400),
            ):
                return Response(status_code=401)
            batch = parse(bytes(body), releases)
            if (
                pilot
                and batch.schema == 1
                and any(event["kind"] not in PILOT_EVENTS for event in batch.events)
            ):
                return Response(status_code=400)
        except Exception:
            # Validation details can contain private text. Never use a framework validation response for this route.
            return Response(status_code=400)
        try:
            await run_in_threadpool(store.accept, batch)
        except psycopg.errors.NoDataFound:
            return Response(status_code=429, headers={"Retry-After": "3600"})
        except (psycopg.errors.RaiseException, psycopg.IntegrityError):
            return Response(status_code=400)
        except Exception:
            return Response(status_code=503)
        return Response(status_code=204)

    return app
