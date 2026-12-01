"""The admin "运行状况" figures (openspec/changes/observability, #110).

Counts only: no message, no address, no subject. Read from the tables the service already keeps
(accounts, clients, advisor runs, reminder emails, the collection queue) and the alert log. A figure
with nothing to measure is None, not zero (a latency of no turns is unknown).
"""

from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.models.account import Account
from app.models.advisor_run import AdvisorRun
from app.models.client import Client
from app.models.collect import CollectPage
from app.models.reminder import ReminderEmail
from app.telemetry import alerts

BEIJING = ZoneInfo("Asia/Shanghai")
COST_DAYS = 14


def _advisor(session: Session, now: datetime) -> dict:
    day, week = now - timedelta(days=1), now - timedelta(days=7)
    in_week = AdvisorRun.started_at >= week
    count = lambda *where: session.scalar(select(func.count()).select_from(AdvisorRun).where(*where)) or 0  # noqa: E731
    outcomes = dict(session.execute(
        select(AdvisorRun.outcome, func.count()).where(in_week).group_by(AdvisorRun.outcome)).all())
    errors = dict(session.execute(
        select(AdvisorRun.error_code, func.count())
        .where(in_week, AdvisorRun.error_code.is_not(None)).group_by(AdvisorRun.error_code)).all())
    p50, p95 = session.execute(select(
        func.percentile_cont(0.5).within_group(AdvisorRun.latency_ms),
        func.percentile_cont(0.95).within_group(AdvisorRun.latency_ms),
    ).where(in_week)).one()
    tool_rows = session.execute(select(AdvisorRun.tools, AdvisorRun.tool_failures).where(in_week)).all()

    # Cost per Beijing day for the last 14 days, today included; a day without runs costs 0.
    today = now.astimezone(BEIJING).date()
    first = today - timedelta(days=COST_DAYS - 1)
    local_day = func.date(func.timezone("Asia/Shanghai", AdvisorRun.started_at))
    spent = dict(session.execute(
        select(local_day, func.coalesce(func.sum(AdvisorRun.cost_cny), 0))
        .where(AdvisorRun.started_at >= datetime.combine(first, datetime.min.time(), BEIJING))
        .group_by(local_day)).all())
    return {
        "turns24h": count(AdvisorRun.started_at >= day),
        "turns7d": count(in_week),
        "byOutcome7d": outcomes,
        "errors7d": errors,
        "latencyMs": {"p50": round(p50) if p50 is not None else None, "p95": round(p95) if p95 is not None else None},
        "toolCalls7d": sum(len(tools or []) for tools, _ in tool_rows),
        "toolFailures7d": sum(failures for _, failures in tool_rows),
        "costByDay": [
            {"day": (first + timedelta(days=i)).isoformat(), "costCny": float(spent.get(first + timedelta(days=i), 0))}
            for i in range(COST_DAYS)
        ],
    }


def snapshot(session: Session, now: datetime | None = None) -> dict:
    now = now or datetime.now(timezone.utc)
    week = now - timedelta(days=7)
    return {
        "generatedAt": now.isoformat(),
        "accounts": {
            "total": session.scalar(select(func.count()).select_from(Account)) or 0,
            "new7d": session.scalar(select(func.count()).select_from(Account).where(Account.created_at >= week)) or 0,
        },
        "clientsSeen7d": session.scalar(select(func.count()).select_from(Client).where(Client.last_seen_at >= week)) or 0,
        "advisor": _advisor(session, now),
        "reminders": dict(session.execute(
            select(ReminderEmail.status, func.count())
            .where(ReminderEmail.created_at >= week).group_by(ReminderEmail.status)).all()),
        "collection": dict(session.execute(select(CollectPage.state, func.count()).group_by(CollectPage.state)).all()),
        "alerts": alerts.recent(),
    }
