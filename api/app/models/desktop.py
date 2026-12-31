"""The advisor's side of a native handoff. Screen data and desktop actions stay on the Mac."""

from datetime import datetime

from sqlalchemy import DateTime, ForeignKey, Index, String, Text, func, text
from sqlalchemy.orm import Mapped, mapped_column

from app.db import Base


class DesktopDevice(Base):
    __tablename__ = "desktop_devices"

    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    client_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("accounts.client_id", ondelete="CASCADE"), index=True,
    )
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)


class DesktopDelegation(Base):
    __tablename__ = "desktop_delegations"
    __table_args__ = (
        Index(
            "ix_desktop_one_open_per_thread", "thread_id", unique=True,
            postgresql_where=text("status IN ('proposed', 'awaiting_result')"),
        ),
    )

    # LangGraph's interrupt id, never a model-selected tool call id.
    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    device_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("desktop_devices.id", ondelete="CASCADE"), index=True,
    )
    thread_id: Mapped[str] = mapped_column(String(80), index=True)
    step_id: Mapped[str] = mapped_column(Text)
    summary: Mapped[str] = mapped_column(Text)
    status: Mapped[str] = mapped_column(String(24))
    outcome: Mapped[str | None] = mapped_column(String(16))
    result: Mapped[str | None] = mapped_column(Text)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), onupdate=func.now(),
    )


class DesktopQuestion(Base):
    """At most one advisor call for a message. A missing answer does not authorize a second call."""

    __tablename__ = "desktop_questions"

    delegation_id: Mapped[str] = mapped_column(
        String(64), ForeignKey("desktop_delegations.id", ondelete="CASCADE"), primary_key=True,
    )
    message_id: Mapped[str] = mapped_column(String(64), primary_key=True)
    question: Mapped[str] = mapped_column(Text)
    answer: Mapped[str | None] = mapped_column(Text)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
