"""Serve an ASGI application temporarily on a private loopback socket."""

import socket
import threading
from contextlib import contextmanager

import uvicorn


@contextmanager
def serve(app):
    ready = threading.Event()

    class TestServer(uvicorn.Server):
        async def startup(self, sockets=None):
            await super().startup(sockets)
            ready.set()

    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        settings = uvicorn.Config(app, access_log=False, log_config=None, log_level="critical", ws="none")
        server = TestServer(settings)
        thread = threading.Thread(target=server.run, kwargs={"sockets": [sock]}, daemon=True)
        thread.start()
        try:
            assert ready.wait(8)
            yield "http://127.0.0.1:" + str(sock.getsockname()[1])
        finally:
            server.should_exit = True
            thread.join(10)
            assert not thread.is_alive()
