"""Durable handoffs. Only an explicit local start moves a proposal into awaiting_result.

The same row serialises start, receipt and deletion. No transaction waits for a person,
a network request or an operation on a computer.
"""

import hashlib
import secrets
from uuid import uuid4

from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from app.db import SessionLocal
from app.models.account import Account
from app.models.desktop import DesktopDelegation as Delegation, DesktopDevice, DesktopQuestion

PROPOSED = "proposed"
WAITING = "awaiting_result"
RECEIVED = "result_received"
DECLINED = "declined"


class Error(Exception):
    def __init__(self, code: str, message: str, status: int = 409):
        super().__init__(message)
        self.status = status
        self.detail = {"code": code, "message": message}


def pending() -> Error:
    return Error("desktop_result_pending", "原 Mac 还没有回报最终结果，请先在原 Mac 核对任务。")


def outdated() -> Error:
    return Error("desktop_outdated", "这张任务卡已失效，请回原对话查看最新状态。")


def _digest(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def account_id(session: Session, subject: str) -> str:
    account = session.scalar(select(Account.id).where(Account.client_id == subject))
    if not account:
        raise Error("login_required", "请先登录。", 401)
    return account


def register(subject: str, account: str) -> str:
    with SessionLocal.begin() as session:
        if account_id(session, subject) != account:
            raise Error("account_changed", "当前账号已变更，请重新登录。", 403)
        token = secrets.token_urlsafe(32)
        session.add(DesktopDevice(id=str(uuid4()), client_id=subject, token_hash=_digest(token)))
        return token


def device_id(subject: str, token: str) -> str:
    with SessionLocal() as session:
        device = session.scalar(select(DesktopDevice.id).where(
            DesktopDevice.client_id == subject, DesktopDevice.token_hash == _digest(token),
        ))
        if not device:
            raise Error("desktop_wrong_device", "无法核对本机身份，请在原 Mac 登录原账号。", 403)
        return device


def proposal(device: str, thread: str, delegation: str, step: str, summary: str) -> None:
    # The graph owns this thread's TurnLock. Its interrupt id ties every future
    # decision to precisely this version of the model's instructions.
    with SessionLocal.begin() as session:
        session.add(Delegation(
            id=delegation, device_id=device, thread_id=thread, step_id=step, summary=summary, status=PROPOSED,
        ))


def _item(row: Delegation, *, native: bool = True) -> dict:
    data = {
        "conversationId": row.thread_id.split(":", 1)[1], "delegationId": row.id, "status": row.status,
        "updatedAt": row.updated_at.isoformat(),
    }
    if native:
        data.update(summary=row.summary, stepId=row.step_id)
    if row.status == RECEIVED:
        data.update(outcome=row.outcome, result=row.result)
    return data


def items(subject: str, device: str | None = None) -> dict:
    """A browser sees only registered handoffs and their receipts. Never expose launch data to it."""
    with SessionLocal() as session:
        account = account_id(session, subject)
        query = select(Delegation).join(DesktopDevice).where(DesktopDevice.client_id == subject)
        if device is not None:
            query = query.where(Delegation.device_id == device, Delegation.status != DECLINED)
        else:
            query = query.where(Delegation.status.in_((WAITING, RECEIVED)))
        rows = session.scalars(query.order_by(Delegation.updated_at.desc(), Delegation.id))
        return {"accountId": account, "items": [_item(row, native=device is not None) for row in rows]}


def _locked(session: Session, device: str, thread: str, delegation: str) -> Delegation:
    row = session.scalar(select(Delegation).where(
        Delegation.id == delegation, Delegation.thread_id == thread, Delegation.device_id == device,
    ).with_for_update())
    if row is None:
        raise Error("desktop_not_found", "原 Mac 上找不到这项委派。", 404)
    return row


def start(device: str, thread: str, delegation: str, current: bool) -> dict:
    with SessionLocal.begin() as session:
        row = _locked(session, device, thread, delegation)
        if row.status in (WAITING, RECEIVED):
            return {**_item(row), "started": False}
        if row.status != PROPOSED or not current:
            raise outdated()
        row.status = WAITING
        session.flush()
        return {**_item(row), "started": True}


def finish(
    device: str, thread: str, delegation: str, current: bool,
    outcome: str | None = None, result: str | None = None,
) -> dict:
    """An immutable result and its status share a commit. Only a proposal may be declined."""
    with SessionLocal.begin() as session:
        row = _locked(session, device, thread, delegation)
        target = RECEIVED if outcome else DECLINED
        if row.status == target and (row.outcome, row.result) == (outcome, result):
            return _item(row)
        if row.status != (WAITING if outcome else PROPOSED) or not current:
            raise outdated()
        row.status, row.outcome, row.result = target, outcome, result
        session.flush()
        return _item(row)


def before_message(thread: str, interrupt_id: str | None, device: str | None) -> dict | None:
    """Only a new turn from the original Mac supersedes its live proposal."""
    with SessionLocal.begin() as session:
        active = session.scalar(select(Delegation).where(
            Delegation.thread_id == thread, Delegation.status.in_((PROPOSED, WAITING)),
        ).with_for_update())
        if active:
            if active.status == WAITING:
                raise pending()
            if active.id == interrupt_id and active.device_id != device:
                raise Error("desktop_decision_pending", "请在原 Mac 处理待启动的任务，或新建对话。")
            # A previous client may have advanced the checkpoint and left a
            # stale proposal. It may neither start nor occupy the next card's slot.
            active.status = DECLINED
            session.flush()
            if active.id == interrupt_id:
                return _item(active)
        if not interrupt_id:
            return None
        row = session.scalar(select(Delegation).where(
            Delegation.thread_id == thread, Delegation.id == interrupt_id,
        ).with_for_update())
        if not row:
            # An interrupted stream may have stopped before emitting a card. No
            # corresponding row means it can never authorize a start.
            return None
        return _item(row)


def delete_for_threads(session: Session, threads: list[str]) -> None:
    """Lock all affected rows before deciding, so a failed bulk delete removes nothing."""
    rows = session.scalars(select(Delegation).where(Delegation.thread_id.in_(threads))
                           .order_by(Delegation.id).with_for_update()).all()
    if any(row.status == WAITING for row in rows):
        raise pending()
    if rows:
        session.execute(delete(Delegation).where(Delegation.id.in_([row.id for row in rows])))


def claim_question(
    device: str, thread: str, delegation: str, message: str, question: str,
) -> tuple[str | None, str, list[tuple[str, str]]]:
    """Reserve one inference before leaving the database. An interrupted request stays consumed."""
    with SessionLocal.begin() as session:
        row = _locked(session, device, thread, delegation)
        if row.status != WAITING:
            raise outdated()
        seen = session.get(DesktopQuestion, (delegation, message))
        if seen is not None:
            if seen.question != question:
                raise Error("desktop_message_changed", "同一消息编号不能更改问题。")
            if seen.answer is None:
                raise Error("desktop_answer_unknown", "这条提问已发出，回答暂未核实。请先询问用户。")
            return seen.answer, row.step_id, []
        previous = session.scalars(select(DesktopQuestion).where(
            DesktopQuestion.delegation_id == delegation, DesktopQuestion.answer.is_not(None),
        ).order_by(DesktopQuestion.created_at.desc()).limit(6)).all()
        session.add(DesktopQuestion(delegation_id=delegation, message_id=message, question=question))
        return None, row.step_id, [(item.question, item.answer) for item in reversed(previous)]


def save_answer(device: str, thread: str, delegation: str, message: str, answer: str) -> None:
    with SessionLocal.begin() as session:
        row = _locked(session, device, thread, delegation)
        seen = session.get(DesktopQuestion, (delegation, message))
        if row.status != WAITING or not seen or seen.answer is not None:
            raise outdated()
        seen.answer = answer
