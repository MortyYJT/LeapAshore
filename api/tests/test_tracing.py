"""Langfuse tracing of advisor turns (openspec/changes/observability D2).

Real turns run against the provider stub of `test_model_key.py`; Langfuse's spans go to an in-memory
exporter instead of the network, and each test reads what would have been sent.
"""

import json

import pytest
from opentelemetry.sdk.trace.export.in_memory_span_exporter import InMemorySpanExporter

from app.config import settings
from app.telemetry import tracing
from tests.test_model_key import (  # noqa: F401 - fixtures are found by name
    CANARY,
    CHAT,
    KEY,
    browser,
    events,
    own,
    upstream,
)

pytestmark = pytest.mark.usefixtures("require_db")
EMAIL = "applicant.name@example.com"


@pytest.fixture
def exported(monkeypatch):
    exporter = InMemorySpanExporter()
    monkeypatch.setattr(settings, "langfuse_public_key", "pk-lf-test")
    monkeypatch.setattr(settings, "langfuse_secret_key", "sk-lf-test-secret")
    monkeypatch.setattr(settings, "langfuse_base_url", "http://127.0.0.1:9")
    monkeypatch.setattr(tracing, "_EXPORTER", exporter)
    tracing.reset()
    yield exporter
    tracing.reset()


def sent(exporter: InMemorySpanExporter) -> str:
    tracing.flush()
    return json.dumps([dict(span.attributes) for span in exporter.get_finished_spans()], ensure_ascii=False)


def test_without_keys_nothing_is_built_or_sent(upstream, monkeypatch):
    monkeypatch.setattr(settings, "langfuse_public_key", "")
    monkeypatch.setattr(tracing, "Langfuse", lambda **kw: pytest.fail("a Langfuse client was built"))
    tracing.reset()
    assert tracing.handler("thread", "chat") == (None, {})
    with browser() as client:
        assert events(client.post(CHAT, json={"conversationId": "t1", "message": "你好"}))[-1] == {"type": "done"}


def test_a_turn_on_the_sites_account_is_traced_without_identifiers(upstream, exported):
    with browser() as client:
        response = client.post(CHAT, json={"conversationId": "t2", "message": f"你好 {CANARY} {EMAIL}"})
        events(response)
        client_id = client.cookies.get("leapashore_client") or ""
    payload = sent(exported)
    assert CANARY in payload, "the conversation itself is what tracing is for"
    assert "generation" in payload
    assert EMAIL not in payload and "[masked]" in payload
    assert client_id, "the anonymous cookie names the subject"
    assert client_id not in payload, "the thread id starts with the client id and must not be exported"
    spans = json.loads(payload)
    assert {span.get("session.id") for span in spans} - {None} == {tracing.session_id(f"{client_id}:t2")}
    assert "user_id" not in payload


def test_a_turn_on_the_applicants_own_key_is_not_traced(upstream, exported):
    with browser() as client:
        events(client.post(CHAT, json={"conversationId": "t3", "message": f"你好 {CANARY}"}, headers=own()))
    payload = sent(exported)
    assert CANARY not in payload
    assert KEY not in payload


def test_masking_reaches_nested_values_and_key_shapes():
    data = {"messages": [{"content": f"mail {EMAIL} key sk-abcdef0123456789 and Bearer abc.def-123"}], "n": 3}
    masked = json.dumps(tracing.mask(data=data))
    assert EMAIL not in masked and "sk-abcdef0123456789" not in masked and "abc.def-123" not in masked
    assert masked.count("[masked]") == 3
    assert tracing.mask(data=3) == 3


def test_the_session_id_is_a_hash_of_the_conversation_not_the_subject():
    one, two = tracing.session_id("client-a:conv"), tracing.session_id("client-b:conv")
    assert one != two and len(one) == 16 and "client" not in one

