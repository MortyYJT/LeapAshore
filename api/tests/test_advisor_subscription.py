"""The Mac is the model transport, never a writer. Run the HTTP graph with synthetic JSON replies."""

import asyncio
import json
from uuid import uuid4

import httpx
import pytest
from langchain_core.messages import ToolMessage
from sqlalchemy import select, text

from app import limits
from app.agent import embeddings, llm
from app.config import settings
from app.db import SessionLocal
from app.main import app
from app.models.account import Account
from app.models.client import Profile
from app.routers import advisor
from app.telemetry import tracing
from tests.auth_helpers import login, login_mode, new_client, outbox  # noqa: F401
from tests.test_advisor_desktop import BASE, NATIVE, OWN, register

INTENT = {"intent": "业务操作", "confidence": 0.97}
TASK = {"tool": "propose_desktop_task", "args": {"summary": "把本人指定的方向填到当前窗口，回读后即停。"}}


@pytest.fixture
def native(login_mode, monkeypatch):
    client = new_client()
    account = login(client, login_mode)["account"]
    token = register(client, account["id"])
    with SessionLocal() as session:
        subject = session.get(Account, account["id"]).client_id

    def forbidden(*args, **kwargs):
        pytest.fail("A Mac subscription turn must not invoke a site provider or tracing")

    monkeypatch.setattr(settings, "chat_api_key", "must-not-be-used")
    monkeypatch.setattr(settings, "embed_api_key", "must-not-be-used")
    monkeypatch.setattr(settings, "advisor_daily_tokens_site", 0)
    monkeypatch.setattr(settings, "advisor_subject_limits", "1000/60")
    monkeypatch.setattr(settings, "advisor_ip_limits", "1000/60")
    monkeypatch.setattr(llm, "ChatOpenAI", forbidden)
    monkeypatch.setattr(embeddings, "configured_client", forbidden)
    monkeypatch.setattr(tracing, "handler", forbidden)
    return client, token, subject, account


async def streamed(client, token, respond, *, thread="s1", message="请在我打开的窗口填入刚说的方向。", on_card=None):
    """Drive each in-flight SSE frame before the server can close the stream."""
    body = json.dumps({"conversationId": thread, "message": message, "desktopToken": token,
                       "desktopModel": "codex"}).encode()
    frames = []
    started = False
    status = None
    session = client.cookies["leapashore_session"]
    scope = {
        "type": "http", "asgi": {"version": "3.0", "spec_version": "2.4"},
        "client": ("127.0.0.1", 39812), "server": ("testserver", 80),
        "method": "POST", "scheme": "http", "path": "/api/advisor/chat", "query_string": b"",
        "http_version": "1.1", "headers": [
            (b"cookie", f"leapashore_session={session}".encode()), (b"x-leap-desktop", b"1"),
            (b"content-type", b"application/json"), (b"host", b"testserver"),
        ],
    }

    async def receive():
        nonlocal started
        if not started:
            started = True
            return {"type": "http.request", "body": body}
        await asyncio.Event().wait()

    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://testserver",
                                 headers=NATIVE, cookies={"leapashore_session": session}) as api:
        async def send(message):
            nonlocal status
            if message["type"] == "http.response.start":
                status = message["status"]
            elif chunk := message.get("body"):
                assert status == 200, (status, chunk)
                event = json.loads(chunk.decode().removeprefix("data: "))
                frames.append(event)
                if event["type"] == "desktop_model":
                    assert token not in event["prompt"] and event["conversationId"] == thread
                    envelope = {"requestId": event["requestId"], "desktopToken": token, "conversationId": thread}
                    await respond(api, event, envelope)
                elif event["type"] == "confirm" and on_card:
                    await on_card(api, event)

        await asyncio.wait_for(app(scope, receive, send), timeout=12)
    assert status == 200 and frames[-1]["type"] == "done", frames
    return frames


def test_immediate_click_after_evidence_gap_reaches_original_card_without_logging_the_private_question(native, monkeypatch, caplog):
    from app.services import knowledge_gaps

    client, token, _, _ = native
    question = "请先核实这个项目的官方要求，再帮我填写准备好的窗口。"
    replies = iter([{"intent": "官方要求核验", "confidence": 0.96}, TASK])
    recorded = []
    monkeypatch.setattr(knowledge_gaps, "record_safely", lambda **kwargs: recorded.append(kwargs))
    receipts = []

    async def respond(api, event, envelope):
        reply = {**envelope, "reply": json.dumps(next(replies), ensure_ascii=False)}
        assert (await api.post(BASE + "/model", json=reply)).status_code == 200

    async def click(api, event):
        response = await api.post(BASE + "/start", json={
            "conversationId": "s1", "desktopToken": token, "delegationId": event["id"],
        })
        receipts.append(response.json())

    frames = asyncio.run(streamed(client, token, respond, message=question, on_card=click))
    assert [e["gate"] for e in frames if e["type"] == "citations"] == ["refuse"]
    assert len(receipts) == 1 and receipts[0].get("started"), receipts
    assert question not in caplog.text and not recorded
    assert "已记录为待" not in "".join(e.get("text", "") for e in frames)


def test_codex_can_propose_a_task_and_answer_but_never_authorize_it(native):
    client, token, subject, account = native
    replies = iter([INTENT, TASK])
    device2 = register(client, account["id"])

    async def respond(api, event, envelope):
        reply = {**envelope, "reply": json.dumps(next(replies), ensure_ascii=False)}
        crossed = await api.post(BASE + "/model", json={**reply, "desktopToken": device2})
        assert crossed.status_code in (403, 409)
        wrong = await api.post(BASE + "/model", json={**reply, "conversationId": "other"})
        assert wrong.status_code == 409
        accepted = await api.post(BASE + "/model", json=reply)
        assert accepted.json() == {"accepted": True}, accepted.text
        assert (await api.post(BASE + "/model", json=reply)).status_code == 409

    frames = asyncio.run(streamed(client, token, respond))
    assert frames[0]["subscription"] and not frames[0]["ownKey"]
    prompts = [e["prompt"] for e in frames if e["type"] == "desktop_model"]
    assert len(prompts) == 2 and "propose_desktop_task" in prompts[-1]
    assert "update_my_profile" not in prompts[-1] and "propose_application_status" not in prompts[-1]
    card, = [e for e in frames if e["type"] == "confirm"]
    assert card["summary"] == TASK["args"]["summary"]
    assert client.get(BASE).json()["items"] == []
    body = {"conversationId": "s1", "delegationId": card["id"], "desktopToken": token}
    ordinary = client.post("/api/advisor/confirm", headers=NATIVE, json={
        **body, "approved": True, "desktopModel": "codex", "interruptId": card["id"],
    })
    assert ordinary.status_code == 403
    assert client.post(BASE + "/start", json=body, headers=NATIVE).json()["started"]
    ask = {**body, "question": "之前讨论的方向还记得吗？", "messageId": str(uuid4()),
           "userDirected": True, "desktopModel": "codex"}
    pending = client.post(BASE + "/ask", json=ask, headers=NATIVE).json()
    assert pending["type"] == "desktop_model" and pending["messageId"] == ask["messageId"]
    assert ask["question"] in pending["prompt"] and TASK["args"]["summary"] in pending["prompt"]
    answer = "原对话没有说清，请申请人补充。"
    packet = {"requestId": pending["requestId"], "conversationId": "s1", "desktopToken": token,
              "reply": json.dumps({"content": answer}, ensure_ascii=False)}
    receipt = client.post(BASE + "/model", json=packet, headers=NATIVE)
    assert receipt.json() == {"accepted": True, "messageId": ask["messageId"], "answer": answer}, receipt.text
    assert client.post(BASE + "/model", json=packet, headers=NATIVE).status_code == 409
    assert client.post(BASE + "/ask", json=ask, headers=NATIVE).json() == {"messageId": ask["messageId"], "answer": answer}
    assert answer not in client.get(BASE).text
    assert client.post(BASE + "/result", json={**body, "outcome": "cancelled", "result": "已结束。"},
                       headers=NATIVE).status_code == 200
    snapshot = asyncio.run(advisor.graph.aget_state(advisor._config(subject, "s1")))
    assert sum(isinstance(m, ToolMessage) for m in snapshot.values["messages"]) == 1
    assert asyncio.run(limits.usage_today(subject, "127.0.0.1"))["site"] == 0


@pytest.mark.parametrize("forged", [
    {"tool": "update_my_profile", "args": {"fields_json": '{"school_name":"写入尝试"}'}},
    {"tool": "propose_application_status", "args": {"application_id": "x", "status": "submitted"}},
    {"tool": "propose_desktop_task", "args": {"summary": "不允许越权", "approved": True}},
    {"tool": "get_my_applications", "args": {"client_id": "another-account"}},
    {"content": "不应显示", "approved": True},
    {"content": "data:image/png;base64,AAAA"},
])
def test_forged_model_responses_can_neither_write_nor_create_a_card(native, forged):
    client, token, subject, _ = native
    replies = iter([INTENT, forged])

    async def respond(api, event, envelope):
        posted = await api.post(BASE + "/model", json={**envelope, "reply": json.dumps(next(replies))})
        assert posted.status_code == 200

    frames = asyncio.run(streamed(client, token, respond))
    assert [e["code"] for e in frames if e["type"] == "error"] == ["desktop_model_failed"]
    assert not any(e["type"] in ("confirm", "token", "tool") for e in frames)
    assert client.post(BASE + "/restore", json={"desktopToken": token}, headers=NATIVE).json()["items"] == []
    with SessionLocal() as session:
        assert session.scalar(select(Profile.school_name).where(Profile.client_id == subject)) is None


def test_read_tool_roundtrip_stays_on_the_subscription_and_never_persists_the_wire_format(native, monkeypatch, caplog):
    from app.models.advisor_run import AdvisorRun
    from app.telemetry import runs

    client, token, subject, _ = native
    monkeypatch.setattr(settings, "chat_api_key", "")
    seen = []
    trace = runs.Run.see

    def record(self, event):
        assert "desktop_model" not in event and "本轮唯一可选的工具" not in event
        trace(self, event)

    monkeypatch.setattr(runs.Run, "see", record)
    answer = "当前没有记录，可以继续说明你要核对的窗口。"
    replies = iter([INTENT, {"tool": "get_my_applications", "args": {}}, {"content": answer}])

    async def respond(api, event, envelope):
        seen.append(event)
        encoded = json.dumps(next(replies), ensure_ascii=False)
        assert (await api.post(BASE + "/model", json={**envelope, "reply": encoded})).status_code == 200

    frames = asyncio.run(streamed(client, token, respond, message="我之前有哪些申请？"))
    assert len(seen) == 3 and '"role":"tool"' in seen[-1]["prompt"]
    assert [e["text"] for e in frames if e["type"] == "token"] == [answer]
    assert [e["name"] for e in frames if e["type"] == "tool"] == ["get_my_applications"]
    assert len({e["requestId"] for e in seen}) == 3
    assert "本轮唯一可选的工具" not in caplog.text
    with SessionLocal() as session:
        row = session.scalar(select(AdvisorRun).where(AdvisorRun.kind == "subscription")
                             .order_by(AdvisorRun.started_at.desc()).limit(1))
        assert row.cost_cny is None and row.kind == "subscription" and row.model_calls == 3
        for table in ["checkpoints", "checkpoint_blobs", "checkpoint_writes", "advisor_runs"]:
            for record in session.execute(text(f"SELECT * FROM {table}")):
                for field in record:
                    raw = bytes(field) if isinstance(field, (bytes, bytearray, memoryview)) else str(field).encode()
                    assert b'"tool": "get_my_applications"' not in raw
                    assert "本轮唯一可选的工具".encode() not in raw
                    for event in seen:
                        assert event["requestId"].encode() not in raw


@pytest.mark.parametrize("action", ["stop", "fail", "malformed"])
def test_stop_or_failure_invalidates_native_request_without_retry(native, action):
    from app.agent import native_model

    client, token, subject, _ = native

    async def respond(api, event, envelope):
        if action == "stop":
            stopped = await api.post("/api/advisor/stop", json={"conversationId": "s1"})
            assert stopped.json()["stopping"]
        elif action == "fail":
            failed = await api.post(BASE + "/model", json={**envelope, "failed": True})
            assert failed.status_code == 200
        else:
            assert (await api.post(BASE + "/model", json={**envelope, "reply": "not-json"})).status_code == 200
        late = await api.post(BASE + "/model", json={**envelope, "reply": json.dumps(INTENT)})
        assert late.status_code == 409

    frames = asyncio.run(streamed(client, token, respond))
    assert sum(e["type"] == "desktop_model" for e in frames) == 1
    assert frames[-2]["type"] == ("stopped" if action == "stop" else "error")
    assert subject + ":s1" not in advisor._running
    assert not any(slot.thread == subject + ":s1" for slot in native_model._pending.values())


def test_subscription_is_explicit_account_scoped_and_cannot_mix_other_api_headers(native):
    client, token, _, _ = native
    request = {"conversationId": "s1", "message": "讨论下一步", "desktopModel": "codex"}
    assert client.post("/api/advisor/chat", headers=NATIVE, json=request).status_code == 400
    request["desktopToken"] = token
    assert client.post("/api/advisor/chat", headers=OWN, json=request).status_code == 400
    assert client.post("/api/advisor/chat", headers={**NATIVE, "Sec-Fetch-Mode": "cors"}, json=request).status_code == 403
    assert client.post("/api/advisor/chat", headers=NATIVE, json={**request, "desktopModel": "other"}).status_code == 422
    oversized = {"requestId": str(uuid4()), "reply": "a" * 70000, "desktopToken": token, "conversationId": "s1"}
    refused = client.post(BASE + "/model", headers=NATIVE, json=oversized)
    assert refused.status_code == 413 and token not in refused.text


def test_valid_json_tool_fields_follow_the_offered_schema_including_optional_lists_and_enums(monkeypatch):
    from enum import Enum

    from langchain_core.tools import tool
    from app.agent import native_model

    class Language(str, Enum):
        EN = "en"
        ZH = "zh"

    @tool("search_programs")
    def read(keyword: str, languages: list[Language] | None = None, limit: int = 5) -> str:
        """Read-only schema probe."""
        raise AssertionError("a model response must not execute the implementation itself")

    async def request(_):
        return json.dumps({"tool": read.name, "args": fields})

    monkeypatch.setattr(native_model, "_request", request)
    chat = native_model.NativeChat().bind_tools([read])
    for fields in [{"keyword": "AI"}, {"keyword": "AI", "languages": None},
                   {"keyword": "AI", "languages": ["zh", "en"], "limit": 2}]:
        reply = asyncio.run(chat.ainvoke([]))
        assert reply.tool_calls[0]["args"] == fields
    for fields in [{"keyword": "AI", "languages": ["xx"]}, {"keyword": "AI", "limit": True},
                   {"keyword": "AI", "limit": "5"}, {"keyword": "AI", "client_id": "other"}]:
        with pytest.raises(native_model.Failure):
            asyncio.run(chat.ainvoke([]))


def test_subscription_profile_read_never_initialises_or_touches_an_account(native):
    from datetime import UTC, datetime, timedelta
    from app.models.client import Client

    client, token, subject, _ = native
    last_seen = datetime.now(UTC) - timedelta(days=3)
    with SessionLocal.begin() as session:
        session.get(Profile, subject).major = "示例背景"
        session.get(Client, subject).last_seen_at = last_seen
    replies = iter([INTENT, {"tool": "get_my_profile", "args": {}}, {"content": "背景已核对。"}])

    async def respond(api, event, envelope):
        reply = {**envelope, "reply": json.dumps(next(replies))}
        assert (await api.post(BASE + "/model", json=reply)).status_code == 200

    frames = asyncio.run(streamed(client, token, respond, message="我的专业是什么？"))
    assert "示例背景" in [f["prompt"] for f in frames if f["type"] == "desktop_model"][-1]
    with SessionLocal() as session:
        assert session.get(Client, subject).last_seen_at == last_seen
        assert session.get(Profile, subject).major == "示例背景"
    assert not any(f["type"] == "confirm" or f.get("write") for f in frames)


def test_malformed_or_ambiguous_reply_fields_never_become_authorization():
    from app.agent import native_model

    for raw in ['{"content":"first","content":"second"}', '{"content":"abc\\u001b"}',
                '{"content":true}', '{"content":"text","tool":"propose_desktop_task"}']:
        with pytest.raises(native_model.Failure):
            native_model.answer(raw)


def test_each_model_call_has_its_own_deadline_and_a_late_reply_never_reaches_the_next_call(monkeypatch):
    from types import SimpleNamespace
    from app.agent import native_model

    now = 0.0
    monkeypatch.setattr(native_model, "time", SimpleNamespace(monotonic=lambda: now))
    device, thread = "local", "self:another"
    ids = []

    def send(packet):
        nonlocal now
        for old in ids:
            assert native_model.accept(old, device, thread, "stale") is None
        ids.append(packet["requestId"])
        now += 110 if len(ids) < 3 else 121
        accepted = native_model.accept(ids[-1], device, thread, str(len(ids)))
        assert (accepted is not None) == (len(ids) < 3)

    async def run():
        with native_model.using(native_model.Turn(device, thread, send)):
            assert await native_model._request("one") == "1"
            assert await native_model._request("two") == "2"
            with pytest.raises(native_model.Failure):
                await asyncio.wait_for(native_model._request("expired"), timeout=1)

    asyncio.run(run())
    assert len(ids) == len(set(ids)) == 3
    assert not set(ids).intersection(native_model._pending)


def test_a_stale_client_cannot_take_over_the_original_macs_inflight_inference(native, monkeypatch):
    client, token, _, _ = native
    monkeypatch.setattr(settings, "chat_api_key", "")
    monkeypatch.setattr(tracing, "handler", lambda *args: (None, None))
    replies = iter([INTENT, {"content": "这是一次普通的只读回答。"}])
    attempts = []

    async def respond(api, event, envelope):
        if not attempts:
            other = await api.post("/api/advisor/chat", json={"conversationId": "s1", "message": "迟到的消息"})
            attempts.append(other.text)
        response = await api.post(BASE + "/model", json={**envelope, "reply": json.dumps(next(replies))})
        assert response.status_code == 200, response.text

    frames = asyncio.run(streamed(client, token, respond, message="请给出一个准备建议。"))
    assert [f["text"] for f in frames if f["type"] == "token"] == ["这是一次普通的只读回答。"]
    assert len(attempts) == 1 and '"busy"' in attempts[0]
    assert not any(f["type"] in {"confirm", "tool", "stopped", "error"} for f in frames)


def test_a_model_envelope_cannot_echo_device_proof_or_accept_ambiguous_completion(native):
    client, token, _, _ = native
    escaped = "".join("\\u%04x" % ord(c) for c in token)
    stale_id = {"conversationId": "s1", "requestId": str(uuid4()), "desktopToken": token}
    for change in [{"failed": False}, {"reply": "  "}, {"reply": "甲" * 6000}, {"reply": "{}", "failed": True},
                   {"reply": '{"content":"' + escaped + '"}'}]:
        response = client.post(BASE + "/model", headers=NATIVE, json={**stale_id, **change})
        assert response.status_code == 422
        assert token not in response.text and escaped not in response.text
