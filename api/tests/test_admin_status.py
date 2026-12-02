"""The admin "运行状况" figures (openspec/changes/observability, #110): who may read them and that they add
up from the rows they are computed from."""

import uuid
from datetime import UTC, datetime, timedelta
from decimal import Decimal

import pytest
from sqlalchemy import delete

from app.db import SessionLocal
from app.models.advisor_run import AdvisorRun
from app.services import status as service
from tests.auth_helpers import login_mode, new_client, outbox  # noqa: F401
from tests.test_source_verification import account

STATUS = "/api/admin/status"
NOW = datetime(2026, 12, 2, 4, 0, tzinfo=UTC)  # 12:00 in Beijing


def run(minutes_ago: int, latency: int, outcome: str = "ok", cost: str | None = "0.001", tools=(), failures=0, **kw):
    return AdvisorRun(
        id=str(uuid.uuid4()), started_at=NOW - timedelta(minutes=minutes_ago), latency_ms=latency, kind="chat",
        outcome=outcome, error_code=kw.get("error_code"), intent=None, model_calls=2, input_tokens=60,
        output_tokens=10, cache_read_tokens=0, cost_cny=Decimal(cost) if cost is not None else None,
        tools=list(tools), tool_failures=failures, own_key=cost is None, request_id=None,
    )


@pytest.fixture
def runs(require_db):
    rows = [
        run(10, 1000), run(20, 2000), run(30, 3000, tools=["search_programs"]),
        run(40, 4000, outcome="error", error_code="model_unavailable", tools=["a", "b"], failures=1),
        run(60 * 30, 9000, cost=None),  # yesterday in Beijing, on an applicant's key
        run(60 * 24 * 10, 50000),  # ten days ago: outside the 7-day figures, inside the 14-day costs
        run(60 * 24 * 20, 50000),  # outside everything
    ]
    with SessionLocal() as session:
        session.execute(delete(AdvisorRun))
        session.add_all(rows)
        session.commit()
    yield rows
    with SessionLocal() as session:
        session.execute(delete(AdvisorRun))
        session.commit()


def test_the_advisor_figures_add_up(runs):
    with SessionLocal() as session:
        figures = service.snapshot(session, now=NOW)["advisor"]
    assert figures["turns24h"] == 4  # the run 30 hours ago is not in the last day
    assert figures["turns7d"] == 5
    assert figures["byOutcome7d"] == {"ok": 4, "error": 1}
    assert figures["errors7d"] == {"model_unavailable": 1}
    # Latencies over 7 days: 1000, 2000, 3000, 4000, 9000.
    assert figures["latencyMs"] == {"p50": 3000, "p95": 8000}
    assert figures["toolCalls7d"] == 3 and figures["toolFailures7d"] == 1
    by_day = {row["day"]: row["costCny"] for row in figures["costByDay"]}
    assert by_day["2026-12-02"] == pytest.approx(0.004)
    assert by_day["2026-12-01"] == 0  # one turn, on the applicant's own key: no cost to the site
    assert by_day["2026-11-22"] == pytest.approx(0.001)
    assert "2026-11-12" not in by_day
    assert len(figures["costByDay"]) == 14


def test_no_runs_means_unknown_latency_not_zero(require_db):
    with SessionLocal() as session:
        session.execute(delete(AdvisorRun))
        session.commit()
        figures = service.snapshot(session, now=NOW)["advisor"]
    assert figures["latencyMs"] == {"p50": None, "p95": None}
    assert figures["turns7d"] == 0


def test_the_page_lists_every_section(runs, login_mode):  # noqa: F811
    body = account(login_mode, admin=True).get(STATUS)
    assert body.status_code == 200
    assert set(body.json()) >= {"generatedAt", "accounts", "clientsSeen7d", "advisor", "reminders", "collection", "alerts"}


def test_only_admins_may_read_it(login_mode):  # noqa: F811
    assert new_client().get(STATUS).status_code == 401
    assert account(login_mode, admin=False).get(STATUS).status_code == 403
