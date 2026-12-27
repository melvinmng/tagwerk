import asyncio
import base64
import hmac
from pathlib import Path

from fastapi import Request, Response
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles
from starlette.concurrency import run_in_threadpool

from .analysis import report
from .database import Store
from .ingestion import application
from .maintenance import review_current
from .watchdog import status


def create_report(
    store: Store,
    password: str,
    static: Path,
    health: Path,
    *,
    enabled: bool = False,
    synthetic: bool = True,
):
    if len(password) < 32:
        raise ValueError("Missing dashboard credentials")
    expected = b"Basic " + base64.b64encode(("review:" + password).encode("ascii"))
    app = application()

    @app.middleware("http")
    async def private(request: Request, call_next):
        headers = {
            "Cache-Control": "no-store",
            "Referrer-Policy": "no-referrer",
            "X-Content-Type-Options": "nosniff",
            "Content-Security-Policy": "default-src 'self'; style-src 'self'; img-src 'self' data:; "
            "frame-ancestors 'none'; base-uri 'none'; form-action 'none'; object-src 'none'",
        }
        if request.url.path != "/ready":
            received = request.headers.getlist("authorization")
            if len(received) != 1 or not hmac.compare_digest(received[0].encode("latin-1"), expected):
                return Response(
                    status_code=401,
                    headers={**headers, "WWW-Authenticate": 'Basic realm="Tagwerk"'},
                )
        if request.method not in {"GET", "HEAD"} or request.scope["query_string"]:
            return Response(status_code=400, headers=headers)
        try:
            response = await call_next(request)
        except Exception:
            return Response(status_code=503, headers=headers)
        response.headers.update(headers)
        return response

    @app.get("/ready")
    def ready():
        try:
            snapshot = store.snapshot(enabled=False)
            return Response(status_code=204 if snapshot.healthy else 503)
        except Exception:
            return Response(status_code=503)

    def build_report() -> bytes:
        snapshot = store.snapshot(enabled=enabled)
        payload = report(snapshot, enabled)
        payload["synthetic"] = synthetic
        payload["services"] = status(health)
        if payload["state"] == "ready" and not review_current(health, payload):
            payload["findings"] = []
            payload["services"].append("review")
        return JSONResponse(payload).body

    # One bounded snapshot per worker even if several tabs refresh together. Only the serialized
    # aggregate can be shared, and later requests must check permissions and health again.
    preparing: asyncio.Task[bytes | None] | None = None

    async def prepare() -> bytes | None:
        nonlocal preparing
        try:
            return await run_in_threadpool(build_report)
        except Exception:
            return None
        finally:
            preparing = None

    @app.get("/api/report")
    async def dashboard():
        nonlocal preparing
        if preparing is None:
            preparing = asyncio.create_task(prepare())
        body = await asyncio.shield(preparing)
        if body is None:
            return Response(status_code=503)
        return Response(content=body, media_type="application/json")

    app.mount("/", StaticFiles(directory=static, html=True))
    return app
