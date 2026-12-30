"""Password sign-in and verified recovery reuse the email owner's existing data subject."""

import secrets
import unicodedata
from datetime import timedelta
from threading import BoundedSemaphore

from argon2 import PasswordHasher, Type
from argon2.exceptions import InvalidHashError, VerificationError
from sqlalchemy import case, delete, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.models.account import Account, AuthSession, PasswordWindow
from app.services.auth import (
    AuthError,
    LoginResult,
    _check_code,
    _retry_after,
    hash_token,
    login_account,
    now,
    start_session,
)

_HASHER = PasswordHasher(time_cost=3, memory_cost=24576, parallelism=1, type=Type.ID)
# Same work for an unknown address or an account that has not set a password.
_DUMMY = _HASHER.hash(secrets.token_urlsafe(32))
_SLOTS = BoundedSemaphore(3)
WINDOW = timedelta(minutes=15)


def new_password(value: str, email: str) -> str:
    password = unicodedata.normalize("NFC", value)
    if not 15 <= len(password) <= 128 or "\x00" in password:
        raise AuthError(422, "password_length", "密码需为 15–128 个字符。")
    key = password.strip().casefold()
    common = {
        "123456789012345",
        "1234567890123456",
        "12345678901234567890",
        "qwertyuiopasdfghjkl",
        "password123456789",
        "passwordpassword",
        "iloveyouiloveyou",
        "abcdefghijklmnop",
        "leapashore123456",
        email.casefold(),
        email.split("@")[0].casefold(),
    }
    if not key or key in common or key in (key + key)[1:-1]:
        raise AuthError(422, "common_password", "密码过于常见，请更换。")
    return password


def encode_password(password: str) -> str:
    with _SLOTS:
        return _HASHER.hash(password)


def _bucket(scope: str, value: str) -> str:
    return hash_token(f"password/{scope}/{value}")


def _reserve(session: Session, email: str, ip: str | None) -> None:
    """Reserve before expensive work. Serialize by bucket across API processes."""
    at = now()
    rules = [(_bucket("email", email), 5)]
    if ip:
        rules.append((_bucket("ip", ip), 50))
    for key, maximum in rules:
        expired = PasswordWindow.started_at <= at - WINDOW
        counter = insert(PasswordWindow).values(bucket=key, attempts=1, started_at=at)
        counter = counter.on_conflict_do_update(
            index_elements=[PasswordWindow.bucket],
            set_={
                "started_at": case((expired, at), else_=PasswordWindow.started_at),
                "attempts": case((expired, 1), else_=PasswordWindow.attempts + 1),
            },
        ).returning(PasswordWindow.started_at, PasswordWindow.attempts)
        start, attempts = session.execute(counter).one()
        if attempts > maximum:
            retry = _retry_after(start, WINDOW, at)
            session.rollback()
            raise AuthError(429, "password_limit", "登录尝试过多，请稍后重试或使用验证码。", retryAfter=retry)
    session.commit()


def _clear_failures(session: Session, email: str) -> None:
    session.execute(delete(PasswordWindow).where(PasswordWindow.bucket == _bucket("email", email)))


def password_login(
    session: Session,
    email: str,
    password: str,
    anonymous_client_id: str | None,
    ip: str | None,
    user_agent: str | None,
) -> LoginResult:
    _reserve(session, email, ip)
    failure = AuthError(401, "invalid_credentials", "邮箱或密码错误。")
    record = session.execute(select(Account.id, Account.password_hash).where(Account.email == email)).first()
    digest = record.password_hash if record else None
    try:
        with _SLOTS:
            _HASHER.verify(digest or _DUMMY, unicodedata.normalize("NFC", password))
    except (VerificationError, InvalidHashError):
        raise failure from None
    if not digest:
        raise failure
    account, created, merged = login_account(session, email, anonymous_client_id, mode="login")
    # A reset racing verification either revokes this session or prevents it being issued.
    current = session.scalar(select(Account.password_hash).where(Account.id == account.id).with_for_update())
    if account.id != record.id or current != digest:
        session.rollback()
        raise failure
    if _HASHER.check_needs_rehash(digest):
        account.password_hash = encode_password(unicodedata.normalize("NFC", password))
    _clear_failures(session, email)
    if ip:
        session.execute(
            update(PasswordWindow)
            .where(
                PasswordWindow.bucket == _bucket("ip", ip),
                PasswordWindow.attempts > 0,
            )
            .values(attempts=PasswordWindow.attempts - 1)
        )
    return start_session(session, account, created, merged, ip, user_agent)


def reset_password(session: Session, email: str, code: str, password: str) -> None:
    value = new_password(password, email)
    _check_code(session, email, code, "reset")
    account = session.scalar(select(Account).where(Account.email == email).with_for_update())
    if account is None:
        session.commit()
        raise AuthError(404, "not_registered", "该邮箱尚未注册。")
    account.password_hash = encode_password(value)
    _clear_failures(session, email)
    session.execute(delete(AuthSession).where(AuthSession.account_id == account.id))
    session.commit()
