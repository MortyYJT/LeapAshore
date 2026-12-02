"""Request ids (openspec/changes/observability D5): on every response, the unhandled 500 included, and
on the log records made while the request ran."""

import logging

from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.main import app as real_app
from app.telemetry import request_id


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
