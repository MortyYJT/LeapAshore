"""Health and the boundary around every pytest invocation."""

import os
import subprocess
import sys
from pathlib import Path

import pytest
import redis
from fastapi.testclient import TestClient
from sqlalchemy import text

from app.config import settings
from app.main import app
from tests.sandbox import API, verify_environment


def test_health_reports_ok():
    response = TestClient(app).get("/api/health")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}


def test_private_services(db_session):
    from app.collect.snapshot import SNAPSHOT_ROOT

    assert SNAPSHOT_ROOT == Path(os.environ["DOCUMENT_STORAGE_ROOT"]) / "snapshots"
    assert not settings.chat_api_key and not settings.embed_api_key
    assert settings.mail_backend == "log" and not settings.smtp_password
    assert db_session.scalar(text("SELECT current_database()")) == "leap_test"
    assert not db_session.scalar(text("SELECT count(*) FROM document_reviews WHERE reviewed_by = 'parent'"))
    for url in (settings.redis_url, settings.celery_broker_url):
        with redis.Redis.from_url(url) as client:
            assert not client.exists("parent-sentinel")


def test_direct_pytest_leaves_a_concurrent_runs_review_and_counters_intact(db_session):
    from app.seed_review_criteria import seed_review_criteria
    from review_cli import main
    from tests.test_review_cli import a_material_under_review, findings_of, reviews_of

    seed_review_criteria(db_session)
    _, doc = a_material_under_review()
    assert main(["review", doc, "--version", "1", "--overall", "needs_revision", "--reviewed-by",
                 "parent", "--finding", "gs-answer-length:warning:synthetic"]) == 0
    review, finding = reviews_of(doc)[0].id, findings_of(doc)[0].id
    with redis.Redis.from_url(settings.redis_url) as limits, redis.Redis.from_url(settings.celery_broker_url) as broker:
        for client in (limits, broker):
            client.set("parent-sentinel", "unchanged")
        subprocess.run(
            [sys.executable, "-m", "pytest", "-q", "-p", "no:cacheprovider",
             "tests/test_health.py::test_private_services"],
            env={**os.environ, "CHAT_API_KEY": "synthetic", "MAIL_BACKEND": "smtp",
                 "DOCKER_CONTEXT": "nonexistent-test-context", "DOCKER_HOST": "tcp://127.0.0.1:1"},
            cwd=API, check=True, timeout=120,
        )
        for client in (limits, broker):
            assert client.getdel("parent-sentinel") == b"unchanged"
    assert reviews_of(doc)[0].id == review and findings_of(doc)[0].id == finding


@pytest.mark.parametrize("key", ["LEAP_TEST_SANDBOX", "DATABASE_URL", "REDIS_URL", "CELERY_BROKER_URL",
                                 "LEAPASHORE_SNAPSHOT_ROOT"])
def test_client_launchers_reject_substituted_services(key):
    with pytest.raises(RuntimeError):
        verify_environment({**os.environ, key: "synthetic-other-service"})


def test_children_ignore_local_dotenv(tmp_path):
    (tmp_path / ".env").write_text("CHAT_API_KEY=synthetic\nSMTP_PASSWORD=synthetic\n")
    subprocess.run(
        [sys.executable, "-c",
         "from app.config import settings; assert not settings.chat_api_key and not settings.smtp_password"],
        cwd=tmp_path, env={**os.environ, "PYTHONPATH": str(API)}, check=True,
    )
