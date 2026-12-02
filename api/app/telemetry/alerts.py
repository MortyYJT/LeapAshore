"""Alert emails to the owner (openspec/changes/observability D4, #110).

`alert(kind, summary)` logs a warning, adds the alert to a short list the admin status page shows, and
mails `ALERT_EMAIL` at most once per kind per hour (a Redis key with a one-hour expiry). Without an
address, or with the log mail backend, nothing is mailed. A failure anywhere here is logged and never
raised: an alert must not break what it reports on.

Kinds: `5xx` (a burst of server errors, counted by `ServerErrorMiddleware`), `model_account` (the
model provider refused the site's account for money), `reminders` (the reminder run failed, or an
email was given up on).
"""

import asyncio
import json
import logging
import smtplib
import time
from datetime import UTC, datetime
from email.message import EmailMessage

import redis
from starlette.types import ASGIApp, Message, Receive, Scope, Send

from app.config import settings

logger = logging.getLogger(__name__)

PREFIX = f"{settings.limits_key_prefix}alert"
KEPT = 20
WINDOW_MINUTES = 5
TITLES = {
    "5xx": "接口连续出错",
    "model_account": "模型账户被拒（余额或额度）",
    "reminders": "截止提醒发送失败",
}


def _redis() -> redis.Redis:
    return redis.Redis.from_url(settings.redis_url, socket_timeout=2, socket_connect_timeout=2)


def _mail(to: str, subject: str, body: str) -> None:
    message = EmailMessage()
    message["From"] = settings.mail_from
    message["To"] = to
    message["Subject"] = subject
    message.set_content(body)
    with smtplib.SMTP_SSL(settings.smtp_host, settings.smtp_port, timeout=settings.smtp_timeout_seconds) as server:
        server.login(settings.smtp_user, settings.smtp_password)
        server.send_message(message)


def alert(kind: str, summary: str) -> bool:
    """Report `kind`; True when an email went out for it."""
    logger.warning("alert %s: %s", kind, summary)
    mailed = False
    try:
        client = _redis()
        first = bool(client.set(f"{PREFIX}:once:{kind}", "1", nx=True, ex=3600))
        if first and settings.alert_email and settings.mail_backend == "smtp":
            title = TITLES.get(kind, kind)
            body = (f"{title}\n\n{summary}\n\n时间（UTC）：{datetime.now(UTC).isoformat(timespec='seconds')}\n"
                    "一小时内同类告警不再发邮件；管理页「运行状况」列出最近 20 条。\n")
            try:
                _mail(settings.alert_email, f"[鱼跃彼岸告警] {kind}: {title}", body)
                mailed = True
            except Exception as error:  # noqa: BLE001
                logger.error("could not mail alert %s: %s", kind, type(error).__name__)
        entry = {"at": datetime.now(UTC).isoformat(timespec="seconds"), "kind": kind, "summary": summary[:300],
                 "mailed": mailed}
        client.lpush(f"{PREFIX}:recent", json.dumps(entry, ensure_ascii=False))
        client.ltrim(f"{PREFIX}:recent", 0, KEPT - 1)
    except Exception:  # noqa: BLE001 - Redis down: the log line above is all there is
        logger.exception("could not record alert %s", kind)
    return mailed


def recent() -> list[dict]:
    try:
        return [json.loads(item) for item in _redis().lrange(f"{PREFIX}:recent", 0, KEPT - 1)]
    except Exception:  # noqa: BLE001
        logger.exception("could not read recent alerts")
        return []


def count_server_error(now: float | None = None) -> None:
    """Count one 5xx response; alert when the last five minutes hold `alert_5xx_threshold` of them."""
    minute = int((now or time.time()) // 60)
    try:
        client = _redis()
        key = f"{PREFIX}:5xx:{minute}"
        client.incr(key)
        client.expire(key, 60 * (WINDOW_MINUTES + 1))
        values = client.mget([f"{PREFIX}:5xx:{minute - i}" for i in range(WINDOW_MINUTES)])
        total = sum(int(value) for value in values if value)
        # Once per window, however many errors follow, so the alert list is not flooded.
        burst = total >= settings.alert_5xx_threshold and client.set(
            f"{PREFIX}:5xx:burst", "1", nx=True, ex=60 * WINDOW_MINUTES)
    except Exception:  # noqa: BLE001
        logger.exception("could not count a server error")
        return
    if burst:
        alert("5xx", f"{WINDOW_MINUTES} 分钟内 {total} 个 5xx 响应。看 api 日志里同一时间的 ERROR 和请求 id。")


class ServerErrorMiddleware:
    """Counts responses with a status of 500 or more. Pure ASGI, so streams are not buffered."""

    def __init__(self, app: ASGIApp) -> None:
        self.app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        status = {"code": 0}

        async def watch(message: Message) -> None:
            if message["type"] == "http.response.start":
                status["code"] = message["status"]
            await send(message)

        try:
            await self.app(scope, receive, watch)
        except Exception:
            status["code"] = status["code"] or 500
            raise
        finally:
            if status["code"] >= 500:
                await asyncio.to_thread(count_server_error)
