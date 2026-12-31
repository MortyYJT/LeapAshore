"""One record per advisor turn or confirm, without content (openspec/changes/observability D1, #110).

A `Run` is filled from two places: `RunUsage`, a LangChain callback in the turn's config, counts model
calls and tokens; `see` reads the SSE events the turn sends the page (intent, tool steps, a confirm
card, a refusal, a stop, an error code). `save` writes the row after the turn has ended; a failure to
write is logged and never reaches the applicant.
"""

import asyncio
import json
import logging
import time
import uuid
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from typing import Any

from langchain_core.callbacks import AsyncCallbackHandler
from langchain_core.outputs import LLMResult
from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from app.config import settings
from app.db import SessionLocal
from app.models.advisor_run import AdvisorRun

logger = logging.getLogger(__name__)

RETENTION = timedelta(days=180)
OK, ERROR, REFUSED, STOPPED, PAUSED = "ok", "error", "refused", "stopped", "paused"


@dataclass
class Run:
    kind: str
    own_key: bool
    request_id: str | None
    started_at: datetime = field(default_factory=lambda: datetime.now(timezone.utc))
    started: float = field(default_factory=time.monotonic)
    intent: str | None = None
    error_code: str | None = None
    stopped: bool = False
    paused: bool = False
    refused: bool = False
    model_calls: int = 0
    input_tokens: int = 0
    output_tokens: int = 0
    cache_read_tokens: int = 0
    tools: list[str] = field(default_factory=list)
    tool_failures: int = 0
    _tool_steps: set[str] = field(default_factory=set)

    def see(self, event: str) -> None:
        """Read one SSE event (`data: {...}`) of the turn."""
        try:
            payload = json.loads(event.removeprefix("data: ").strip())
        except ValueError:
            return
        kind = payload.get("type")
        if kind == "intent":
            self.intent = payload.get("intent")
        elif kind == "step":
            step_id, status = payload.get("id"), payload.get("status")
            if status == "running" and payload.get("kind") == "tool" and payload.get("name"):
                self._tool_steps.add(step_id)
                self.tools.append(payload["name"])
            elif status == "failed" and step_id in self._tool_steps:
                self.tool_failures += 1
        elif kind == "confirm":
            self.paused = True
        elif kind == "citations" and payload.get("gate") == "refuse":
            self.refused = True
        elif kind == "stopped":
            self.stopped = True
        elif kind == "error":
            self.error_code = payload.get("code") or "unknown"

    @property
    def outcome(self) -> str:
        if self.error_code:
            return ERROR
        if self.stopped:
            return STOPPED
        if self.paused:
            return PAUSED
        if self.refused:
            return REFUSED
        return OK

    def count(self, response: LLMResult) -> None:
        """Add one finished model call's usage, as the provider reported it."""
        self.model_calls += 1
        found = False
        for generations in response.generations:
            for generation in generations:
                usage = getattr(getattr(generation, "message", None), "usage_metadata", None)
                if usage:
                    found = True
                    self.input_tokens += int(usage.get("input_tokens") or 0)
                    self.output_tokens += int(usage.get("output_tokens") or 0)
                    details = usage.get("input_token_details") or {}
                    self.cache_read_tokens += int(details.get("cache_read") or 0)
        if not found and response.llm_output:
            usage = response.llm_output.get("token_usage") or {}
            self.input_tokens += int(usage.get("prompt_tokens") or 0)
            self.output_tokens += int(usage.get("completion_tokens") or 0)

    def cost_cny(self) -> Decimal | None:
        """The site's spend, at the configured DeepSeek prices; None on an applicant's own key."""
        if self.own_key or self.kind == "subscription":
            return None
        miss = max(self.input_tokens - self.cache_read_tokens, 0)
        yuan = (
            self.cache_read_tokens * settings.collect_price_cache_hit
            + miss * settings.collect_price_cache_miss
            + self.output_tokens * settings.collect_price_output
        ) / 1_000_000
        return Decimal(str(round(yuan, 6)))

    def row(self) -> AdvisorRun:
        return AdvisorRun(
            id=str(uuid.uuid4()), started_at=self.started_at,
            latency_ms=round((time.monotonic() - self.started) * 1000),
            kind=self.kind, outcome=self.outcome, error_code=self.error_code, intent=self.intent,
            model_calls=self.model_calls, input_tokens=self.input_tokens, output_tokens=self.output_tokens,
            cache_read_tokens=self.cache_read_tokens, cost_cny=self.cost_cny(), tools=list(self.tools),
            tool_failures=self.tool_failures, own_key=self.own_key, request_id=self.request_id,
        )


class RunUsage(AsyncCallbackHandler):
    """Counts each finished model call of the turn into its `Run`."""

    def __init__(self, run: Run) -> None:
        self.run = run

    async def on_llm_end(self, response: LLMResult, **kwargs: Any) -> None:
        self.run.count(response)


def _insert(row: AdvisorRun) -> None:
    with SessionLocal() as session:
        session.add(row)
        session.commit()


async def save(run: Run) -> None:
    try:
        await asyncio.to_thread(_insert, run.row())
    except Exception:  # noqa: BLE001 - a lost record must not fail the applicant's turn
        logger.exception("could not write the advisor run record")


def prune(session: Session, apply: bool, now: datetime | None = None) -> int:
    """Records older than the retention: counted, and deleted when `apply`."""
    cutoff = (now or datetime.now(timezone.utc)) - RETENTION
    old = AdvisorRun.started_at < cutoff
    if not apply:
        return session.scalar(select(func.count()).select_from(AdvisorRun).where(old)) or 0
    return session.execute(delete(AdvisorRun).where(old)).rowcount or 0
