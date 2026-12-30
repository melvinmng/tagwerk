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


def application() -> FastAPI:
    return FastAPI(
        docs_url=None,
        redoc_url=None,
        openapi_url=None,
        redirect_slashes=False,
        debug=False,
    )


def create_ingest(
    store: Store, releases: frozenset, key: bytes | None, limit: int = 120, *, pilot: bool = False
) -> FastAPI:
    valid_admission = key is None if pilot else key is not None and len(key) == 32
    if not releases or not valid_admission:
        raise ValueError("Missing admission configuration")
    app = application()
    budget = Budget(limit)

    @app.get("/ready")
    def ready():
        try:
            store.ready()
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
            if key is not None and not authenticated(
                bytes(body),
                signatures[0].encode("latin-1"),
                key,
                int(time.time() // 86400),
            ):
                return Response(status_code=401)
            batch = parse(bytes(body), releases)
            if pilot and any(event["kind"] not in PILOT_EVENTS for event in batch.events):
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
