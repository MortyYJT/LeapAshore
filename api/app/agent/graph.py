"""The advisor graph.

    START -> classify_intent -+-> retrieve_requirements -> evidence gate -+-> main_agent <-> tools -> END
                              |                                          +-> refuse -> END
                              +-> retrieve_passages -> passage gate -+-> answer_passages -> END
                              |                                      +-> refuse -> END
                              +-> main_agent <-> tools -> END

The router decides the exit from the intent, requirement questions take a
deterministic retrieval path whose gate runs *before* the model writes anything, and the ReAct loop
stops on a step count rather than a token budget, because a step is one model call and is easy to
count and explain.

Every edge that chooses the next node also ends the turn when the applicant has asked it to stop
(`app.agent.halt`): the node that was running finishes, and no other starts.
"""

import asyncio

from langchain_core.messages import AIMessage, AnyMessage, HumanMessage, SystemMessage, ToolMessage
from langchain_core.runnables import RunnableConfig
from langgraph.graph import END, START, StateGraph
from langgraph.prebuilt import ToolNode

from app.agent import answer, desktop, evidence, halt, intent, memory, native_model, passages
from app.agent.checkpoint import checkpointer
from app.agent.llm import get_chat_model
from app.agent.state import AdvisorState
from app.agent.application_tools import APPLICATION_TOOLS
from app.agent.tools import TOOLS
from app.config import settings
from app.db import SessionLocal
from app.services import knowledge_gaps

SYSTEM_PROMPT = """你是鱼跃彼岸的留学申请顾问，帮中国学生规划海外硕士申请。

铁律：
1. 不编造录取要求、截止日期、均分门槛或来源。只能引用下方"已检索证据"或工具返回的内容。
2. 引用证据时在句末标注编号，例如 [1]。证据标注"待核验"的，必须明确告诉用户"该数据待核验，请以官网为准"，并给出来源链接。证据里某一项后面写了（出处 …）的，引用这一项时给这个出处链接，不要给项目页链接；标了（已截止）的截止日期要说明已经过了。
3. 没有来源的问题直接说查不到，不要猜。不提供签证、移民等法律类建议。
4. 用户提供了新的背景信息时，用 update_my_profile 记下来（可以直接执行）。
5. 规划申请、梳理材料或修改任何一条申请之前，先用 get_my_applications 读取申请者的申请（含手动添加的项目）；采集的日期和申请者的自查都不代表学校官方核验。
6. 修改选校组合（把学校库里的项目加入、移出、设首选）只能用 propose_portfolio_change。
7. 修改「我的申请」里的一条申请，用它在 get_my_applications 里的 id，每次只提议一项修改：改状态用 propose_application_status；设轮次或截止日期用 propose_application_deadline；勾选某一项材料或记材料备注用 propose_material_tick（material 只能是这条申请清单里已有的一项）；学校库没有收录的项目用 propose_manual_application 手动加入。说不清是哪一条申请、哪个日期或哪种状态时先问清楚，不要猜。
8. 轮次和截止日期只有两种来历：学校库采集到的（catalog_deadline_id），或申请者在对话里亲口说的。两种都没有，就说学校库没有采集到，请申请者在官网查到后告诉你；绝不自己给出日期。你不能替申请者把日期标成已核对，也不能删除申请，这两件事请他在「我的申请」页面做。
9. 材料要求只能来自工具返回的 materials（带官网原文和出处）或"已检索证据"里的申请材料一项。写着"未提取"或 materialsExtracted 为 false 的项目，照实说学校库还没有整理它的材料清单，请申请者看官网，不要凭印象列材料。勾选只是申请者的自查，不是审核。
10. propose_ 开头的工具自己不写入：调用后界面会出现确认卡片，申请者在卡片上点确认才写入。所以申请者要你做的修改一旦说清楚了，就直接调用对应的 propose_ 工具，不要先用文字问"确认吗"，那样申请者要确认两次。工具返回"已执行"之前，不要说已经改好。
11. 回答简洁，用中文。"""

SUBSCRIPTION_PROMPT = """你是鱼跃彼岸的留学申请顾问。根据用户当前目标，自行判断是否需要调用可用工具。
可以查询当前账号的资料或已收录项目，也可以提议桌面任务。仅在请求需要时才查询申请人资料。
资料查询不等于本人授权。本模式不可写入档案、选校或申请，不能代替用户确认。
录取要求、截止日期、学费及材料只能根据已检索证据或工具提供的原文回答，按编号引用并注明来源。
有缺口时明确告知。标注待核验的数据须说明以官网为准，个人自查不等于学校核验。
不提供签证、移民等法律建议。简洁地用中文回答。"""

EVIDENCE_HINT = "\n\n## 已检索证据（只能据此回答官方要求，逐条标注编号）\n"

# Used only when a refusal arrives without its own text; the gate words every refusal from the
# catalogue's counts (`evidence.refusal`), so no school list is written here.
FALLBACK_REFUSAL = "这个问题涉及的学校或项目还没有收录官方数据，我不能凭印象回答，以免你照着错误的要求去申请。已记录为待采集。"


def _last_user_text(state: AdvisorState) -> str:
    for m in reversed(state.get("messages", [])):
        if isinstance(m, HumanMessage):
            return m.content if isinstance(m.content, str) else ""
    return ""


def _history_text(state: AdvisorState) -> str:
    """The conversation as the intent router reads it: the middle and recent memory tiers, short
    (`memory.intent_history`)."""
    return memory.intent_history(state.get("messages", []), state.get("memory_turns", 0))


def _summary_model():
    return get_chat_model(temperature=0, max_tokens=memory.SUMMARY_MAX_TOKENS)


async def classify_intent(state: AdvisorState) -> dict:
    question = _last_user_text(state)
    # The far tier's summary is extended (when due) beside the router's call, not after it, so a turn
    # waits for at most the slower of the two. It never raises (`memory.refresh`).
    remembering = asyncio.ensure_future(memory.refresh(
        state.get("messages", []), state.get("memory_summary", ""), state.get("memory_turns", 0), _summary_model,
        failed_at=state.get("memory_failed_at", 0),
    ))
    try:
        result = await intent.classify(question, _history_text(state))
    except BaseException:
        # Stops the waiting only: a summary call already sent finishes and is charged (`memory.refresh`).
        remembering.cancel()
        raise
    remembered = await remembering
    with SessionLocal() as session:
        # A question about tuition, references or an interview that names a school is answered from the
        # official pages, whose words can be checked; the catalogue's columns do not hold these
        # (openspec snapshot-rag D6).
        topics = passages.route(session, question, result["intent"])
    route = "passages" if topics else intent.INTENT_TO_ROUTE.get(result["intent"], "agent")
    return {
        **remembered.update,
        "intent": result["intent"],
        "intent_confidence": result["confidence"],
        # Each turn starts clean: last turn's evidence must not leak into this one.
        "evidence": "",
        "citations": [],
        "passages": [],
        "page_topics": [t.key for t in topics],
        "steps": 0,
        "trace": {"intent": result["intent"], "confidence": result["confidence"], "route": route,
                  "memory_summary": remembered.outcome},
    }


def _record_gap(state: AdvisorState, config: RunnableConfig | None, reason: str, *, schools=None) -> None:
    """Record a refusal as a knowledge gap, from the gate's signals (openspec knowledge-gaps D3). Never raises."""
    if desktop.active_device():
        # An instruction for a local window can share a message with the question.
        # Do not retain the message in a separate, administrator-visible report.
        return
    signals = (state.get("trace") or {}).get("gate_signals") or {}
    topics = state.get("page_topics") or signals.get("topics") or []
    knowledge_gaps.record_safely(
        route="passages" if topics else "requirements", reason=reason, question=_last_user_text(state),
        subject=((config or {}).get("configurable") or {}).get("client_id"),
        schools=(signals.get("schools") or []) if schools is None else schools, fields=signals.get("fields") or [],
        subject_words=signals.get("subject_words") or [], topics=topics,
    )


def route_by_intent(state: AdvisorState, config: RunnableConfig | None = None) -> str:
    if halt.halted(config):
        return "halt"
    if state.get("page_topics"):
        return "passages"
    return intent.INTENT_TO_ROUTE.get(state.get("intent", ""), "agent")


def retrieve_passages(state: AdvisorState) -> dict:
    wanted = set(state.get("page_topics") or [])
    topics = [t for t in passages.detect_topics(_last_user_text(state)) if t.key in wanted]
    with SessionLocal() as session:
        if desktop.active_device():
            return passages.gate(session, _last_user_text(state), topics, ranking="fts", private=True)
        return passages.gate(session, _last_user_text(state), topics)


async def answer_passages(state: AdvisorState, config: RunnableConfig | None = None) -> dict:
    """Answer from the passages, then keep only the sentences whose quotes check out (D8, D9). The reply
    is sent whole, after the check: an unchecked sentence is never streamed."""
    found = state.get("passages") or []
    model = get_chat_model(temperature=0)
    reply = await answer.generate(_last_user_text(state), found, model=model)
    checked = answer.verify(reply.answer, [p["text"] for p in found])
    # Whether each quote backs its sentence: one more call, only when a sentence is left to show.
    support = await answer.support_check(_last_user_text(state), checked, found, model)
    if not checked.kept:
        text, citations = answer.refusal_after_check(found), []
        unread = reply.error or support.error or any("support_not_checked" in s.reasons for s in checked.sentences)
        if not unread:
            # The model answered and nothing it wrote could be backed by the pages: a gap. A reply that
            # could not be read, or a judge that gave no verdict, says nothing about the knowledge.
            _record_gap(state, config, "nothing_checkable")
    else:
        text, citations = answer.render(checked, found)
        # What each quotation is about, in the applicant's words, for the citation cards.
        topic = passages.topic_label(state.get("page_topics"))
        if topic:
            citations = [{**c, "field": topic} for c in citations]
    return {
        "messages": [AIMessage(content=text)],
        "citations": citations,
        "trace": {"citation_check": checked.summary(), "answered": bool(checked.kept),
                  **({"answer_error": reply.error} if reply.error else {}),
                  **({"support_error": support.error} if support.error else {})},
    }


def retrieve_requirements(state: AdvisorState, config: RunnableConfig | None = None) -> dict:
    with SessionLocal() as session:
        if desktop.active_device():
            update = evidence.gate(session, _last_user_text(state), ranking="fts", private=True)
        else:
            update = evidence.gate(session, _last_user_text(state))
    missing = update.get("evidence_strong") and update["trace"]["gate_signals"].get("missing_schools")
    if missing:
        # Answered for the other schools; these are left out of the answer, which is a gap of its own.
        _record_gap({**state, "trace": update["trace"], "page_topics": []}, config, "school_missing", schools=missing)
    return update


def evidence_gate(state: AdvisorState, config: RunnableConfig | None = None) -> str:
    if halt.halted(config):
        return "halt"
    return "strong" if state.get("evidence_strong") else "weak"


def refuse(state: AdvisorState, config: RunnableConfig | None = None) -> dict:
    """Say why the gate refused, and record the refusal for review (the text promises it is recorded)."""
    _record_gap(state, config, state.get("refusal") or "unknown")
    fallback = "暂时没有找到支持这项要求的官方数据。" if desktop.active_device() else FALLBACK_REFUSAL
    return {"messages": [AIMessage(content=state.get("refusal_text") or fallback)]}


# What the model is told about a tool call that never got an answer (see `with_unanswered_calls_closed`).
UNANSWERED_CALL = "未执行：用户没有回应这个操作，接着发了新消息。"


def with_unanswered_calls_closed(messages: list[AnyMessage]) -> list[AnyMessage]:
    """The history with a tool reply after every tool call that has none, for the model's eyes only.

    A turn paused on a confirm leaves the model's tool call unanswered; when the applicant writes again
    instead of answering, the new turn starts over and the call stays unanswered in the thread. An
    OpenAI-style API refuses a history like that, and with conversations kept in Postgres the thread
    would stay unusable after any restart (openspec advisor-persistence D8). The stored thread is not
    changed.
    """
    answered = {m.tool_call_id for m in messages if isinstance(m, ToolMessage)}
    out: list[AnyMessage] = []
    for m in messages:
        out.append(m)
        if isinstance(m, AIMessage):
            for call in m.tool_calls:
                if call["id"] not in answered:
                    out.append(ToolMessage(content=UNANSWERED_CALL, tool_call_id=call["id"]))
    return out


# Confirmed writes resume via /confirm. A desktop card can only be resolved by
# its Mac and never resumes an application write, but it also needs an exclusive step.
CONFIRMED_TOOLS = {"propose_portfolio_change", *(tool.name for tool in APPLICATION_TOOLS)}
INTERRUPTING_TOOLS = CONFIRMED_TOOLS | {desktop.propose_desktop_task.name}


def one_change_per_step(reply: AIMessage) -> AIMessage:
    """Give a change that asks for a confirm a step of its own, and keep one such change per step.

    Every `interrupt` in one step shares the step's id, and a step that pauses twice hands the first
    answer to whichever of its parallel tool calls asks first. One change per step gives each confirm
    card its own id and its own answer (openspec advisor-persistence D5).

    The step's other calls must not run beside it either. They run in parallel with the one that
    pauses, so a profile update made beside a proposed change is already saved while the turn waits,
    and is run a second time when the applicant answers (the paused step starts again from its top).
    So when a reply mixes the two, the other calls run first and the change is left for the next step.

    The dropped calls never reach the history, so the model sees the outcome of what did run and asks
    for the rest itself.
    """
    asking = [c for c in reply.tool_calls if c["name"] in INTERRUPTING_TOOLS]
    if not asking:
        return reply
    if len(asking) < len(reply.tool_calls):
        dropped = {c["id"] for c in asking}
    elif len(asking) > 1:
        dropped = {c["id"] for c in asking[1:]}
    else:
        return reply
    # The raw OpenAI calls would otherwise be sent back alongside the kept ones.
    extra = {k: v for k, v in reply.additional_kwargs.items() if k != "tool_calls"}
    return reply.model_copy(
        update={"tool_calls": [c for c in reply.tool_calls if c["id"] not in dropped], "additional_kwargs": extra}
    )


async def main_agent(state: AdvisorState) -> dict:
    # The model sees the conversation in three tiers (`app.agent.memory`); the stored thread is untouched.
    seen = memory.view(state["messages"], state.get("memory_summary", ""), state.get("memory_turns", 0))
    system = (SUBSCRIPTION_PROMPT if native_model.current() else SYSTEM_PROMPT) + seen.far
    if state.get("evidence"):
        system += EVIDENCE_HINT + state["evidence"]
    available = TOOLS
    if desktop.active_device():
        system += desktop.GUIDANCE
        available = [*TOOLS, desktop.propose_desktop_task]
        # A checked passage answer or a refusal has already been shown verbatim.
        # Keep its citations intact while allowing other parts of a mixed request.
        if isinstance(state["messages"][-1], AIMessage):
            system += "\n刚才的资料答复已呈现，不要重复或改写已核对的内容，只处理仍未解决的请求。"
    if native_model.current():
        available = [tool for tool in available if tool.name in native_model.ALLOWED]
    model = get_chat_model(streaming=True).bind_tools(available)
    history = with_unanswered_calls_closed(seen.history)
    reply = one_change_per_step(await model.ainvoke([SystemMessage(content=system), *history]))
    return {"messages": [reply], "steps": state.get("steps", 0) + 1}


def should_continue(state: AdvisorState, config: RunnableConfig | None = None) -> str:
    """Stop when the model calls no tool, when the step cap is reached, or when asked to stop: a tool
    the model asked for is then not run."""
    if halt.halted(config):
        return "stop"
    last = state["messages"][-1]
    if not (isinstance(last, AIMessage) and last.tool_calls):
        return "stop"
    if state.get("steps", 0) >= settings.max_agent_steps:
        return "stop"
    return "continue"


def after_tools(state: AdvisorState, config: RunnableConfig | None = None) -> str:
    """Back to the model with the tools' answers, unless the applicant has asked the turn to stop."""
    last = (state.get("messages") or [None])[-1]
    if isinstance(last, ToolMessage) and last.name == desktop.propose_desktop_task.name and last.artifact:
        return "halt"
    return "halt" if halt.halted(config) else "continue"


def after_catalogue(state: AdvisorState, config: RunnableConfig) -> str:
    """A native advisor can address the rest of the request after the evidence gate."""
    return "continue" if desktop.active_device() and not halt.halted(config) else "halt"


def build_graph(checkpointer=None):
    b = StateGraph(AdvisorState)
    b.add_node("classify_intent", classify_intent)
    b.add_node("retrieve_requirements", retrieve_requirements)
    b.add_node("refuse", refuse)
    b.add_node("retrieve_passages", retrieve_passages)
    b.add_node("answer_passages", answer_passages)
    b.add_node("main_agent", main_agent)
    b.add_node("tools", ToolNode([*TOOLS, desktop.propose_desktop_task]))

    b.add_edge(START, "classify_intent")
    b.add_conditional_edges(
        "classify_intent", route_by_intent,
        {"requirements": "retrieve_requirements", "passages": "retrieve_passages", "agent": "main_agent",
         "halt": END},
    )
    b.add_conditional_edges(
        "retrieve_passages", evidence_gate, {"strong": "answer_passages", "weak": "refuse", "halt": END}
    )
    b.add_conditional_edges("answer_passages", after_catalogue, {"continue": "main_agent", "halt": END})
    b.add_conditional_edges(
        "retrieve_requirements", evidence_gate, {"strong": "main_agent", "weak": "refuse", "halt": END}
    )
    b.add_conditional_edges("main_agent", should_continue, {"continue": "tools", "stop": END})
    b.add_conditional_edges("tools", after_tools, {"continue": "main_agent", "halt": END})
    b.add_conditional_edges("refuse", after_catalogue, {"continue": "main_agent", "halt": END})
    return b.compile(checkpointer=checkpointer)


# Conversations live in Postgres (openspec advisor-persistence): a turn paused on a confirm survives a
# restart of the API, and every process that builds this graph sees the same threads.
graph = build_graph(checkpointer=checkpointer)
