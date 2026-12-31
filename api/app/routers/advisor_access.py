"""Request-only native capabilities and validation for advisor endpoints."""

import asyncio

from fastapi import HTTPException, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from fastapi.routing import APIRoute
from pydantic import SecretStr

from app.agent.model_key import ApplicantKey
from app.config import settings
from app.db import SessionLocal
from app.deps import COOKIE_NAME, get_optional_subject, get_subject
from app.services import desktop


def advisor_subject(request: Request, response: Response) -> str:
    # A long SSE wait must not hold an authentication pool connection that
    # the corresponding model callback needs to check the same account.
    with SessionLocal() as session:
        return get_subject(get_optional_subject(request, response, session, request.cookies.get(COOKIE_NAME)))


class AdvisorRoute(APIRoute):
    """A failed validation must not echo a body containing a Keychain capability."""

    def get_route_handler(self):
        handle = super().get_route_handler()

        async def private(request: Request):
            try:
                response = await handle(request)
            except RequestValidationError:
                response = JSONResponse({"detail": "请检查填写的内容。"}, status_code=422)
            except desktop.Error as error:
                response = JSONResponse({"detail": error.detail}, status_code=error.status)
            response.headers.setdefault("Cache-Control", "private, no-store")
            return response

        return private


def require_native(request: Request) -> None:
    # A web page cannot suppress browser-managed Fetch Metadata. The marker
    # alone is not authority: every operation also checks the account's token.
    if (not settings.auth_enabled or request.headers.get("x-leap-desktop") != "1"
            or any(name.startswith("sec-fetch-") for name in request.headers)):
        raise HTTPException(403, {"code": "native_only", "message": "请在原 Mac 操作。"})


def require_key(key: ApplicantKey | None) -> ApplicantKey:
    if key is None:
        raise HTTPException(400, {"code": "model_key_missing", "message": "请先配置个人顾问 API 密钥。"})
    return key


async def native_device(request: Request, subject: str, token: SecretStr) -> str:
    require_native(request)
    return await asyncio.to_thread(desktop.device_id, subject, token.get_secret_value())


async def for_turn(
    request: Request, subject: str, token: SecretStr | None, key: ApplicantKey | None, *, subscription: bool = False,
) -> str | None:
    if subscription and (not token or key or request.headers.get("authorization")):
        raise HTTPException(400, {"code": "model_conflict", "message": "请仅在原 Mac 使用所选的订阅。"})
    if token is None:
        return None
    device = await native_device(request, subject, token)
    if not subscription:
        require_key(key)
    return device
