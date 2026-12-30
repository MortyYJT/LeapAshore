"""One disposable service pair per pytest process, including direct pytest invocations."""

import os
import subprocess
import sys
import uuid
from contextlib import ExitStack
from unittest.mock import patch

import pytest
from sqlalchemy import delete, text
from sqlalchemy.engine import make_url

from tests.sandbox import sandbox


def pytest_configure(config):
    # Settings, SQLAlchemy and the checkpoint pool capture addresses at import time.
    if "app.config" in sys.modules or "app.db" in sys.modules:
        pytest.exit("Application imported before test isolation", returncode=4)
    with ExitStack() as stack:
        try:
            env = stack.enter_context(sandbox())
        except (RuntimeError, OSError, subprocess.SubprocessError) as exc:
            pytest.exit(str(exc), returncode=4)
        env["KNOWLEDGE_GAPS_RECORD"] = "false"
        stack.enter_context(patch.dict(os.environ, env, clear=True))
        config.add_cleanup(stack.pop_all().close)


@pytest.fixture(scope="session", autouse=True)
def require_db():
    from app.config import settings
    from app.db import engine

    if (engine.url != make_url(os.environ["DATABASE_URL"])
            or settings.redis_url != os.environ["REDIS_URL"]
            or settings.celery_broker_url != os.environ["CELERY_BROKER_URL"]):
        pytest.exit("The app did not bind to the isolated test services", returncode=4)
    with engine.connect() as connection:
        if connection.scalar(text("SELECT current_database()")) != "leap_test":
            pytest.exit("Unexpected test database", returncode=4)
    yield
    engine.dispose()


@pytest.fixture(scope="module")
def seeded_catalogue(require_db):
    """Load the shared reference data once. Each test still owns its applicants and deadlines."""
    from app.db import SessionLocal
    from app.seed import seed_programs
    from app.seed_catalog import seed_catalog

    with SessionLocal() as session:
        seed_programs(session)
        seed_catalog(session)


@pytest.fixture
def db_session():
    from app.db import SessionLocal

    with SessionLocal() as session:
        yield session


@pytest.fixture(scope="session")
def limit_store(require_db):
    from redis import Redis

    with Redis.from_url(os.environ["REDIS_URL"]) as store:
        yield store


@pytest.fixture(autouse=True)
def isolate_each_test(tmp_path, monkeypatch, limit_store):
    from app.config import settings
    from app.db import SessionLocal
    from app.models.account import LoginCode
    from app.models.client import Client
    from app.models.review import ReviewCriterion
    from app.models.roadmap import MaterialTemplate, RoadmapPhase
    from app.models.source import Source
    from app.seed_roadmap import GS_SOURCE_URL
    from app.services.conversations import THREAD_TABLES

    monkeypatch.setattr(settings, "document_storage_root", tmp_path / "documents")
    # TestClient always uses the same IP. Keep the keyspace small for the model-key checks.
    prefix = f"test:{uuid.uuid4().hex}:"
    monkeypatch.setenv("LIMITS_KEY_PREFIX", prefix)
    monkeypatch.setattr(settings, "limits_key_prefix", prefix)
    yield
    if keys := list(limit_store.scan_iter(match=prefix + "*", count=500)):
        limit_store.delete(*keys)

    # API requests and child processes commit independently. Deleting clients first
    # cascades to tasks and document reviews before their definitions are removed.
    with SessionLocal.begin() as session:
        for model in (Client, LoginCode, MaterialTemplate, RoadmapPhase, ReviewCriterion):
            session.execute(delete(model))
        session.execute(delete(Source).where(Source.url == GS_SOURCE_URL))
        for table in THREAD_TABLES:
            session.execute(text(f"DELETE FROM {table}"))
