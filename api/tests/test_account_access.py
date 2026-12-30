"""Public contracts for explicit registration, sign-in, recovery and display identity."""

import base64
import io

import pytest
from sqlalchemy import select

from app.config import settings
from app.db import SessionLocal
from app.models.account import Account
from tests.auth_helpers import login, login_mode, new_client, outbox, unique_email, unique_ip  # noqa: F401

PASSWORD = "秋天的公园 / a quiet afternoon"
OTHER = "Evening ferry on the river"


def code(client, box, email, purpose):
    sent = client.post(
        "/api/auth/code", json={"email": email, "purpose": purpose}, headers={"X-Forwarded-For": unique_ip()}
    )
    assert sent.status_code == 200
    return box.last_code(email)


def register(client, box, email):
    otp = code(client, box, email, "register")
    answer = client.post("/api/auth/register", json={"email": email, "code": otp, "password": PASSWORD})
    assert answer.status_code == 200
    assert answer.json()["created"] is True
    return answer.json()["account"]


def password(client, email, value=PASSWORD):
    return client.post(
        "/api/auth/login", json={"email": email, "password": value}, headers={"X-Forwarded-For": unique_ip()}
    )


def me(client):
    return client.get("/api/auth/me").json()["account"]


@pytest.fixture
def mailer(login_mode, monkeypatch):  # noqa: F811 - imported pytest fixture
    monkeypatch.setattr(settings, "auth_code_resend_seconds", 0)
    return login_mode


def test_register_and_return_on_another_device(mailer):
    web, mac, email = new_client(), new_client(), unique_email()
    assert web.get("/api/auth/me").json()["authVersion"] == 2
    account = register(web, mailer, email)
    assert account["hasPassword"] and account["profileVersion"] == 0
    assert password(mac, " " + email.upper()).status_code == 200
    assert me(mac) == me(web) == account
    assert "password_hash" not in account and "passwordHash" not in account
    with SessionLocal() as s:
        record = s.scalar(select(Account).where(Account.email == email))
        assert record.password_hash.startswith("$argon2id$") and PASSWORD not in record.password_hash
    assert mac.post("/api/auth/logout").status_code == 200
    assert me(mac) is None and me(web) == account


def test_login_code_cannot_register_or_reset(mailer):
    c, email = new_client(), unique_email()
    otp = code(c, mailer, email, "login")
    payload = {"email": email, "code": otp}
    assert c.post("/api/auth/register", json={**payload, "password": PASSWORD}).status_code == 400
    assert c.post("/api/auth/reset-password", json={**payload, "password": PASSWORD}).status_code == 400
    assert c.post("/api/auth/verify", json=payload).status_code == 400
    assert c.post("/api/auth/verify", json={**payload, "purpose": "login"}).status_code == 404
    assert me(c) is None
    with SessionLocal() as s:
        assert s.scalar(select(Account.id).where(Account.email == email)) is None


def test_password_for_original_code_account_and_reset(mailer):
    a, b, email = new_client(), new_client(), unique_email()
    original = login(a, mailer, email)["account"]
    assert not original["hasPassword"]
    otp = code(b, mailer, email, "login")
    body = {"email": email, "code": otp, "purpose": "login"}
    assert b.post("/api/auth/verify", json=body).json()["created"] is False
    assert b.post("/api/auth/verify", json=body).status_code == 400
    assert me(a)["id"] == me(b)["id"]
    for old, new in [(None, PASSWORD), (PASSWORD, OTHER)]:
        otp = code(a, mailer, email, "reset")
        payload = {"email": email, "password": new, "code": otp}
        assert a.post("/api/auth/reset-password", json=payload).status_code == 200
        assert a.post("/api/auth/reset-password", json=payload).status_code == 400
        assert me(a) is None and me(b) is None
        if old:
            assert password(b, email, old).status_code == 401
        assert password(a, email, new).status_code == 200
        assert password(b, email, new).status_code == 200
        assert me(a)["id"] == original["id"] and me(a)["hasPassword"]


def test_register_never_resets_existing_account(mailer):
    account, other, email = new_client(), new_client(), unique_email()
    register(account, mailer, email)
    body = {"email": email, "code": code(other, mailer, email, "register"), "password": OTHER}
    assert other.post("/api/auth/register", json=body).status_code == 409
    assert me(other) is None
    assert password(other, email).status_code == 200


def test_refusals_and_limits(mailer):
    c, email = new_client(), unique_email()
    register(c, mailer, email)
    first = password(new_client(), email, OTHER)
    missing = password(new_client(), unique_email(), OTHER)
    assert first.status_code == missing.status_code == 401 and first.json() == missing.json()
    for _ in range(4):
        assert password(new_client(), email, OTHER).status_code == 401
    limited = password(new_client(), email, OTHER)
    assert limited.status_code == 429 and int(limited.headers["Retry-After"]) > 0
    assert me(c)["email"] == email


def test_password_constraints_and_validation_privacy(mailer):
    c, email = new_client(), unique_email()
    otp = code(c, mailer, email, "register")
    for value in ["too short", "a" * 18, "x" * 129, PASSWORD * 100]:
        response = c.post("/api/auth/register", json={"code": otp, "email": email, "password": value})
        assert response.status_code == 422
        assert value not in response.text and otp not in response.text
    assert me(c) is None
    assert (
        c.post("/api/auth/register", json={"code": otp, "email": email, "password": PASSWORD}).status_code
        == 200
    )


def test_profile_round_trip_conflict_clear_and_ownership(mailer):
    from PIL import Image

    web, mac, email = new_client(), new_client(), unique_email()
    account = register(web, mailer, email)
    assert password(mac, email).status_code == 200
    image = io.BytesIO()
    Image.new("RGB", (128, 100), "#5cae89").save(image, "PNG")
    avatar = "data:image/png;base64," + base64.b64encode(image.getvalue()).decode()
    url = "/api/auth/identity"
    form = {"accountId": account["id"], "version": 0, "displayName": "  远舟  ", "avatar": avatar}
    assert new_client().put(url, json=form).status_code == 401
    assert web.put(url, json={**form, "accountId": "another"}).status_code == 409
    assert web.put(url, json={**form, "avatar": "data:image/png;base64,QUFB"}).status_code == 422
    assert web.put(url, json=form).status_code == 200
    saved = me(mac)
    assert saved["displayName"] == "远舟" and saved["avatar"].startswith("data:image/webp;base64,")
    assert saved["profileVersion"] == 1 and "no-store" in web.get("/api/auth/me").headers["Cache-Control"]
    assert mac.put(url, json=form).status_code == 409
    assert (
        mac.put(url, json={"accountId": account["id"], "version": 1, "displayName": "新名字"}).status_code
        == 200
    )
    assert me(web)["avatar"] == saved["avatar"] and me(web)["displayName"] == "新名字"
    cleared = mac.put(url, json={**form, "version": 2, "avatar": None, "displayName": None})
    assert cleared.status_code == 200
    assert me(web)["profileVersion"] == 3 and me(web)["displayName"] is None and me(web)["avatar"] is None


def test_purpose_specific_messages_and_password_change_does_not_enrol(mailer):
    from app.services.mail import _body

    assert "重置密码" in _body("123456", "reset")
    assert "注册" in _body("123456", "register")
    assert "登录" in _body("123456", "login")
    c, email = new_client(), unique_email()
    otp = code(c, mailer, email, "reset")
    result = c.post("/api/auth/reset-password", json={"email": email, "code": otp, "password": OTHER})
    assert result.status_code == 404
    assert me(c) is None
    with SessionLocal() as db:
        assert db.scalar(select(Account).where(Account.email == email)) is None


def test_saved_identity_follows_account_deletion_and_recreation(mailer):
    a, b, email = new_client(), new_client(), unique_email()
    first = register(a, mailer, email)
    assert password(b, email).status_code == 200
    assert (
        a.put(
            "/api/auth/identity", json={"accountId": first["id"], "version": 0, "displayName": "旧昵称"}
        ).status_code
        == 200
    )
    assert a.request("DELETE", "/api/auth/account", json={"email": email}).status_code == 200
    assert me(b) is None
    second = register(a, mailer, email)
    assert second["id"] != first["id"] and second["profileVersion"] == 0
    assert second["displayName"] is None and second["avatar"] is None


def test_private_identity_writes_have_a_bounded_body(mailer):
    c = new_client()
    res = c.put("/api/auth/identity", json={"avatar": "a" * 530_000})
    assert res.status_code == 413
    assert len(res.content) < 512
