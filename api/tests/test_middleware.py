"""Request size checks, request IDs and error responses."""

import asyncio
import logging

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.main import app as real_app
from app.middleware import BodySizeLimitMiddleware
from app.telemetry import request_id


def drive(*, method: str, path: str, headers: list[tuple[bytes, bytes]], max_bytes: int = 10):
    """Run one request through the middleware and return (paths that reached the app, messages)."""
    reached: list[str] = []
    messages: list[dict] = []

    async def inner(scope, receive, send):
        reached.append(scope["path"])
        await send({"type": "http.response.start", "status": 200, "headers": []})
        await send({"type": "http.response.body", "body": b""})

    async def receive():
        return {"type": "http.request", "body": b"", "more_body": False}

    async def send(message):
        messages.append(message)

    middleware = BodySizeLimitMiddleware(
        inner, max_bytes=max_bytes, paths=("/api/documents",), detail="太大"
    )
    asyncio.run(
        middleware(
            {"type": "http", "method": method, "path": path, "headers": headers}, receive, send
        )
    )
    return reached, messages


@pytest.mark.parametrize("method,path,length,expected", [
    ("POST", "/api/documents", 11, 413),
    ("POST", "/api/documents", 10, 200),
    ("POST", "/api/documents", None, 200),  # The upload service counts chunked bodies.
    ("POST", "/api/applications", 1 << 30, 200),
    ("GET", "/api/documents", 1 << 30, 200),
])
def test_declared_size_checked_before_the_app_reads_the_body(method, path, length, expected):
    headers = [] if length is None else [(b"content-length", str(length).encode())]
    reached, messages = drive(method=method, path=path, headers=headers)
    assert reached == ([] if expected == 413 else [path])
    assert messages[0]["status"] == expected


def test_every_response_carries_an_id_and_a_good_incoming_one_is_kept():
    # Not a context manager: that would run the app's shutdown, which closes the shared checkpointer.
    client = TestClient(real_app)
    made = client.get("/api/health").headers["X-Request-ID"]
    kept = client.get("/api/health", headers={"X-Request-ID": "proxy-abc12345"}).headers["X-Request-ID"]
    replaced = client.get("/api/health", headers={"X-Request-ID": "bad id\n"}).headers["X-Request-ID"]
    assert len(made) == 16 and kept == "proxy-abc12345" and replaced != "bad id\n"


def test_an_unhandled_error_answers_500_with_the_id_and_logs_it(caplog):
    request_id.install()
    app = FastAPI()

    @app.get("/boom")
    def boom():
        raise RuntimeError("boom")

    app.add_middleware(request_id.RequestIdMiddleware)
    with caplog.at_level(logging.ERROR, logger="app.telemetry.request_id"):
        with TestClient(app, raise_server_exceptions=False) as client:
            response = client.get("/boom")
    assert response.status_code == 500
    rid = response.headers["X-Request-ID"]
    record = next(r for r in caplog.records if r.name == "app.telemetry.request_id")
    assert record.request_id == rid and record.exc_info
