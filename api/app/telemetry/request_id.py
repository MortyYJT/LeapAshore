"""A request id on every API response and on every log record made while the request runs.

Pure ASGI, so a streamed advisor answer is not buffered. A well-formed incoming `X-Request-ID` (a proxy
may set one) is kept; otherwise a new one is made. Log records get it as `request_id` ("-" outside a
request) through the record factory, the way `app.agent.model_key` scrubs records, so it reaches every
logger. The api process's own warnings and errors are printed with it.
"""

import logging
import re
import uuid
from contextvars import ContextVar

from starlette.types import ASGIApp, Message, Receive, Scope, Send

logger = logging.getLogger(__name__)

HEADER = b"x-request-id"
_VALID = re.compile(rb"^[A-Za-z0-9-]{8,32}$")
_current: ContextVar[str | None] = ContextVar("request_id", default=None)


def current() -> str | None:
    return _current.get()


class RequestIdMiddleware:
    def __init__(self, app: ASGIApp) -> None:
        self.app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        incoming = dict(scope.get("headers") or []).get(HEADER, b"")
        request_id = incoming.decode() if _VALID.match(incoming) else uuid.uuid4().hex[:16]
        token = _current.set(request_id)

        started = False

        async def send_with_id(message: Message) -> None:
            nonlocal started
            if message["type"] == "http.response.start":
                started = True
                headers = [(k, v) for k, v in message.get("headers", []) if k.lower() != HEADER]
                message = {**message, "headers": [*headers, (b"X-Request-ID", request_id.encode())]}
            await send(message)

        try:
            await self.app(scope, receive, send_with_id)
        except Exception:
            # Logged here, while the id is still set: the server's own traceback goes to a logger that
            # prints no id. Answered here too, so the 500 carries the id; the outer error middleware
            # sees a started response and only re-raises.
            logger.exception("unhandled error in %s %s", scope.get("method"), scope.get("path"))
            if not started:
                await send_with_id({"type": "http.response.start", "status": 500,
                                    "headers": [(b"content-type", b"text/plain; charset=utf-8")]})
                await send_with_id({"type": "http.response.body", "body": b"Internal Server Error"})
            raise
        finally:
            _current.reset(token)


FORMAT = "%(asctime)s %(levelname)s %(name)s [%(request_id)s] %(message)s"


def install() -> None:
    """Give every log record a `request_id`, and print the root logger's records with it."""
    previous = logging.getLogRecordFactory()
    if not getattr(previous, "adds_request_id", False):

        def factory(*args, **kwargs) -> logging.LogRecord:
            record = previous(*args, **kwargs)
            record.request_id = _current.get() or "-"
            return record

        factory.adds_request_id = True  # type: ignore[attr-defined]
        logging.setLogRecordFactory(factory)
    root = logging.getLogger()
    if not root.handlers:
        # Without a handler the root logger falls back to printing the bare message of warnings and
        # above; keep that level, add the time, the logger and the request id.
        handler = logging.StreamHandler()
        handler.setFormatter(logging.Formatter(FORMAT))
        handler.setLevel(logging.WARNING)
        root.addHandler(handler)
