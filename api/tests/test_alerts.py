"""Alert emails to the owner (openspec/changes/observability D4, #110): what triggers one, that a kind
mails at most once an hour, and that nothing is mailed without an address."""

import time

import pytest
import redis
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.config import settings
from app.services import reminders as reminder_service
from app.telemetry import alerts
from tests.test_model_key import CHAT, browser, events, own, upstream  # noqa: F401

OWNER = "owner@example.test"


@pytest.fixture
def mailed(monkeypatch):
    sent: list[tuple[str, str, str]] = []
    monkeypatch.setattr(alerts, "_mail", lambda to, subject, body: sent.append((to, subject, body)))
    monkeypatch.setattr(settings, "alert_email", OWNER)
    monkeypatch.setattr(settings, "mail_backend", "smtp")
    client = redis.Redis.from_url(settings.redis_url)
    for key in client.scan_iter(f"{alerts.PREFIX}*"):
        client.delete(key)
    yield sent
    for key in client.scan_iter(f"{alerts.PREFIX}*"):
        client.delete(key)


def test_a_kind_is_mailed_once_an_hour_and_every_occurrence_is_listed(mailed):
    assert alerts.alert("model_account", "余额不足") is True
    assert alerts.alert("model_account", "余额不足，又一次") is False
    assert alerts.alert("reminders", "提醒任务出错") is True
    assert [(to, "model_account" in subject or "reminders" in subject) for to, subject, _ in mailed] == [
        (OWNER, True), (OWNER, True)]
    listed = alerts.recent()
    assert [item["kind"] for item in listed] == ["reminders", "model_account", "model_account"]
    assert [item["mailed"] for item in listed] == [True, False, True]


def test_without_an_address_nothing_is_mailed(mailed, monkeypatch, caplog):
    monkeypatch.setattr(settings, "alert_email", "")
    assert alerts.alert("5xx", "十个错误") is False
    assert mailed == []
    assert "alert 5xx" in caplog.text
    assert alerts.recent()[0]["kind"] == "5xx"


def test_the_log_mail_backend_never_mails(mailed, monkeypatch):
    monkeypatch.setattr(settings, "mail_backend", "log")
    assert alerts.alert("5xx", "x") is False
    assert mailed == []


def test_a_mail_failure_is_logged_not_raised(mailed, monkeypatch, caplog):
    def broken(to, subject, body):
        raise OSError("smtp down")

    monkeypatch.setattr(alerts, "_mail", broken)
    assert alerts.alert("5xx", "x") is False
    assert "could not mail alert 5xx" in caplog.text


def test_ten_server_errors_in_five_minutes_send_one_alert(mailed):
    app = FastAPI()

    @app.get("/boom")
    def boom():
        raise RuntimeError("boom")

    @app.get("/fine")
    def fine():
        return {"ok": True}

    app.add_middleware(alerts.ServerErrorMiddleware)
    with TestClient(app, raise_server_exceptions=False) as client:
        for _ in range(9):
            assert client.get("/boom").status_code == 500
            client.get("/fine")
        assert mailed == []
        client.get("/boom")
        assert len(mailed) == 1 and "5xx" in mailed[0][1]
        client.get("/boom")
        assert len(mailed) == 1


def test_the_model_account_out_of_money_alerts_on_the_sites_key_only(upstream, mailed):  # noqa: F811
    upstream.fail = 402
    with browser() as client:
        events(client.post(CHAT, json={"conversationId": "al1", "message": "你好"}, headers=own()))
    assert mailed == [], "an applicant's own key out of money is theirs to fix"
    with browser() as client:
        events(client.post(CHAT, json={"conversationId": "al2", "message": "你好"}))
    # Sent in the background so the applicant's error is not held up: wait for it.
    deadline = time.monotonic() + 5
    while not mailed and time.monotonic() < deadline:
        time.sleep(0.05)
    assert len(mailed) == 1 and "model_account" in mailed[0][1]


def test_a_failed_reminder_run_alerts_and_still_fails(mailed, monkeypatch):
    from app import worker

    def broken(session, now):
        raise RuntimeError("database gone")

    monkeypatch.setattr(reminder_service, "plan", broken)
    with pytest.raises(RuntimeError):
        worker.send_due_reminders.run()
    assert len(mailed) == 1 and "reminders" in mailed[0][1]


def test_a_reminder_email_given_up_alerts(mailed, monkeypatch):
    from app import worker

    monkeypatch.setattr(reminder_service, "deliver", lambda session, email_id, now: "failed")
    assert worker.deliver_reminder.run("email-1") == "failed"
    assert len(mailed) == 1 and "reminders" in mailed[0][1]


def test_a_redis_failure_while_counting_never_escapes_the_middleware(mailed, monkeypatch, caplog):
    calls = {"n": 0}
    real = alerts._redis

    class Flaky:
        def __init__(self):
            self.inner = real()

        def __getattr__(self, name):
            if name == "set":
                raise redis.ConnectionError("gone")
            return getattr(self.inner, name)

    monkeypatch.setattr(alerts, "_redis", Flaky)
    monkeypatch.setattr(settings, "alert_5xx_threshold", 1)
    alerts.count_server_error()  # must not raise
    assert "could not count a server error" in caplog.text
