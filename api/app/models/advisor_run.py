"""One row per advisor turn or confirm (openspec/changes/observability, #110).

What a run cost and how it ended, for the admin status page and alerts. It holds **no message text and
no subject**: not the client id, the account or the conversation. A turn on an applicant's own model key
says so and has no cost (it is not the site's money), and no part of the key.
"""

from datetime import datetime
from decimal import Decimal

from sqlalchemy import JSON, Boolean, DateTime, Index, Integer, Numeric, String
from sqlalchemy.orm import Mapped, mapped_column

from app.db import Base


class AdvisorRun(Base):
    __tablename__ = "advisor_runs"
    __table_args__ = (Index("ix_advisor_runs_started_at", "started_at"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    started_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    latency_ms: Mapped[int] = mapped_column(Integer)
    # `chat`, `confirm`, or `subscription` for a Mac-provided text model.
    kind: Mapped[str] = mapped_column(String(16))
    # `ok`, `error`, `refused` (no source to answer from), `stopped` (by the applicant), `paused` (waiting
    # for a confirm).
    outcome: Mapped[str] = mapped_column(String(16))
    # The `code` of the stream's `error` event.
    error_code: Mapped[str | None] = mapped_column(String(40))
    intent: Mapped[str | None] = mapped_column(String(32))
    model_calls: Mapped[int] = mapped_column(Integer)
    input_tokens: Mapped[int] = mapped_column(Integer)
    output_tokens: Mapped[int] = mapped_column(Integer)
    cache_read_tokens: Mapped[int] = mapped_column(Integer)
    # Estimated from the configured prices; NULL on a personal key or subscription.
    cost_cny: Mapped[Decimal | None] = mapped_column(Numeric(12, 6))
    # Tool names in the order they were called.
    tools: Mapped[list[str]] = mapped_column(JSON)
    tool_failures: Mapped[int] = mapped_column(Integer)
    own_key: Mapped[bool] = mapped_column(Boolean)
    # The X-Request-ID of the request that started it, to find its log lines.
    request_id: Mapped[str | None] = mapped_column(String(32))
