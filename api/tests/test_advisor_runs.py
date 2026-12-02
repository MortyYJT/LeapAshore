"""One record per advisor turn, without content (openspec/changes/observability, #110).

Real turns run through the endpoints against the provider stub of `test_model_key.py`; each test reads
the `advisor_runs` row the turn left and checks what is in it and what is not.
"""

import logging
from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import delete, select

from app.config import settings
from app.db import SessionLocal
from app.models.advisor_run import AdvisorRun
from app.routers import advisor
from app.telemetry import runs
from tests.test_model_key import (  # noqa: F401 - fixtures are found by name
    CANARY,
    CHAT,
    CONFIRM,
    KEY,
    browser,
    events,
    own,
    program,
    upstream,
)

pytestmark = pytest.mark.usefixtures("require_db")


@pytest.fixture(autouse=True)
def no_runs():
    with SessionLocal() as session:
        session.execute(delete(AdvisorRun))
        session.commit()
    yield
    with SessionLocal() as session:
        session.execute(delete(AdvisorRun))
        session.commit()


def rows() -> list[AdvisorRun]:
    with SessionLocal() as session:
        return list(session.scalars(select(AdvisorRun).order_by(AdvisorRun.started_at)))


def test_a_turn_on_the_owners_account_leaves_one_record_with_counts_and_cost(upstream):
    with browser() as client:
        response = client.post(CHAT, json={"conversationId": "r1", "message": f"你好 {CANARY}"})
    assert response.status_code == 200
    events(response)
    [run] = rows()
    assert run.kind == "chat" and run.outcome == "ok" and run.error_code is None
    assert run.own_key is False
    assert run.intent == upstream.intent
    calls = len([p for p, _ in upstream.seen if p.endswith("/chat/completions")])
    assert run.model_calls == calls >= 2
    # The stub reports 30 prompt and 5 completion tokens per call, none from the cache.
    assert (run.input_tokens, run.output_tokens) == (30 * calls, 5 * calls)
    expected = (30 * calls * settings.collect_price_cache_miss + 5 * calls * settings.collect_price_output) / 1e6
    assert float(run.cost_cny) == pytest.approx(expected, abs=1e-6)
    assert run.latency_ms >= 0 and run.tools == [] and run.tool_failures == 0
    assert run.request_id == response.headers["X-Request-ID"]


def test_a_record_holds_no_content(upstream):
    with browser() as client:
        events(client.post(CHAT, json={"conversationId": "r2", "message": f"你好 {CANARY}"}))
    [run] = rows()
    values = " ".join(str(getattr(run, c.name)) for c in AdvisorRun.__table__.columns)
    assert CANARY not in values and "好的" not in values
    assert not {"client_id", "subject", "account_id", "message", "content"} & {c.name for c in AdvisorRun.__table__.columns}


def test_a_turn_on_the_applicants_key_has_no_cost_and_no_key(upstream):
    with browser() as client:
        events(client.post(CHAT, json={"conversationId": "r3", "message": "你好"}, headers=own()))
    [run] = rows()
    assert run.own_key is True
    assert run.cost_cny is None  # not the site's money: unknown, not zero
    assert run.input_tokens > 0
    values = " ".join(str(getattr(run, c.name)) for c in AdvisorRun.__table__.columns)
    assert KEY not in values and KEY[-8:] not in values


def test_a_provider_outage_is_an_error_with_its_code(upstream):
    upstream.fail = 402
    with browser() as client:
        evts = events(client.post(CHAT, json={"conversationId": "r4", "message": "你好"}))
    assert any(e.get("code") == "model_unavailable" for e in evts)
    [run] = rows()
    assert (run.outcome, run.error_code) == ("error", "model_unavailable")


def test_a_proposed_change_pauses_and_its_confirm_is_a_second_record(upstream, program):
    upstream.propose = program.id
    with browser() as client:
        evts = events(client.post(CHAT, json={"conversationId": "r5", "message": "加进组合"}))
        card = next(e for e in evts if e["type"] == "confirm")
        events(client.post(CONFIRM, json={"conversationId": "r5", "approved": True, "interruptId": card["id"]}))
    first, second = rows()
    assert (first.kind, first.outcome) == ("chat", "paused")
    assert first.tools == ["propose_portfolio_change"]
    assert second.kind == "confirm" and second.outcome == "ok"
    assert "propose_portfolio_change" in second.tools and second.tool_failures == 0


def test_a_record_that_cannot_be_written_does_not_touch_the_turn(upstream, monkeypatch, caplog):
    def broken(run):
        raise RuntimeError("database gone")

    monkeypatch.setattr(runs, "_insert", broken)
    with caplog.at_level(logging.ERROR, logger="app.telemetry.runs"):
        with browser() as client:
            evts = events(client.post(CHAT, json={"conversationId": "r6", "message": "你好"}))
    assert evts[-1] == {"type": "done"}
    assert not any(e["type"] == "error" for e in evts)
    assert "could not write the advisor run record" in caplog.text
    assert rows() == []


def test_the_clean_up_deletes_records_older_than_the_retention(upstream):
    with browser() as client:
        events(client.post(CHAT, json={"conversationId": "r7", "message": "你好"}))
    [run] = rows()
    with SessionLocal() as session:
        session.get(AdvisorRun, run.id).started_at = datetime.now(timezone.utc) - timedelta(days=181)
        session.commit()
    with SessionLocal() as session:
        assert runs.prune(session, apply=True) == 1
        session.commit()
    assert rows() == []


def test_events_are_read_into_an_outcome():
    run = runs.Run(kind="chat", own_key=False, request_id=None)
    for event in (
        {"type": "intent", "intent": "官方要求核验", "confidence": 0.9},
        {"type": "step", "id": "a", "status": "running", "kind": "tool", "name": "search_programs"},
        {"type": "step", "id": "a", "status": "failed"},
        {"type": "step", "id": "b", "status": "running", "kind": "retrieval", "name": "retrieve_requirements"},
        {"type": "citations", "gate": "refuse", "citations": []},
        {"type": "done"},
    ):
        run.see(advisor._event(event))
    assert run.intent == "官方要求核验"
    assert run.tools == ["search_programs"] and run.tool_failures == 1
    assert run.outcome == "refused"
    stopped = runs.Run(kind="chat", own_key=False, request_id=None)
    stopped.see(advisor._event({"type": "stopped", "wrote": False}))
    assert stopped.outcome == "stopped"
