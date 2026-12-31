"""The advisor endpoints. Replies stream as server-sent events, one JSON object per event.

Event types: ``step`` (one thing the agent does, see below), ``intent`` (the router's decision),
``citations`` (the evidence the gate let through, or for a question answered from the official pages,
the passages its checked sentences cite), ``tool`` (a tool the agent called), ``token`` (a piece of the
reply), ``confirm`` (a change to the portfolio or to an application waiting for the applicant, with
the ``id`` a confirm sends back), ``error``, ``stopped`` (the turn ended because the applicant stopped it) and a final ``done``.
A turn that runs on the applicant's own model key (`app.agent.model_key`) starts with a ``model`` event
naming the provider; a turn on the owner's key has none.

A ``step`` event describes the turn as the interface draws it, a line of stops:

- it opens a step with ``status: "running"``, an ``id`` that stays the same for the step's life, a
  ``kind`` (``intent``, ``retrieval`` or ``tool``), the ``name`` of the node or tool, a ``title`` in
  the applicant's words when one is known, and ``args``, the call's arguments as labelled values;
- it closes the step with the same ``id`` and a ``status`` of ``done``, ``empty`` (it ran and found
  nothing), ``failed``, ``waiting`` (it asked the applicant to confirm), ``declined`` or ``stopped``,
  with ``ms`` (how long it took) and ``result``, one line. ``write: true`` marks a step that wrote.

A change the applicant confirms is written in a step of its own, ``<call id>:write``, so the
transcript shows the proposal, the answer and the write. `app.agent.steps` decides the wording, and
what an event may carry: a tool's reply is never copied into one.
"""

import asyncio
import json
import logging
import re
import time
import uuid
from collections.abc import AsyncIterator, Awaitable, Callable, Iterator
from dataclasses import dataclass, field
from typing import Annotated, Literal

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from fastapi.responses import StreamingResponse
from langchain_core.messages import AIMessage, AIMessageChunk, HumanMessage, ToolMessage
from langgraph.types import Command
from pydantic import BaseModel, Field, SecretStr, StrictBool

from app import limits
from app.agent import desktop as desktop_tool
from app.agent import halt, model_key, native_model, stated, steps
from app.agent.application_tools import material_names
from app.agent.checkpoint import TurnLock, thread_id
from app.agent.graph import graph
from app.agent.llm import ACCOUNT, UNAVAILABLE, model_configured, outage
from app.agent.tools import wrote
from app.config import settings
from app.db import SessionLocal
from app.deps import set_client_cookie, subject_cookie_header
from app.models.program import Program, ProgramDeadline
from app.net import client_ip
from app.routers.advisor_access import AdvisorRoute, advisor_subject, for_turn
from app.services import application_records, desktop
from app.telemetry import alerts, request_id, runs, tracing

router = APIRouter(prefix="/api/advisor", tags=["advisor"], route_class=AdvisorRoute)
logger = logging.getLogger(__name__)

_CONVERSATION_ID = re.compile(r"^[A-Za-z0-9_-]{1,40}$")


class ChatIn(BaseModel):
    desktop_token: SecretStr | None = Field(default=None, alias="desktopToken", max_length=128)
    desktop_model: Literal["codex"] | None = Field(default=None, alias="desktopModel")
    conversation_id: str = Field(alias="conversationId")
    message: str = Field(min_length=1, max_length=2000)


class StopIn(BaseModel):
    conversation_id: str = Field(alias="conversationId")


class ConfirmIn(BaseModel):
    desktop_token: SecretStr | None = Field(default=None, alias="desktopToken", max_length=128)
    desktop_model: Literal["codex"] | None = Field(default=None, alias="desktopModel")
    conversation_id: str = Field(alias="conversationId")
    approved: StrictBool
    # The `id` of the `confirm` event being answered. When given, the answer applies to that change
    # only: a repeated click that arrives after the turn has moved on to a new change is not taken as
    # an answer to the new one. Optional, so a page loaded before this field existed still works.
    interrupt_id: str | None = Field(default=None, alias="interruptId", max_length=64)


def _own_key(request: Request, response: Response) -> model_key.ApplicantKey | None:
    """The model key this request brought in its headers, or None: the turn then runs on the owner's.

    Read from the headers by hand, not declared as a parameter: FastAPI repeats a parameter that fails
    validation in its 422 body. A header that cannot be used is a 400 with a fixed message.
    """
    try:
        return model_key.from_headers(request.headers)
    except model_key.Refused as refused:
        raise HTTPException(
            400, {"code": refused.code, "message": refused.message}, headers=subject_cookie_header(response)
        ) from None


async def _admit(
    request: Request, response: Response, subject: str, *, windows: bool, quotas: bool = True
) -> limits.Ticket:
    """Refuse with 429 over a limit, 503 when the limit store is down (openspec advisor-limits).

    `quotas=False` for a turn on the applicant's own key: the owner's daily token caps do not apply
    to it, the rate windows do.

    Called from the endpoint bodies, after FastAPI has validated the request: a dependency would run
    before validation and take a window slot and a reservation for a request that is then a 422.
    """
    try:
        outcome = await limits.check(subject, client_ip(request), windows=windows, quotas=quotas)
    except limits.LimitsUnavailable:
        logger.exception("advisor limits unavailable; refusing the turn")
        raise HTTPException(
            503,
            {"code": "limits_unavailable", "message": limits.UNAVAILABLE},
            headers=subject_cookie_header(response),
        ) from None
    if isinstance(outcome, limits.Refusal):
        headers = {"Retry-After": str(outcome.retry_after), **(subject_cookie_header(response) or {})}
        raise HTTPException(429, outcome.detail(), headers=headers)
    return outcome


def _config(
    client_id: str, conversation_id: str, ticket: limits.Ticket | None = None, run: runs.Run | None = None
) -> dict:
    if not _CONVERSATION_ID.match(conversation_id):
        raise HTTPException(422, "conversationId must be 1-40 letters, digits, '-' or '_'")
    # The thread is scoped by the cookie's client id, so one applicant cannot resume another's thread
    # by guessing a conversation id; tools read the same client id from here.
    config: dict = {"configurable": {"thread_id": thread_id(client_id, conversation_id), "client_id": client_id}}
    callbacks: list = []
    if ticket is not None:
        # Every model call in the turn is charged to the ticket's subject, IP and the site.
        callbacks.append(limits.UsageRecorder(ticket.subject, ticket.ip))
    if run is not None:
        # ... and counted into the turn's run record (openspec observability D1).
        callbacks.append(runs.RunUsage(run))
        if not run.own_key and run.kind != "subscription":
            # Traced in Langfuse when keys are set; never on an applicant's own key (D2).
            traced, metadata = tracing.handler(config["configurable"]["thread_id"], run.kind)
            if traced is not None:
                callbacks.append(traced)
                config["metadata"] = metadata
    if callbacks:
        config["callbacks"] = callbacks
    return config


async def _on_own_key(
    key: model_key.ApplicantKey, events: AsyncIterator[str], device: str | None = None,
) -> AsyncIterator[str]:
    """Run a turn on the applicant's key. The key is held in a context variable while the turn's
    events are produced, and is in neither the graph's input nor its config, both of which are saved
    with the checkpoint. The first event tells the page whose key the turn runs on."""
    with model_key.in_use(key), desktop_tool.for_device(device):
        yield _event({"type": "model", "ownKey": True, "provider": key.provider.id, "label": key.provider.label})
        async for event in events:
            yield event


async def _on_subscription(turn: native_model.Turn, events: AsyncIterator[str]) -> AsyncIterator[str]:
    with native_model.using(turn):
        yield _event({"type": "model", "ownKey": False, "subscription": True,
                      "provider": "codex", "label": "ChatGPT 订阅 · Codex"})
        async for event in events:
            yield event


# Turns that are still running, so a turn whose client went away is not garbage-collected mid-run.
_turns: set[asyncio.Task] = set()


def _background(work) -> None:
    """Run `work` without waiting for it, holding the task until it ends."""
    task = asyncio.ensure_future(work)
    _turns.add(task)
    task.add_done_callback(_turns.discard)


def _detached(
    events: AsyncIterator[str],
    ticket: limits.Ticket,
    after: Callable[[], Awaitable[None]] | None = None,
    record: runs.Run | None = None,
    subscription: tuple[str, str] | None = None,
) -> AsyncIterator[str]:
    """Start the turn now, in its own task, and return a generator that relays its events.

    The response generator is cancelled when the client disconnects; if the model calls ran inside it,
    a client that hung up before the last chunk (which carries the usage) would never be charged. In a
    task of its own the turn finishes, its usage is recorded, and the reservation is given back
    whatever the client does. The task starts here rather than on the first read, because a client
    that disconnects before the response starts streaming means the generator is never read at all,
    and its reservation would then stay on today's counters. A dropped client's events are not read.
    ``after`` runs once the turn has ended and been settled, whatever happened (pruning the thread,
    releasing a confirm's lock). ``record`` reads every event of the turn and is written once it has
    ended, before ``after``.
    """
    queue: asyncio.Queue[str | None] = asyncio.Queue()

    async def run() -> None:
        turn = None
        try:
            stream = events
            if subscription:
                # Private transport frames bypass all event recorders. The prompt
                # is not graph input, a checkpoint, a log or a Web-visible event.
                turn = native_model.Turn(*subscription, lambda packet: queue.put_nowait(_event(packet)))
                stream = _on_subscription(turn, events)
            async for event in stream:
                if record is not None:
                    record.see(event)
                queue.put_nowait(event)
        finally:
            try:
                await limits.settle(ticket)
            finally:
                try:
                    if record is not None:
                        if turn is not None:
                            record.model_calls = turn.answered
                        await runs.save(record)
                    if after is not None:
                        await after()
                finally:
                    queue.put_nowait(None)

    task = asyncio.create_task(run())
    _turns.add(task)
    task.add_done_callback(_turns.discard)

    async def relay() -> AsyncIterator[str]:
        try:
            while (event := await queue.get()) is not None:
                yield event
        finally:
            if subscription and not task.done():
                # No other device may take over this private model connection.
                halt.request(subscription[1])
                native_model.stop(subscription[1])

    return relay()


# The two errors a turn can end on (the `code` of the `error` event). The model's provider not answering
# is told apart from a fault of ours: the first passes, the second needs a fix.
FAILED = "顾问暂时出错了，请稍后再试。"
# Added when a tool had already written in the turn (a confirmed portfolio change, a profile update):
# what it wrote stands, and the applicant should not do it again.
SAVED_BEFORE_OUTAGE = "这一轮里已经执行的操作已保存。"


def _event(payload: dict) -> str:
    return f"data: {json.dumps(payload, ensure_ascii=False)}\n\n"


def _named(client_id: str, args: dict) -> dict[str, str]:
    """The words for the ids in a tool call's arguments, by argument name: the model names a program, an
    application or a collected deadline by its id, and the applicant reads what it is.

    An application is looked up as the signed-in applicant's own, so an id that is somebody else's
    resolves to nothing and is shown as the model wrote it. Never raises.
    """
    named: dict[str, str] = {}
    try:
        with SessionLocal() as session:
            if args.get("program_id"):
                program = session.get(Program, str(args["program_id"]))
                if program:
                    named["program_id"] = f"{program.university.name} {program.name}"
            if args.get("application_id"):
                try:
                    record = application_records.read_record(session, client_id, str(args["application_id"]))
                    named["application_id"] = f"{record['school']} {record['name']}"
                    # The line a material tick names, in the words the record lists it under.
                    wanted = str(args.get("material") or "")
                    for item, name in zip(record["materials"], material_names(record)):
                        if item["key"] == wanted:
                            named["material"] = name
                    for item in record["customMaterials"]:
                        if item["id"] == wanted:
                            named["material"] = item["label"]
                except application_records.RecordNotFound:
                    pass
            if args.get("catalog_deadline_id"):
                row = session.get(ProgramDeadline, str(args["catalog_deadline_id"]))
                if row:
                    named["catalog_deadline_id"] = " · ".join(filter(None, [row.label, row.deadline.isoformat()]))
    except Exception:  # noqa: BLE001 - a step shows the id rather than break the turn
        logger.warning("could not name the ids of a step", exc_info=True)
    return named


@dataclass
class Resumed:
    """What a confirm resumes: the tool calls the paused step left unanswered, and the answer."""

    approved: bool
    # The unanswered calls of the paused step, as the model made them.
    calls: list[dict] = field(default_factory=list)
    # The call that asked the question, when it can be told apart.
    asked: str | None = None


def _paused_calls(snapshot, interrupt_id: str | None) -> tuple[list[dict], str | None]:
    """The tool calls a paused turn is waiting on, and the id of the one that asked the question."""
    messages = (getattr(snapshot, "values", None) or {}).get("messages", [])
    answered = {m.tool_call_id for m in messages if isinstance(m, ToolMessage)}
    last = next((m for m in reversed(messages) if isinstance(m, AIMessage)), None)
    calls = [c for c in (last.tool_calls if last else []) if c["id"] not in answered]
    questions = _questions(snapshot, interrupt_id)
    return calls, _asking_call(calls, questions[0] if questions else {})


def _resume_value(snapshot, interrupt_id: str | None, approved: bool):
    """The applicant's answer as the paused tool receives it: yes or no, with the changes the question
    listed and the base it was drawn from (the version of the record the card showed), so the tool can
    refuse to write anything else, or onto anything newer. Both are read from the paused turn on the
    server, never from the request. A question without a list (a turn paused before the list existed)
    gets the bare answer."""
    questions = _questions(snapshot, interrupt_id)
    question = questions[0] if questions and isinstance(questions[0], dict) else {}
    if question.get("changes") is None:
        return approved
    answer = {"approved": approved, "changes": question["changes"]}
    if question.get("base") is not None:
        answer["base"] = question["base"]
    return answer


def _questions(snapshot, interrupt_id: str | None) -> list:
    """What the pending interrupts asked (the one named, or all of them)."""
    return [getattr(i, "value", None) for i in snapshot.interrupts
            if interrupt_id is None or getattr(i, "id", None) == interrupt_id]


def _asking_call(calls: list[dict], question) -> str | None:
    """Which of `calls` raised this confirm question: the one whose tool the question names, or the
    only call there is."""
    tool = question.get("tool") if isinstance(question, dict) else None
    named = [c["id"] for c in calls if c["name"] == tool]
    if named:
        return named[0]
    return calls[0]["id"] if len(calls) == 1 else None


class _Steps:
    """The steps of one stream: which are open, when each started, and their events."""

    def __init__(self) -> None:
        self._open: dict[str, tuple[float, str, str]] = {}  # id -> (started, kind, name)
        self.turn = uuid.uuid4().hex[:8]
        self.wrote_something = False
        self.paused = False

    def own(self, part: str) -> str:
        """An id for a step that is not a tool call; unique in the conversation."""
        return f"{self.turn}-{part}"

    def start(self, step_id: str, kind: str, name: str, *, title: str | None = None, **fields) -> str:
        self._open[step_id] = (time.monotonic(), kind, name)
        payload = {"type": "step", "id": step_id, "status": steps.RUNNING, "kind": kind, "name": name,
                   "title": title or steps.title(name), **fields}
        return _event({k: v for k, v in payload.items() if v not in (None, [], False)})

    def resume(self, step_id: str, kind: str, name: str) -> str:
        """A step an earlier stream left waiting runs again; the interface already knows what it is."""
        self._open[step_id] = (time.monotonic(), kind, name)
        return _event({"type": "step", "id": step_id, "status": steps.RUNNING})

    def finish(self, step_id: str, status: str, result: str | None = None, **fields) -> str:
        opened = self._open.pop(step_id, None)
        payload: dict = {"type": "step", "id": step_id, "status": status}
        if opened is not None:
            payload["ms"] = round((time.monotonic() - opened[0]) * 1000)
        if result:
            payload["result"] = result
        payload.update({k: v for k, v in fields.items() if v not in (None, [], False)})
        return _event(payload)

    def end(self, step_id: str, outcome: steps.Outcome) -> str:
        return self.finish(step_id, outcome.status, **outcome.fields())

    def name_of(self, step_id: str) -> str | None:
        opened = self._open.get(step_id)
        return opened[2] if opened else None

    def open_tools(self) -> list[tuple[str, str]]:
        return [(step_id, name) for step_id, (_, kind, name) in self._open.items() if kind == steps.TOOL]

    def close_all(self, status: str, result: str) -> list[str]:
        return [self.finish(step_id, status, result) for step_id in list(self._open)]

    def begin(self, resumed: Resumed | None) -> Iterator[str]:
        if resumed is None:
            yield self.start(self.own("intent"), steps.INTENT, "classify_intent")
        else:
            # The paused step runs again from its top (`interrupt` re-enters the tool), so every call
            # it left unanswered is answered in this stream.
            for call in resumed.calls:
                if call["id"] != resumed.asked:
                    yield self.resume(call["id"], steps.TOOL, call["name"])
                elif resumed.approved:
                    yield self.start(f"{call['id']}:write", steps.TOOL, call["name"], title=steps.WRITE_TITLE, write=True)

    def confirmations(self, update) -> Iterator[str]:
        self.paused = True
        waiting = [{"id": i, "name": n} for i, n in self.open_tools()]
        for item in update:
            question = item.value if isinstance(item.value, dict) else {"summary": str(item.value)}
            asked = _asking_call(waiting, question)
            if asked:
                yield self.finish(asked, steps.WAITING, steps.WAITING_FOR_ANSWER)
            # `type` last: the interrupt payload carries its own `type`, which must not
            # replace the event type the client switches on. `base` stays on the server:
            # the answer reads it back from the paused turn (`_resume_value`).
            tied = {"stepId": asked} if asked else {}
            shown = {k: v for k, v in question.items() if k != "base"}
            yield _event({**shown, "kind": question.get("type"), "id": item.id, **tied, "type": "confirm"})
        # A call made beside the one that asked has not answered either: the step is
        # run again, whole, once the applicant has.
        for step_id, _ in self.open_tools():
            yield self.finish(step_id, steps.WAITING)

    def tool_results(self, update, resumed: Resumed | None) -> Iterator[str]:
        for message in (update or {}).get("messages", []):
            if not isinstance(message, ToolMessage):
                continue
            self.wrote_something = self.wrote_something or wrote(message)
            call_id = message.tool_call_id
            name = message.name or self.name_of(call_id) or self.name_of(f"{call_id}:write") or ""
            outcome = steps.call_result(name, message)
            if resumed is not None and call_id == resumed.asked:
                if resumed.approved:
                    yield self.finish(call_id, steps.DONE, steps.CONFIRMED)
                    yield self.end(f"{call_id}:write", outcome)
                else:
                    yield self.finish(call_id, outcome.status, outcome.result)
            else:
                yield self.end(call_id, outcome)

    def evidence(self, node: str, update: dict) -> Iterator[str]:
        retrieval, check = self.own("retrieval"), self.own("check")
        if node == "classify_intent":
            route = (update.get("trace") or {}).get("route")
            yield self.finish(self.own("intent"), steps.DONE, steps.intent_result(update["intent"], route))
            yield _event({"type": "intent", "intent": update["intent"], "confidence": update["intent_confidence"]})
            if route in ("requirements", "passages"):
                yield self.start(retrieval, steps.RETRIEVAL, f"retrieve_{route}")
        elif node == "retrieve_requirements":
            yield self.end(retrieval, steps.requirements_result(update))
            yield _citations(bool(update.get("evidence_strong")), update.get("citations", []))
        elif node == "retrieve_passages":
            yield self.end(retrieval, steps.passages_result(update))
            if update.get("evidence_strong"):
                yield self.start(check, steps.RETRIEVAL, "answer_passages")
            else:
                yield _citations(False, [])
        elif node == "answer_passages":
            yield self.end(check, steps.check_result(update))
            # Only publish the answer after every quotation has been checked.
            citations = update.get("citations", [])
            yield _citations(bool(citations), citations)
            yield _event({"type": "token", "text": update["messages"][0].content})
        elif node == "refuse":
            yield _event({"type": "token", "text": update["messages"][0].content})

    async def updates(self, data: dict, config: dict, resumed: Resumed | None) -> AsyncIterator[str]:
        """Preserve node order, including tools started beside an interrupted call."""
        for node, update in data.items():
            if node == "main_agent":
                msg = update["messages"][-1]
                if native_model.current() and isinstance(msg, AIMessage) and msg.content:
                    # A headless decision is delivered whole, not streamed chunks.
                    yield _event({"type": "token", "text": msg.content})
                if isinstance(msg, AIMessage) and msg.tool_calls:
                    for call in msg.tool_calls:
                        args = call.get("args") or {}
                        # The model names things by their ids; the applicant reads what they are.
                        named = await asyncio.to_thread(_named, config["configurable"]["client_id"], args) if args else {}
                        yield self.start(
                            call["id"], steps.TOOL, call["name"],
                            args=steps.call_args(call["name"], args, named=named),
                            write=call["name"] in steps.WRITES_DIRECTLY,
                        )
                        yield _event({"type": "tool", "name": call["name"]})
                continue
            if node == "__interrupt__":
                for item in update:
                    question = item.value
                    if isinstance(question, dict) and question.get("type") == "desktop":
                        device = desktop_tool.active_device()
                        step = next((i for i, name in self.open_tools() if name == question["tool"]), None)
                        if not device or not step:
                            raise RuntimeError("Missing desktop capability or tool id")
                        await asyncio.to_thread(
                            desktop.proposal, device, config["configurable"]["thread_id"], item.id,
                            step, question["summary"],
                        )
                events = self.confirmations(update)
            elif node == "tools":
                events = self.tool_results(update, resumed)
            else:
                events = self.evidence(node, update)
            for event in events:
                yield event


def _citations(passed: bool, citations: list) -> str:
    return _event({"type": "citations", "gate": "pass" if passed else "refuse", "citations": citations})


def _visible_token(chunk, meta: dict) -> bool:
    return (meta.get("langgraph_node") == "main_agent" and isinstance(chunk, AIMessageChunk)
            and isinstance(chunk.content, str) and bool(chunk.content))


def _stream_failure(error: Exception, wrote_something: bool) -> str:
    if native_model.current():
        logger.warning("subscription turn ended without a valid answer: %s", type(error).__name__)
        return _event({"type": "error", "code": "desktop_model_failed",
                       "message": "未收到有效的订阅答复。请检查本机 Codex 登录、额度和网络。"})
    own = model_key.current()
    if own is not None:
        # On the applicant's key the fault is told apart from ours, and the log gets the kind of
        # error only: a provider's error body may repeat the key it was sent.
        failed = model_key.failure(error, own.provider)
        saved = SAVED_BEFORE_OUTAGE if wrote_something else ""
        if failed is not None:
            logger.warning("advisor turn on an applicant's key failed: %s (%s)", failed.code, model_key.kinds(error))
            return _event({"type": "error", "code": failed.code, "message": failed.message + saved})
        else:
            logger.error("advisor stream failed on an applicant's key: %s\n%s",
                         model_key.kinds(error), model_key.frames(error))
            return _event({"type": "error", "code": "advisor_failed", "message": FAILED})
    elif kind := outage(error):
        # Expected while the provider is down (an account out of money answers every call with 402):
        # one line, no traceback per turn.
        logger.warning("advisor model unavailable: %s: %s", type(error).__name__, str(error)[:300])
        if kind == ACCOUNT:
            # The site's account refused for money: every turn fails until someone tops it up.
            # Not awaited: the applicant's error event must not wait for the alert's mail.
            _background(asyncio.to_thread(
                alerts.alert, "model_account",
                f"顾问的模型账户拒绝了请求（{type(error).__name__}），充值前每一轮都会失败。",
            ))
        message = UNAVAILABLE + (SAVED_BEFORE_OUTAGE if wrote_something else "")
        return _event({"type": "error", "code": "model_unavailable", "message": message})
    else:
        logger.exception("advisor stream failed")
        return _event({"type": "error", "code": "advisor_failed", "message": FAILED})


async def _stream(graph_input, config: dict, resumed: Resumed | None = None) -> AsyncIterator[str]:
    if not model_configured() and model_key.current() is None and not native_model.current():
        yield _event({"type": "error", "code": "not_configured", "message": "顾问模型尚未配置（缺少 CHAT_API_KEY）。"})
        yield _event({"type": "done"})
        return
    thread = config["configurable"]["thread_id"]
    run = _Steps()
    try:
        for event in run.begin(resumed):
            yield event
        # `durability="sync"`: each step's checkpoint is saved before the next step starts, so a process
        # that dies after a confirmed write leaves the thread past that write (openspec
        # advisor-persistence D4).
        async for mode, data in graph.astream(
            graph_input, config, stream_mode=["messages", "updates"], durability="sync"
        ):
            if mode == "messages":
                chunk, meta = data
                if _visible_token(chunk, meta):
                    yield _event({"type": "token", "text": chunk.content})
            else:
                async for event in run.updates(data, config, resumed):
                    yield event
    except Exception as error:  # noqa: BLE001 - the stream must close with an error event, not hang
        if native_model.current() and halt.requested(thread):
            for event in run.close_all(steps.STOPPED, steps.HALTED):
                yield event
            yield _event({"type": "stopped", "wrote": False})
        else:
            for event in run.close_all(steps.FAILED, steps.INTERRUPTED):
                yield event
            yield _stream_failure(error, run.wrote_something)
    else:
        if halt.requested(thread):
            # Asked to stop: the graph ended at its next edge. A tool the model had asked for was not run.
            for event in run.close_all(steps.STOPPED, steps.HALTED):
                yield event
            yield _event({"type": "stopped", "wrote": run.wrote_something})
        elif not run.paused:
            # Only the step cap leaves a call open at a normal end (`graph.should_continue`).
            for event in run.close_all(steps.STOPPED, steps.OUT_OF_STEPS):
                yield event
    yield _event({"type": "done"})


def _sse(body: AsyncIterator[str], client_id: str) -> StreamingResponse:
    response = StreamingResponse(
        body, media_type="text/event-stream", headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"}
    )
    # Without this the stream carries no cookie, every message becomes a new subject, and the thread
    # that holds the conversation (and any paused portfolio change) is never found again. In login
    # mode the subject comes from the session cookie, and no anonymous cookie is minted.
    if not settings.auth_enabled:
        set_client_cookie(response, client_id)
    return response


async def _nothing_to_confirm() -> AsyncIterator[str]:
    yield _event({"type": "error", "code": "nothing_pending", "message": "没有待确认的操作，可能已经处理过或已过期。"})
    yield _event({"type": "done"})


async def _already_confirming() -> AsyncIterator[str]:
    yield _event({"type": "error", "code": "confirm_in_progress", "message": "这个操作正在处理，请稍候。"})
    yield _event({"type": "done"})


def _pending(snapshot, interrupt_id: str | None) -> bool:
    """A change is waiting, and it is the one being answered when the answer names it."""
    if not snapshot.interrupts or desktop_tool.pending_id(snapshot) is not None:
        return False
    if interrupt_id is not None:
        return any(i.id == interrupt_id for i in snapshot.interrupts)
    # Old clients sent an unnamed answer. That remains valid for legacy cards,
    # never for a native turn that can have both application and desktop cards.
    messages = (getattr(snapshot, "values", None) or {}).get("messages", [])
    last = next((m for m in reversed(messages) if isinstance(m, HumanMessage)), None)
    return last is None or not last.additional_kwargs.get("requires_confirmation_id")


def _tidy(config: dict) -> Callable[[], Awaitable[None]]:
    """After a turn: keep only the thread's latest checkpoint (D6). Best effort; a failure is logged."""
    thread = config["configurable"]["thread_id"]

    async def prune() -> None:
        try:
            await graph.checkpointer.aprune([thread], strategy="keep_latest")
        except Exception:  # noqa: BLE001 - a thread left unpruned costs space, not correctness
            logger.warning("could not prune advisor thread", exc_info=True)

    return prune


class _TurnEnd(asyncio.Event):
    """The original device is private to the running process and is not checkpointed."""

    def __init__(self, device: str | None):
        super().__init__()
        self.device = device


# Turns running in this process, by thread, each with the event that is set when it has ended. One
# thread runs one turn at a time: a second turn would start from a checkpoint the first is about to
# replace, and one of the two replies would be lost from the conversation.
_running: dict[str, _TurnEnd] = {}
# How long a new message waits for the turn before it to stop. The call in flight is not cancelled
# (`app.agent.halt`), so this is bounded by one model call.
TAKE_OVER_SECONDS = 20
BUSY = "上一轮还没停下来，请过几秒再发。"


def _claim(thread: str, device: str | None) -> asyncio.Event:
    """Mark the thread as running a turn; the turn sets the returned event when it ends."""
    ended = _TurnEnd(device)
    _running[thread] = ended
    return ended


async def _take_over(thread: str, device: str | None) -> asyncio.Event | None:
    """Claim the thread for a new message: ask a turn still running on it to stop and wait for it to
    end. Returns the new turn's event, or None when the thread was not free in time."""
    deadline = time.monotonic() + TAKE_OVER_SECONDS
    # Checked again after every wait: another message may have claimed the thread first.
    while (previous := _running.get(thread)) is not None:
        if previous.device and previous.device != device:
            return None
        halt.request(thread)
        native_model.stop(thread)
        try:
            await asyncio.wait_for(previous.wait(), max(0.0, deadline - time.monotonic()))
        except TimeoutError:
            return None
    return _claim(thread, device)


def _release(thread: str, ended: asyncio.Event) -> None:
    """The turn has ended: a stop asked of it must not reach the next turn."""
    if _running.get(thread) is ended:
        del _running[thread]
        halt.clear(thread)
    ended.set()


async def _busy() -> AsyncIterator[str]:
    yield _event({"type": "error", "code": "busy", "message": BUSY})
    yield _event({"type": "done"})


@router.post("/chat")
async def chat(
    body: ChatIn, request: Request, response: Response, client_id: Annotated[str, Depends(advisor_subject)]
) -> StreamingResponse:
    config = _config(client_id, body.conversation_id)
    thread = config["configurable"]["thread_id"]
    if await request.is_disconnected():
        return _sse(_busy(), client_id)
    key = _own_key(request, response)
    subscription = body.desktop_model == "codex"
    device = await for_turn(request, client_id, body.desktop_token, key, subscription=subscription)
    if body.desktop_token:
        with model_key.in_use(key):
            if (body.desktop_token.get_secret_value() in body.message or not native_model.plain(body.message)
                    or model_key.scrub(body.message) != body.message):
                raise HTTPException(422, "请仅发送必要的文字。")
    site = key is None and not subscription
    ended = await _take_over(thread, device)
    if ended is None:
        return _sse(_busy(), client_id)
    # A message that waited here may have been stopped while it waited (the page stops listening at
    # once, and the stop it sends is for the turn that was running): it does not start.
    if await request.is_disconnected():
        _release(thread, ended)
        return _sse(_busy(), client_id)
    # Serialize an incoming turn with a local start, a final receipt and deletion.
    # No lock survives a turn while the Mac runs independently.
    lock = TurnLock(thread) if settings.auth_enabled else None
    ticket = None
    try:
        if lock and not await lock.acquire():
            _release(thread, ended)
            return _sse(_busy(), client_id)
        ticket = await _admit(request, response, client_id, windows=True, quotas=site)
        if lock:
            snapshot = await graph.aget_state(config)
            receipt = await asyncio.to_thread(desktop.before_message, thread, desktop_tool.pending_id(snapshot), device)
            if receipt:
                await desktop_tool.close_call(graph, config, receipt)
    except BaseException:
        _release(thread, ended)
        if lock:
            await lock.release()
        if ticket:
            await limits.settle(ticket)
        raise
    # A turn on the applicant's key is not charged to the owner's counters.
    record = runs.Run(kind="subscription" if subscription else "chat",
                      own_key=key is not None, request_id=request_id.current())
    config = _config(client_id, body.conversation_id, ticket if site else None, record)
    tidy = _tidy(config)

    async def after() -> None:
        try:
            await tidy()
        finally:
            try:
                if lock:
                    await lock.release()
            finally:
                _release(thread, ended)

    # The day it was sent stays with the message: a date written without a year is read from it later.
    stamp = stated.stamp()
    if device:
        stamp["requires_confirmation_id"] = True
    turn = _stream({"messages": [HumanMessage(content=body.message, additional_kwargs=stamp)], "trace": None}, config)
    if key is not None:
        turn = _on_own_key(key, turn, device)
    transport = (device, thread) if subscription and device else None
    return _sse(_detached(turn, ticket, after=after, record=record, subscription=transport), client_id)


@router.post("/stop")
async def stop(body: StopIn, client_id: Annotated[str, Depends(advisor_subject)]) -> dict:
    """Ask the turn running in this conversation to stop.

    The node that is running finishes (a model call in flight is charged as usual) and nothing else
    starts: a tool the model was about to call is not run. A turn that has already ended, or one that
    is waiting for a confirm, has nothing to stop.
    """
    thread = _config(client_id, body.conversation_id)["configurable"]["thread_id"]
    running = thread in _running
    if running:
        halt.request(thread)
        native_model.stop(thread)
    return {"stopping": running}


@router.post("/confirm")
async def confirm(
    body: ConfirmIn, request: Request, response: Response, client_id: Annotated[str, Depends(advisor_subject)]
) -> StreamingResponse:
    """Resume a turn the agent paused on a proposed change, with the applicant's answer.

    The change is written at most once however often, and from however many tabs, it is answered
    (openspec advisor-persistence D5): one confirm per thread holds the thread's lock while its turn
    runs, a confirm that finds the lock taken is told the change is being handled, and the paused state
    is read again under the lock, so a confirm that waited behind a finished one finds nothing to do.
    """
    config = _config(client_id, body.conversation_id)
    thread = config["configurable"]["thread_id"]
    if body.desktop_model is not None:
        raise HTTPException(403, "本机订阅模式不支持修改个人记录。")
    # The key for the rest of the turn comes with this request; the paused turn kept none.
    key = _own_key(request, response)
    device = await for_turn(request, client_id, body.desktop_token, key)
    if device and not body.interrupt_id:
        return _sse(_nothing_to_confirm(), client_id)
    # Resuming a thread that is not paused would start a fresh turn with no message in it.
    if not _pending(await graph.aget_state(config), body.interrupt_id):
        return _sse(_nothing_to_confirm(), client_id)
    lock = TurnLock(thread)
    if not await lock.acquire():
        return _sse(_already_confirming(), client_id)
    ended: asyncio.Event | None = None
    try:
        snapshot = await graph.aget_state(config)
        if not _pending(snapshot, body.interrupt_id):
            await lock.release()
            return _sse(_nothing_to_confirm(), client_id)
        # A message sent a moment ago may still be running on this thread; the answer is for the
        # change that is on screen, not for a turn that has moved on.
        if thread in _running:
            await lock.release()
            return _sse(_already_confirming(), client_id)
        ended = _claim(thread, device)
        # A confirm resumes a turn that already took a window slot, and runs only when a change is
        # pending, so it is held to the token caps only; refusing it on a window would strand the change
        # (D7).
        calls, asked = _paused_calls(snapshot, body.interrupt_id)
        answer = _resume_value(snapshot, body.interrupt_id, body.approved)
        ticket = await _admit(request, response, client_id, windows=False, quotas=key is None)
    except BaseException:
        if ended is not None:
            _release(thread, ended)
        await lock.release()
        raise
    record = runs.Run(kind="confirm", own_key=key is not None, request_id=request_id.current())
    config = _config(client_id, body.conversation_id, ticket if key is None else None, record)
    tidy = _tidy(config)

    async def after() -> None:
        try:
            await tidy()
        finally:
            try:
                await lock.release()
            finally:
                _release(thread, ended)

    # Named, the answer resumes exactly that change; unnamed (an older page), the only one pending.
    resume = {body.interrupt_id: answer} if body.interrupt_id else answer
    turn = _stream(Command(resume=resume), config, Resumed(approved=body.approved, calls=calls, asked=asked))
    if key is not None:
        turn = _on_own_key(key, turn, device)
    return _sse(_detached(turn, ticket, after=after, record=record), client_id)


@router.post("/key/check")
async def check_key(request: Request, response: Response, client_id: Annotated[str, Depends(advisor_subject)]) -> dict:
    """Try the applicant's key without spending anything: ask its provider for the model list.

    Takes a slot in the rate windows like a message does, so it cannot be used to hammer a provider.
    The answer says whether the provider accepted the key and, if not, what to do; it never repeats it.
    """
    key = _own_key(request, response)
    if key is None:
        raise HTTPException(
            400, {"code": "model_key_missing", "message": "没有收到密钥。"}, headers=subject_cookie_header(response)
        )
    await _admit(request, response, client_id, windows=True, quotas=False)
    failed = await model_key.check(key, timeout=min(settings.chat_timeout_seconds, 10))
    result: dict = {"ok": failed is None, "provider": key.provider.id, "label": key.provider.label}
    if failed is not None:
        logger.info("an applicant's key did not pass its check: %s", failed.code)
        result.update(code=failed.code, message=failed.message)
    return result


@router.get("/status")
def status() -> dict:
    # `tracing`: whether turns on the site's account go to Langfuse now; the privacy page says so.
    return {"configured": model_configured(), "tracing": tracing.enabled()}
