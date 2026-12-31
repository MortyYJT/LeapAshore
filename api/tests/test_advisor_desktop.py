"""Native handoff against real HTTP, Postgres checkpoints and the tool graph.

Only the language model is scripted. No screen capture or desktop side effect is simulated here.
"""

import asyncio
import json
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime, timedelta
from threading import Barrier
from uuid import uuid4

import pytest
from langchain_core.messages import AIMessage, HumanMessage, ToolMessage
from sqlalchemy import select, text

from app.agent import graph as graph_module, intent, model_key
from app.cleanup import sweep_conversations
from app.config import settings
from app.db import SessionLocal
from app.models.account import Account
from app.routers import advisor
from app.services.conversations import threads_of
from tests.auth_helpers import login, login_mode, new_client, outbox  # noqa: F401
from tests.test_advisor_persistence import events, put_thread

BASE = "/api/advisor/desktop"
NATIVE = {"X-Leap-Desktop": "1"}
TEST_KEY = "an-isolated-synthetic-advisor-key"
OWN = {**NATIVE, "Authorization": "Bearer " + TEST_KEY, "X-Model-Provider": "deepseek"}


class Model:
    """Select a tool from what the graph really binds and record the input of each call."""

    def __init__(self):
        self.summary = "请在指定窗口补充本人确认的研究方向，回读后停下。"
        self.bound = []
        self.chats = []
        self.questions = []

    def bind_tools(self, tools):
        self.bound.append([t.name for t in tools])
        return self

    async def ainvoke(self, messages):
        self.chats.append(messages)
        if "propose_desktop_task" not in self.bound[-1]:
            return AIMessage(content="本轮没有电脑操作工具。")
        assert model_key.current() is not None
        return AIMessage(content="", tool_calls=[{
            "name": "propose_desktop_task", "args": {"summary": self.summary}, "id": "step-" + uuid4().hex,
        }])

    async def clarify(self, messages):
        assert model_key.current() is not None
        self.questions.append(messages)
        return AIMessage(content="根据这次对话，只能确认申请人已选的研究方向。")


@pytest.fixture
def model(monkeypatch):
    scripted = Model()

    async def classify(query, history):
        return {"intent": "业务操作", "confidence": 1.0}

    monkeypatch.setattr(settings, "chat_api_key", "ignored-site-key")
    monkeypatch.setattr(settings, "advisor_subject_limits", "1000/60")
    monkeypatch.setattr(settings, "advisor_ip_limits", "1000/60")
    monkeypatch.setattr(graph_module, "get_chat_model", lambda **kwargs: scripted)
    monkeypatch.setattr(intent, "classify", classify)
    return scripted


def register(client, account_id):
    response = client.post(BASE + "/device", json={"accountId": account_id}, headers=NATIVE)
    assert response.status_code == 200, response.text
    assert "no-store" in response.headers["Cache-Control"]
    return response.json()["desktopToken"]


@pytest.fixture
def mac(login_mode, model):
    client = new_client()
    account = login(client, login_mode)["account"]
    token = register(client, account["id"])
    with SessionLocal() as session:
        subject = session.get(Account, account["id"]).client_id
    return client, account, token, subject


def chat(client, token=None, thread="one", message="我选了已有的方向，帮我填好这一栏。", headers=OWN):
    body = {"conversationId": thread, "message": message}
    if token is not None:
        body["desktopToken"] = token
    return client.post("/api/advisor/chat", json=body, headers=headers)


def proposal(client, token, thread="one"):
    response = chat(client, token, thread)
    assert response.status_code == 200, response.text
    cards = [e for e in events(response) if e["type"] == "confirm"]
    assert len(cards) == 1, response.text
    card = cards[0]
    assert card["kind"] == "desktop" and card["id"] and card["stepId"]
    return card, {"conversationId": thread, "delegationId": card["id"], "desktopToken": token}


def write(client, path, body, **extra):
    return client.post(BASE + "/" + path, headers=NATIVE, json={**body, **extra})


def restore(client, token):
    response = write(client, "restore", {"desktopToken": token})
    assert response.status_code == 200, response.text
    return response.json()["items"]


def test_old_account_thread_survives_scheduled_cleanup(login_mode):
    client = new_client()
    account = login(client, login_mode)["account"]
    with SessionLocal() as session:
        subject = session.get(Account, account["id"]).client_id
        thread = put_thread(subject, "old", ts=datetime.now(UTC) - timedelta(days=95))
        sweep_conversations(session, apply=True)
        assert threads_of(session, subject) == [thread]


def test_a_local_proposal_never_shares_an_interrupt_with_an_application_write():
    handoff = {"name": "propose_desktop_task", "id": "local", "args": {"summary": "核对指定窗口。"}}
    change = {"name": "propose_application_status", "id": "change", "args": {}}
    read = {"name": "get_my_applications", "id": "read", "args": {}}
    for calls, expected in [([handoff, change], "local"), ([change, handoff], "change"), ([handoff, read], "read")]:
        selected = graph_module.one_change_per_step(AIMessage(content="", tool_calls=calls))
        assert [c["id"] for c in selected.tool_calls] == [expected]


def test_native_proposal_accepted_once_and_result_returns_to_its_tool(mac, model):
    client, account, token, subject = mac
    card, body = proposal(client, token)
    assert card["summary"] == model.summary
    assert client.get(BASE).json()["items"] == []
    assert restore(client, token)[0]["status"] == "proposed"
    assert len(model.chats) == 1

    # A generic yes, on an old client or with an id, cannot launch or dismiss this card.
    for fields in ({}, {"interruptId": card["id"]}):
        answer = client.post("/api/advisor/confirm", json={"conversationId": "one", "approved": True, **fields})
        assert events(answer)[0]["code"] == "nothing_pending"
    assert restore(client, token)[0]["status"] == "proposed"

    accepted = write(client, "start", body)
    assert accepted.status_code == 200, accepted.text
    assert accepted.json()["started"] is True and accepted.json()["summary"] == model.summary
    assert write(client, "start", body).json()["started"] is False
    assert write(client, "decline", body).status_code == 409
    assert write(client, "start", {**body, "conversationId": "other"}).status_code == 404
    item, = client.get(BASE).json()["items"]
    assert item["status"] == "awaiting_result"
    assert "summary" not in item and "stepId" not in item and "result" not in item
    assert chat(client, token).status_code == 409

    result = {"outcome": "unverified", "result": "已经填写，离开前未能核对结果。"}
    receipt = write(client, "result", body, **result)
    assert receipt.status_code == 200 and receipt.json()["status"] == "result_received", receipt.text
    assert write(client, "result", body, **result).json() == receipt.json()
    assert write(client, "result", body, outcome="completed", result="改写旧回报").status_code == 409
    assert len(model.chats) == 1  # starting, replaying and reporting never buy another model call
    assert restore(client, token)[0]["outcome"] == "unverified"
    visible, = client.get(BASE).json()["items"]
    assert visible["result"] == result["result"] and visible["outcome"] == "unverified"
    assert model.summary not in json.dumps(visible, ensure_ascii=False)
    snap = asyncio.run(advisor.graph.aget_state(advisor._config(subject, "one")))
    replies = [m for m in snap.values["messages"] if isinstance(m, ToolMessage)]
    assert len(replies) == 1 and replies[0].tool_call_id == card["stepId"]
    assert result["result"] in replies[0].content and not snap.interrupts
    assert chat(client, token, message="请继续上次的问题。").status_code == 200
    assert any(isinstance(m, ToolMessage) and result["result"] in m.content for m in model.chats[-1])
    assert not any(isinstance(m, HumanMessage) and result["result"] in m.content for m in model.chats[-1])


def test_no_desktop_capability_from_a_browser_another_device_or_another_account(mac, model, login_mode):
    client, account, token, subject = mac
    browser = {**OWN, "Sec-Fetch-Site": "same-origin", "Sec-Fetch-Mode": "cors"}
    assert client.post(BASE + "/device", json={"accountId": account["id"]}, headers=browser).status_code == 403
    assert client.post(BASE + "/device", json={"accountId": account["id"]}).status_code == 403
    assert client.post(BASE + "/device", json={"accountId": str(uuid4())}, headers=NATIVE).status_code == 403
    # No claim from the body or a model can substitute for an actual device-bound turn.
    response = chat(client, headers=browser)
    assert response.status_code == 200 and not any(e["type"] == "confirm" for e in events(response))
    assert "propose_desktop_task" not in model.bound[-1]
    assert chat(client, token, headers=browser).status_code == 403
    assert chat(client, token, headers=NATIVE).json()["detail"]["code"] == "model_key_missing"
    assert chat(client, "bogus").status_code == 403
    assert len(model.bound) == 1

    card, body = proposal(client, token)
    device2 = register(client, account["id"])
    assert restore(client, device2) == []
    assert write(client, "start", body, desktopToken=device2).status_code == 404
    assert client.post(BASE + "/start", json=body, headers=browser).status_code == 403
    stranger = new_client()
    other = login(stranger, login_mode)["account"]
    assert write(stranger, "start", body).status_code == 403
    assert stranger.get(BASE).json() == {"accountId": other["id"], "items": []}
    assert write(stranger, "restore", {"desktopToken": token}).status_code == 403
    assert chat(stranger, token).status_code == 403
    assert write(client, "start", body).json()["started"]
    assert write(client, "result", body, desktopToken=device2, outcome="completed", result="伪回报").status_code == 404
    assert write(stranger, "result", body, outcome="completed", result="伪回报").status_code == 403
    assert client.post("/api/auth/logout").status_code == 200
    assert write(client, "result", body, outcome="completed", result="迟到的回报").status_code == 401
    assert client.get(BASE).status_code == 401


def test_only_user_directed_question_uses_original_context_and_never_resumes_the_turn(mac, model, monkeypatch):
    from types import SimpleNamespace

    from app.agent import llm

    client, account, token, subject = mac
    card, body = proposal(client, token)
    request = {**body, "messageId": str(uuid4()), "question": "此前定下的是哪个方向？", "userDirected": True}

    def clarify_model(**params):
        assert params["max_retries"] == 0
        return SimpleNamespace(ainvoke=model.clarify)

    monkeypatch.setattr(llm, "get_chat_model", clarify_model)
    assert client.post(BASE + "/ask", json=request, headers=OWN).status_code == 409
    assert write(client, "start", body).status_code == 200
    assert client.post(BASE + "/ask", json=request, headers=NATIVE).status_code == 400
    for change, expected in [
        ({"userDirected": False}, 403), ({"userDirected": 1}, 422),
        ({"screenshot": "data:image/png;base64,AAAA"}, 422), ({"question": "data:image/png;base64,AAAA"}, 422),
        ({"question": TEST_KEY}, 422), ({"question": " "}, 422),
    ]:
        error = client.post(BASE + "/ask", json={**request, **change}, headers=OWN)
        assert error.status_code == expected and token not in error.text and TEST_KEY not in error.text
    assert model.questions == []

    first = client.post(BASE + "/ask", json=request, headers=OWN)
    assert first.status_code == 200 and first.json()["messageId"] == request["messageId"], first.text
    assert client.post(BASE + "/ask", json=request, headers=OWN).json() == first.json()
    assert client.post(BASE + "/ask", json={**request, "question": "替换问题"}, headers=OWN).status_code == 409
    assert len(model.questions) == 1
    context = model.questions[0]
    assert isinstance(context[-1], ToolMessage) and context[-1].tool_call_id == card["stepId"]
    assert request["question"] in context[-1].content
    assert any(isinstance(m, HumanMessage) and "已有的方向" in m.content for m in context)
    assert all(request["question"] not in m.content for m in context if isinstance(m, HumanMessage))
    another_id = {**request, "messageId": str(uuid4())}
    assert client.post(BASE + "/ask", json=another_id, headers=OWN).status_code == 200
    assert len(model.questions) == 2 and first.json()["answer"] in model.questions[-1][-1].content
    assert len(model.chats) == 1
    assert restore(client, token)[0]["status"] == "awaiting_result"
    visible = client.get(BASE).text
    assert request["question"] not in visible and first.json()["answer"] not in visible
    snapshot = asyncio.run(advisor.graph.aget_state(advisor._config(subject, "one")))
    assert len(snapshot.interrupts) == 1
    assert request["question"] not in str(snapshot.values)
    assert write(client, "result", body, outcome="cancelled", result="用户已结束。").status_code == 200
    assert client.post(BASE + "/ask", json=request, headers=OWN).status_code == 409
    assert len(model.questions) == 2


def test_revised_and_cancelled_cards_are_not_reusable(mac, model):
    client, _, token, subject = mac
    original, old = proposal(client, token)
    model.summary = "只检查指定窗口里的已有内容，不填写。"
    revised, new = proposal(client, token)
    assert revised["summary"] == model.summary and revised["id"] != original["id"]
    assert write(client, "start", old).status_code == 409
    assert write(client, "decline", new).json()["status"] == "declined"
    assert write(client, "decline", new).status_code == 200
    assert write(client, "start", new).status_code == 409
    assert restore(client, token) == [] and client.get(BASE).json()["items"] == []
    snapshot = asyncio.run(advisor.graph.aget_state(advisor._config(subject, "one")))
    replies = [m for m in snapshot.values["messages"] if isinstance(m, ToolMessage)]
    assert [m.tool_call_id for m in replies] == [original["stepId"], revised["stepId"]]
    assert all("没有启动" in m.content for m in replies)


def test_single_and_bulk_deletion_cannot_race_or_orphan_pending_handoffs(mac, model):
    client, account, token, subject = mac
    one = "/api/advisor/conversations/one"
    all_threads = "/api/advisor/conversations"

    def remove(path):
        return client.delete(path, params={"accountId": account["id"]})

    _, unsent = proposal(client, token)
    assert remove(one).json() == {"deleted": 1}  # A card alone is no reason to keep it
    assert write(client, "start", unsent).status_code == 404
    _, old = proposal(client, token)
    assert write(client, "start", old).json()["started"]
    receipt = {"outcome": "completed", "result": "指定字段回读已一致。"}
    assert write(client, "result", old, **receipt).status_code == 200
    _, current = proposal(client, token)
    assert write(client, "start", current).json()["started"]
    assert write(client, "result", old, **receipt).status_code == 200
    _, other = proposal(client, token, "two")
    for path in (one, all_threads):
        conflict = remove(path)
        assert conflict.status_code == 409 and conflict.json()["detail"]["code"] == "desktop_result_pending"
    with SessionLocal() as session:
        assert threads_of(session, subject) == [subject + ":one", subject + ":two"]
    for extra in ({"screenshot": "not-allowed"}, {"result": "data:image/jpeg;base64,aaaa"}, {"result": "a" * 1001}):
        error = write(client, "result", current, **{**receipt, **extra})
        assert error.status_code == 422 and token not in error.text
    assert write(client, "result", current, outcome="failed", result="目标窗口已关闭。").status_code == 200
    assert remove(all_threads).json() == {"deleted": 2}
    assert write(client, "result", current, **receipt).status_code == 404
    assert restore(client, token) == []
    with SessionLocal() as session:
        assert threads_of(session, subject) == []


def test_concurrent_click_and_delete_cannot_both_succeed(mac):
    client, account, token, subject = mac
    _, body = proposal(client, token)
    barrier = Barrier(2)

    def delete():
        barrier.wait(timeout=5)
        return client.delete("/api/advisor/conversations/one", params={"accountId": account["id"]})

    def start():
        barrier.wait(timeout=5)
        return write(client, "start", body)

    with ThreadPoolExecutor(max_workers=2) as pool:
        futures = pool.submit(start), pool.submit(delete)
        started, removed = [f.result(timeout=12) for f in futures]
    assert [started.status_code, removed.status_code] in ([200, 409], [404, 200], [409, 200])
    if started.status_code == 200:
        assert restore(client, token)[0]["status"] == "awaiting_result"
    else:
        assert restore(client, token) == []
        assert write(client, "start", body).status_code == 404


def test_new_chat_recovers_saved_receipt_after_checkpoint_interruption(mac, model, monkeypatch):
    from app.agent import desktop

    client, account, token, subject = mac
    card, body = proposal(client, token)
    assert write(client, "start", body).json()["started"]

    async def broken(*args):
        raise RuntimeError("after database commit")

    with monkeypatch.context() as m:
        m.setattr(desktop, "close_call", broken)
        with pytest.raises(RuntimeError, match="after database commit"):
            write(client, "result", body, outcome="unverified", result="核实前连接中断。")
    assert restore(client, token)[0]["status"] == "result_received"
    assert not write(client, "start", body).json()["started"]
    assert chat(client, token, message="你收到了什么结果？").status_code == 200
    seen = [m for m in model.chats[-1] if isinstance(m, ToolMessage)]
    assert len(seen) == 1 and "核实前连接中断" in seen[0].content and seen[0].tool_call_id == card["stepId"]


def test_device_secret_never_enters_checkpoint_or_ui(mac, model):
    client, account, token, subject = mac
    card, body = proposal(client, token)
    assert write(client, "start", body).json()["started"]
    assert write(client, "result", body, outcome="failed", result="未能继续。").status_code == 200
    with SessionLocal() as session:
        for table in ["checkpoints", "checkpoint_blobs", "checkpoint_writes", "desktop_devices",
                      "desktop_delegations", "desktop_questions"]:
            for record in session.execute(text(f"SELECT * FROM {table}")):
                for field in record:
                    if isinstance(field, (bytes, bytearray, memoryview)):
                        assert token.encode() not in bytes(field) and TEST_KEY.encode() not in bytes(field)
                    else:
                        assert token not in str(field) and TEST_KEY not in str(field)
    assert token not in str(model.chats)
    assert token not in json.dumps(restore(client, token))
    bad = client.post(BASE + "/restore", headers=NATIVE, json={"desktopToken": token, "unknown": token})
    assert bad.status_code == 422 and token not in bad.text


def test_another_client_cannot_reject_the_original_macs_open_card_by_chatting(mac, model):
    client, account, token, _ = mac
    _, body = proposal(client, token)
    other_device = register(client, account["id"])
    # Neither an old client without desktop fields nor a second native install
    # can silently answer the original computer's outstanding authorization.
    for proof in [None, other_device]:
        response = chat(client, proof, message="这次只是查看进度。")
        assert response.status_code == 409
        assert response.json()["detail"]["code"] == "desktop_decision_pending"
    assert len(model.chats) == 1
    assert write(client, "start", body).json()["started"]
    assert chat(client, headers={}).json()["detail"]["code"] == "desktop_result_pending"
    assert not client.post("/api/advisor/stop", json={"conversationId": "one"}).json()["stopping"]
    assert restore(client, token)[0]["status"] == "awaiting_result"
    assert write(client, "result", body, outcome="cancelled", result="由本人结束。").status_code == 200


def test_an_obsolete_proposal_is_not_restored_and_cannot_block_the_next_one(mac):
    from app.agent import desktop

    client, _, token, subject = mac
    _, old = proposal(client, token)
    previous = restore(client, token)[0]
    # A previous version advanced the checkpoint but did not mark its proposal declined.
    asyncio.run(desktop.close_call(advisor.graph, advisor._config(subject, "one"), previous))
    assert restore(client, token) == []
    assert write(client, "start", old).status_code == 409
    card, latest = proposal(client, token)
    assert card["id"] != old["delegationId"]
    assert write(client, "start", latest).json()["started"]


def test_final_receipt_expires_the_last_question_even_when_its_local_model_failed(mac):
    client, _, token, _ = mac
    _, body = proposal(client, token)
    assert write(client, "start", body).json()["started"]
    pending = write(client, "ask", body, messageId="pending", question="这个信息确认过吗？",
                    userDirected=True, desktopModel="codex").json()
    assert pending["type"] == "desktop_model"
    assert write(client, "result", body, outcome="cancelled", result="经本人选择已结束。").status_code == 200
    late = write(client, "model", {"desktopToken": token, "conversationId": "one"},
                 requestId=pending["requestId"], failed=True)
    assert late.status_code == 409


def test_result_must_be_plain_text_and_must_match_an_allowed_outcome(mac):
    client, _, token, _ = mac
    _, body = proposal(client, token)
    assert write(client, "start", body).json()["started"]
    for outcome, result in [("unknown", "不明确的结果"), ("completed", "  "), ("completed", "含\x1b控制符"),
                            ("failed", "data:audio/wav,hidden"), ("failed", token), ("cancelled", ["x"])]:
        rejected = write(client, "result", body, outcome=outcome, result=result)
        assert rejected.status_code == 422 and token not in rejected.text
    assert restore(client, token)[0]["status"] == "awaiting_result"
    assert write(client, "result", body, outcome="unverified", result="尚待核实。\n请本人接管。").status_code == 200


def test_a_native_application_card_still_needs_its_own_explicit_confirmation_after_model_switch(mac, monkeypatch):
    from tests.test_advisor_application_tools import Proposes, manual_rows

    client, _, token, subject = mac
    scripted = Proposes(tool="propose_manual_application", arguments={"school": "Example Study", "name": "Sample"})
    monkeypatch.setattr(graph_module, "get_chat_model", lambda **kwargs: scripted)
    reply = chat(client, token, message="请添加 Example Study 的 Sample 项目。")
    card, = [e for e in events(reply) if e["type"] == "confirm"]
    assert card["kind"] == "confirm_application" and manual_rows(subject) == 0
    confirm = {"conversationId": "one", "interruptId": card["id"], "approved": True, "desktopToken": token}
    path = "/api/advisor/confirm"
    assert client.post(path, headers=NATIVE, json={**confirm, "desktopModel": "codex"}).status_code == 403
    assert client.post(path, headers=OWN, json={**confirm, "approved": "yes"}).status_code == 422
    # A generic old-client confirmation must not apply to a different card on this Mac.
    for body in [{"conversationId": "one", "approved": True}, {**confirm, "interruptId": "stale"}]:
        assert events(client.post(path, headers=OWN, json=body))[0]["code"] == "nothing_pending"
    assert manual_rows(subject) == 0
    approved = client.post(path, headers=OWN, json=confirm)
    assert manual_rows(subject) == 1 and any(e.get("write") for e in events(approved))


def test_a_native_chat_never_sends_the_request_credentials_to_its_model(mac, model):
    client, _, token, _ = mac
    for secret in [TEST_KEY, token]:
        error = chat(client, token, message="请避免输出 " + secret)
        assert error.status_code == 422 and secret not in error.text
    assert not model.chats


def test_restore_only_confirms_losses_in_the_signed_in_macs_supplied_conversations(mac, login_mode):
    client, account, token, subject = mac
    other_token = register(client, account["id"])
    path = "/api/advisor/conversations"
    for name in ["removed-a", "removed-b", "not-requested"]:
        proposal(client, token, name)
        removed = client.delete(f"{path}/{name}", params={"accountId": account["id"]})
        assert removed.json() == {"deleted": 1}
    # No visible receipt for either of these does not mean the conversation was deleted.
    _, declined = proposal(client, token, "declined")
    assert write(client, "decline", declined).status_code == 200
    proposal(client, other_token, "other-device")
    put_thread(subject, "ordinary")
    _, complete = proposal(client, token, "completed")
    assert write(client, "start", complete).json()["started"]
    assert write(client, "result", complete, result="本人已核对。", outcome="completed").status_code == 200

    # A second account still owns a thread with the same local id.
    stranger = new_client()
    foreign_account = login(stranger, login_mode)["account"]
    foreign = register(stranger, foreign_account["id"])
    proposal(stranger, foreign, "removed-a")
    known = ["ordinary", "other-device", "removed-b", "declined", "removed-a", "completed", "removed-b"]
    body = {"desktopToken": token, "knownConversations": known}
    restored = write(client, "restore", body)
    assert restored.status_code == 200, restored.text
    assert restored.json()["removedConversations"] == ["removed-b", "removed-a"]
    assert [i["conversationId"] for i in restored.json()["items"]] == ["completed"]
    assert "removedConversations" not in client.get(BASE).json()
    assert write(stranger, "restore", body).status_code == 403
    assert write(stranger, "restore", {"desktopToken": foreign}, knownConversations=["removed-a"]).json()[
        "removedConversations"] == []


def test_restore_known_conversations_are_optional_bounded_and_cannot_escape_the_subject(mac):
    client, account, token, subject = mac
    body = {"desktopToken": token}
    legacy = write(client, "restore", body)
    assert legacy.status_code == 200 and legacy.json() == {"accountId": account["id"], "items": []}
    for ids in [[], [f"gone-{i}" for i in range(100)]]:
        response = write(client, "restore", body, knownConversations=ids)
        assert response.status_code == 200, response.text
        assert response.json()["removedConversations"] == ids
    for invalid in [[subject + ":one"], ["a" * 41], [""], ["x\n"], [42], ["x"] * 101, "one"]:
        response = write(client, "restore", body, knownConversations=invalid)
        assert response.status_code == 422 and token not in response.text and subject not in response.text


def test_a_waiting_result_alone_protects_the_thread_across_devices_and_bulk_delete(mac):
    from app.services.conversations import THREAD_TABLES

    client, account, token, subject = mac
    other = register(client, account["id"])
    _, pending = proposal(client, other, "detached")
    assert write(client, "start", pending).json()["started"]
    kept = put_thread(subject, "keep-as-well")
    # Model a service interruption where the separate graph store lost its rows.
    with SessionLocal.begin() as session:
        for table in THREAD_TABLES:
            session.execute(text(f"DELETE FROM {table} WHERE thread_id = :id"), {"id": subject + ":detached"})
    for route in ["/api/advisor/conversations/detached", "/api/advisor/conversations"]:
        response = client.delete(route, params={"accountId": account["id"]})
        assert response.status_code == 409 and response.json()["detail"]["code"] == "desktop_result_pending"
    body = {"desktopToken": token, "knownConversations": ["detached", "keep-as-well", "gone"]}
    state = write(client, "restore", body)
    assert state.status_code == 200, state.text
    assert state.json()["removedConversations"] == ["gone"] and state.json()["items"] == []
    with SessionLocal() as session:
        assert kept in threads_of(session, subject)
    assert restore(client, other)[0]["status"] == "awaiting_result"


def test_explicit_account_deletion_cleans_all_its_handoffs_questions_and_checkpoints(mac, login_mode):
    from app.models.desktop import DesktopDelegation, DesktopDevice, DesktopQuestion

    client, account, token, subject = mac
    other = register(client, account["id"])
    _, pending = proposal(client, token, "same-id")
    assert write(client, "start", pending).json()["started"]
    question = write(client, "ask", pending, question="还需哪些信息？", messageId="ask-1",
                     userDirected=True, desktopModel="codex").json()
    answer = write(client, "model", {"desktopToken": token}, conversationId="same-id", requestId=question["requestId"],
                   reply='{"content":"请由本人确认。"}')
    assert answer.status_code == 200
    _, proposed = proposal(client, other, "not-started")
    _, done = proposal(client, other, "done")
    assert write(client, "start", done).json()["started"]
    assert write(client, "result", done, outcome="failed", result="缺少输入。").status_code == 200
    stranger = new_client()
    foreign_account = login(stranger, login_mode)["account"]
    foreign = register(stranger, foreign_account["id"])
    _, untouched = proposal(stranger, foreign, "same-id")
    ids = [item["delegationId"] for item in (pending, proposed, done)]
    key = (pending["delegationId"], "ask-1")
    wrong = client.request("DELETE", "/api/auth/account", json={"email": foreign_account["email"]})
    assert wrong.status_code == 422
    with SessionLocal() as session:
        assert session.get(DesktopQuestion, key).answer == "请由本人确认。"
        assert len(threads_of(session, subject)) == 3
    deleted = client.request("DELETE", "/api/auth/account", json={"email": account["email"]})
    assert deleted.status_code == 200 and deleted.json()["deleted"]
    with SessionLocal() as session:
        assert not threads_of(session, subject)
        assert session.scalar(select(DesktopDevice.id).where(DesktopDevice.client_id == subject)) is None
        assert not session.scalars(select(DesktopDelegation.id).where(DesktopDelegation.id.in_(ids))).all()
        assert session.get(DesktopQuestion, key) is None
    assert write(client, "restore", {"desktopToken": token}).status_code == 401
    assert write(stranger, "start", untouched).json()["started"]
