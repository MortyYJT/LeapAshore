"""Login, logout, the current account, and account deletion (openspec/changes/archive/2026-10-30-account-login)."""

from typing import Annotated, Literal

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from fastapi.routing import APIRoute
from pydantic import BaseModel, ConfigDict, Field, SecretStr
from sqlalchemy.orm import Session

from app.config import settings
from app.db import get_session
from app.deps import COOKIE_NAME, SESSION_COOKIE
from app.models.account import Account
from app.net import client_ip
from app.services.accounts import delete_subject
from app.services.auth import (
    AuthError,
    LoginResult,
    account_for_token,
    end_session,
    normalize_email,
    request_code,
    verify_code,
)
from app.services.credentials import new_password, password_login, reset_password
from app.services.identity import avatar_data, save_identity


class PrivateAuthRoute(APIRoute):
    """Disable shared caching and keep submitted secrets out of validation responses."""

    def get_route_handler(self):
        handle = super().get_route_handler()

        async def private(request: Request):
            if request.method != "GET" and request.headers.get("sec-fetch-site") == "cross-site":
                return JSONResponse({"detail": "请求来源无效。"}, status_code=403)
            # Reject oversized declared bodies before JSON parsing. The validation
            # models separately cap each decoded field, including the image payload.
            maximum = 512 * 1024 if request.url.path.endswith("/identity") else 16 * 1024
            try:
                size = int(request.headers.get("content-length", "0"))
            except ValueError:
                return JSONResponse({"detail": "无效的请求长度。"}, status_code=400)
            if size > maximum:
                return JSONResponse({"detail": "提交的内容过大。"}, status_code=413)
            try:
                response = await handle(request)
            except RequestValidationError:
                response = JSONResponse({"detail": "请检查填写的内容。"}, status_code=422)
            except AuthError as error:
                response = _refuse(error)
            response.headers["Cache-Control"] = "private, no-store"
            return response

        return private


router = APIRouter(prefix="/api/auth", tags=["auth"], route_class=PrivateAuthRoute)

NOT_ENABLED = "登录未开启"


class EmailIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    email: str = Field(max_length=320)


class CodeIn(EmailIn):
    purpose: Literal["legacy", "login", "register", "reset"] = "legacy"


class VerifyIn(EmailIn):
    code: str = Field(min_length=1, max_length=12)
    purpose: Literal["legacy", "login"] = "legacy"


class PasswordIn(EmailIn):
    password: SecretStr = Field(min_length=1, max_length=512)


class VerifiedPasswordIn(PasswordIn):
    code: str = Field(pattern=r"^[0-9]{6}$")


class IdentityIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    accountId: str = Field(min_length=1, max_length=36)
    version: int = Field(ge=0)
    displayName: str | None = Field(None, max_length=64)
    avatar: str | None = Field(None, max_length=500_032)


class DeleteIn(BaseModel):
    email: str = Field(max_length=320)


def _require_enabled() -> None:
    if not settings.auth_enabled:
        raise HTTPException(404, NOT_ENABLED)


def _email(raw: str) -> str:
    email = normalize_email(raw)
    if email is None:
        raise HTTPException(422, {"code": "invalid_email", "message": "邮箱地址格式不对。"})
    return email


def _refuse(error: AuthError) -> JSONResponse:
    headers = {"Retry-After": str(error.detail["retryAfter"])} if "retryAfter" in error.detail else None
    return JSONResponse({"detail": error.detail}, status_code=error.status, headers=headers)


def _account_out(account: Account | None) -> dict | None:
    if account is None:
        return None
    return {
        "id": account.id,
        "email": account.email,
        "createdAt": account.created_at.isoformat() if account.created_at else None,
        "hasPassword": account.password_hash is not None,
        "profileVersion": account.profile_version,
        "displayName": account.display_name,
        "avatar": avatar_data(account.avatar),
    }


def _clear_cookies(response: Response) -> None:
    response.delete_cookie(SESSION_COOKIE, path="/")
    response.delete_cookie(COOKIE_NAME, path="/")


@router.get("/me")
def me(request: Request, session: Annotated[Session, Depends(get_session)]) -> dict:
    """Whether login mode is on, and who is logged in. Public, so the interface can decide what to show."""
    if not settings.auth_enabled:
        return {"authEnabled": False, "account": None}
    account = account_for_token(session, request.cookies.get(SESSION_COOKIE), include_identity=True)
    return {"authEnabled": True, "authVersion": 2, "account": _account_out(account)}


@router.post("/code")
def send_code(body: CodeIn, request: Request, session: Annotated[Session, Depends(get_session)]):
    _require_enabled()
    email = _email(body.email)
    request_code(session, email, client_ip(request), body.purpose)
    return {"sent": True, "resendAfter": settings.auth_code_resend_seconds}


def _device(request: Request) -> dict:
    return {
        "anonymous_client_id": request.cookies.get(COOKIE_NAME),
        "ip": client_ip(request),
        "user_agent": request.headers.get("user-agent"),
    }


def _signed_in(result: LoginResult) -> JSONResponse:
    response = JSONResponse(
        {"account": _account_out(result.account), "created": result.created, "merged": result.merged}
    )
    response.set_cookie(
        SESSION_COOKIE,
        result.token,
        httponly=True,
        samesite="lax",
        secure=settings.is_production,
        max_age=settings.auth_session_days * 24 * 3600,
        path="/",
    )
    # The anonymous subject now belongs to the account; after a logout the browser starts afresh.
    response.delete_cookie(COOKIE_NAME, path="/")
    return response


@router.post("/verify")
def verify(body: VerifyIn, request: Request, session: Annotated[Session, Depends(get_session)]):
    _require_enabled()
    return _signed_in(
        verify_code(session, _email(body.email), body.code, **_device(request), purpose=body.purpose)
    )


@router.post("/register")
def register(body: VerifiedPasswordIn, request: Request, session: Annotated[Session, Depends(get_session)]):
    _require_enabled()
    email = _email(body.email)
    password = new_password(body.password.get_secret_value(), email)
    return _signed_in(
        verify_code(session, email, body.code, **_device(request), purpose="register", password=password)
    )


@router.post("/login")
def sign_in(body: PasswordIn, request: Request, session: Annotated[Session, Depends(get_session)]):
    _require_enabled()
    return _signed_in(
        password_login(session, _email(body.email), body.password.get_secret_value(), **_device(request))
    )


@router.post("/reset-password")
def reset(
    body: VerifiedPasswordIn,
    request: Request,
    response: Response,
    session: Annotated[Session, Depends(get_session)],
):
    _require_enabled()
    email = _email(body.email)
    current = account_for_token(session, request.cookies.get(SESSION_COOKIE))
    if current and current.email != email:
        raise HTTPException(409, "登录账号已变更。")
    reset_password(session, email, body.code, body.password.get_secret_value())
    if current:
        _clear_cookies(response)
    return {"changed": True}


@router.put("/identity")
def identity(body: IdentityIn, request: Request, session: Annotated[Session, Depends(get_session)]):
    _require_enabled()
    owner = account_for_token(session, request.cookies.get(SESSION_COOKIE))
    if owner is None:
        raise HTTPException(401, "需要登录")
    fields = body.model_dump(include={"displayName", "avatar"}, exclude_unset=True)
    updated = save_identity(session, owner, body.accountId, body.version, fields)
    return {"account": _account_out(updated)}


@router.post("/logout")
def logout(request: Request, response: Response, session: Annotated[Session, Depends(get_session)]) -> dict:
    _require_enabled()
    end_session(session, request.cookies.get(SESSION_COOKIE))
    _clear_cookies(response)
    return {"ok": True}


@router.delete("/account")
def delete_account(
    body: DeleteIn, request: Request, response: Response, session: Annotated[Session, Depends(get_session)]
) -> dict:
    """Delete the logged-in account and everything it owns. The body repeats the email as confirmation."""
    _require_enabled()
    account = account_for_token(session, request.cookies.get(SESSION_COOKIE))
    if account is None:
        raise HTTPException(401, "需要登录")
    if normalize_email(body.email) != account.email:
        raise HTTPException(422, {"code": "email_mismatch", "message": "输入的邮箱和当前账号不一致。"})
    result = delete_subject(session, account.client_id)
    _clear_cookies(response)
    return {"deleted": True, **result}
