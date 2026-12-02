"""Langfuse Cloud tracing of advisor turns (openspec/changes/observability D2).

Off unless `LANGFUSE_PUBLIC_KEY` and `LANGFUSE_SECRET_KEY` are both set: then no client is built and no
request leaves. When on, a turn on the site's model account gets Langfuse's LangChain callback, so its
model calls, tools and retrieval steps are sent with their text. What is not sent: any account id,
client id or email (the session is a hash of the conversation's thread); anything shaped like an email
or an API key anywhere in a payload is replaced by `[masked]`. A turn on an applicant's own key is never
traced: they chose their provider, not ours.
"""

import hashlib
import logging
import re
from typing import Any

from langfuse import Langfuse
from langfuse.langchain import CallbackHandler
from langfuse.types import MaskOtelSpansParams, MaskOtelSpansResult, OtelSpanPatch

from app.config import settings

logger = logging.getLogger(__name__)

MASK = "[masked]"
_SECRETS = re.compile(
    r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+"  # an email address
    r"|\bsk-[A-Za-z0-9_-]{8,}"  # an OpenAI-style key
    r"|\bBearer\s+[^\s\"']+",  # a bearer credential
)
# Tests send spans here instead of to Langfuse.
_EXPORTER = None
_client: Langfuse | None = None


def enabled() -> bool:
    return bool(settings.langfuse_public_key and settings.langfuse_secret_key)


def mask(*, data: Any, **_: Any) -> Any:
    """Replace emails and key-shaped strings, however deep they sit in a payload."""
    if isinstance(data, str):
        return _SECRETS.sub(MASK, data)
    if isinstance(data, dict):
        return {key: mask(data=value) for key, value in data.items()}
    if isinstance(data, (list, tuple)):
        return [mask(data=value) for value in data]
    return data


# LangGraph copies the run config's `configurable` values (the thread id, which starts with the client
# id, and the client id itself) into every run's metadata, and Langfuse exports metadata as span
# attributes. Only these metadata keys are kept; any other is deleted before export, so a value added to
# the config later cannot leak either.
KEPT_METADATA = frozenset({
    "langfuse_session_id", "langfuse_tags", "ls_provider", "ls_model_name", "ls_model_type",
    "ls_temperature", "ls_max_tokens", "ls_integration", "langgraph_node", "langgraph_step",
    "is_langchain_root", "lc_versions",
})


def drop_metadata(*, params: MaskOtelSpansParams) -> MaskOtelSpansResult:
    patches = {}
    for identifier, span in params.spans.items():
        dropped = tuple(
            key for key in (span.attributes or {})
            if ".metadata." in key and key.rsplit(".metadata.", 1)[1].split(".", 1)[0] not in KEPT_METADATA
        )
        if dropped:
            patches[identifier] = OtelSpanPatch(delete_attributes=dropped)
    return MaskOtelSpansResult(span_patches=patches)


def session_id(thread: str) -> str:
    """The conversation's Langfuse session: a hash, so neither the subject nor the conversation id is sent."""
    return hashlib.sha256(thread.encode()).hexdigest()[:16]


def _get() -> Langfuse:
    global _client
    if _client is None:
        extra = {"span_exporter": _EXPORTER} if _EXPORTER is not None else {}
        _client = Langfuse(
            public_key=settings.langfuse_public_key,
            secret_key=settings.langfuse_secret_key,
            base_url=settings.langfuse_base_url,
            environment=settings.app_env.strip().lower() or "development",
            mask=mask,
            mask_otel_spans=drop_metadata,
            **extra,
        )
    return _client


def handler(thread: str, kind: str) -> tuple[CallbackHandler | None, dict]:
    """The callback and the run metadata for one turn, or `(None, {})` when tracing is off."""
    if not enabled():
        return None, {}
    try:
        _get()
        callback = CallbackHandler(public_key=settings.langfuse_public_key)
    except Exception:  # noqa: BLE001 - tracing must never stop a turn
        logger.exception("could not start Langfuse tracing; the turn runs untraced")
        return None, {}
    return callback, {"langfuse_session_id": session_id(thread), "langfuse_tags": [kind]}


def flush() -> None:
    if _client is not None:
        try:
            _client.flush()
        except Exception:  # noqa: BLE001
            logger.exception("could not flush Langfuse")


def reset() -> None:
    """Forget the client (tests, or after the keys change)."""
    global _client
    if _client is not None:
        flush()
        try:
            _client.shutdown()
        except Exception:  # noqa: BLE001
            pass
    _client = None
