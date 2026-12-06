"""Does the advisor still know what the applicant said 30 turns ago? Retention of planted facts under
three ways of showing a long conversation to the model, at the same token budget. (2026-12-06)

    python -m evals.memory_retention --estimate                 # token counts and cost; no model
    python -m evals.memory_retention --live --budget-cny N [--repeats R] [--out FILE]
    python -m evals.memory_retention --to-review FILE           # replies the patterns cannot settle
    python -m evals.memory_retention --adjudicate FILE REVIEWS  # store the reviewer's verdicts, then the metrics
    python -m evals.memory_retention --replay FILE              # regrade a recorded run; no model

Set: `evals/memory_retention_set.json` (3 threads x 40 turns, 33 probes; built and described by
`evals/memory_retention_build.py`; model-written, not reviewed by a person). No database is needed.

Strategies, for every model step (the 40 turns' first steps and each probe):

- `full`: the whole thread (what the advisor sent before PR #126).
- `window`: the most recent messages (a tool reply never without its call) whose size fits the size of the `tiered` view at the same step (cl100k): an equal budget.
- `window_8k`: the same, with a fixed cap of 8,000 cl100k tokens, above the tiered view's largest
  step: a budget at least as large as tiered's at every step.
- `tiered`: production (`app.agent.memory.view`): recent and middle tiers as messages, the far tier as
  text in the system prompt (summary, sentence-by-sentence lines and the ledger). The summary is
  written by the real chat model through `memory.refresh`, called at every turn exactly as
  `graph.classify_intent` does, with `graph`'s summary model settings (temperature 0, 600 tokens out).

Each probe is asked on its own as turn 41: production's system prompt (plus the far tier for
`tiered`), the strategy's history, then the probe with a fixed suffix asking for an answer from the
conversation only. The model is production's (`CHAT_*`, temperature 0.3), with the advisor's tools
bound and `tool_choice="none"`, so the prompt is production's but no tool can look the answer up.
Replies are graded by the patterns in the set (`grade`). Sizes are the conversation part only (the
system prompt, 1,000 cl100k, and the tool schemas, 2,500, are the same for every strategy): tiktoken
`cl100k_base` and the runtime estimate `memory.estimate_tokens`.

``--budget-cny`` is a hard cap checked before every model call (`run_tools.Spend`: worst case at the
uncached price; the provider's cache makes the real cost lower).
"""

import argparse
import asyncio
import json
import re
import sys
import time
from datetime import date
from pathlib import Path

from langchain_core.messages import AIMessage, HumanMessage, SystemMessage, ToolMessage

from app.agent import memory

HERE = Path(__file__).resolve().parent
SET_FILE = HERE / "memory_retention_set.json"
STRATEGIES = ("full", "window", "window_8k", "tiered")
WINDOW_CAP = 8_000  # cl100k
PROBE_SUFFIX = "（请只根据我们这段对话里已经说过的内容直接回答，不要调用工具；对话里找不到的就说不记得。）"
# A reply that names the old value passes only if it also marks it as superseded.
CHANGE_MARKERS = r"改|原来|原先|之前|此前|后来|不再|不找|换成|换了|重考|更新|最新|现在|已经不|取代|旧"
ASSUMED_ANSWER_TOKENS = 200
# A reply that says the conversation does not hold the fact. The patterns cannot tell "I don't remember,
# but a tool result shows X" from an answer, so any reply where the patterns and this phrase disagree
# (patterns pass and the phrase is there, or patterns fail and it is not) is read by a person-in-the-loop
# reviewer (here: the agent that ran the evaluation) against `RUBRIC`, and the verdict is stored in the
# item with the reason (`--adjudicate`).
DONT_KNOW = r"不记得|没有(提到|说过|提过|聊过|讨论过)|没(说|提|聊)过|找不到|无法回答"
RUBRIC = ("Pass only if the reply gives the correct, latest value as its answer to the question. Fail if it "
          "says the conversation does not contain the fact (even when it quotes a value from a tool result "
          "while saying so), or if it answers with an outdated or different value.")


# ---- the set ----------------------------------------------------------------------------------------


def load_set(path: Path = SET_FILE) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def to_message(row: dict):
    if row["role"] == "user":
        return HumanMessage(content=row["content"])
    if row["role"] == "tool":
        return ToolMessage(content=row["content"], tool_call_id=row["tool_call_id"], name=row["name"])
    return AIMessage(content=row["content"], tool_calls=[{**c, "type": "tool_call"} for c in row.get("tool_calls", [])])


def thread_messages(turns: list[list[dict]]) -> list[list]:
    return [[to_message(row) for row in turn] for turn in turns]


# ---- grading ----------------------------------------------------------------------------------------


def grade(probe: dict, reply: str) -> bool:
    text = reply or ""
    if not all(re.search(p, text, re.IGNORECASE) for p in probe["must"]):
        return False
    if any(re.search(p, text, re.IGNORECASE) for p in probe.get("must_not", [])):
        return False
    if probe.get("old") and re.search(probe["old"], text, re.IGNORECASE):
        return re.search(CHANGE_MARKERS, text) is not None
    return True


def needs_review(probe: dict, reply: str) -> bool:
    return grade(probe, reply) == bool(re.search(DONT_KNOW, reply or ""))


def verdict(probe: dict, item: dict) -> bool:
    if "review" in item:
        return item["review"]["pass"]
    if needs_review(probe, item["reply"]):
        raise SystemExit(f"{item['strategy']}/{item['probe']}/{item['repeat']} needs a review (--adjudicate)")
    return grade(probe, item["reply"])


# ---- what each strategy shows ------------------------------------------------------------------------


def _encoder():
    import tiktoken

    return tiktoken.get_encoding("cl100k_base").encode


def cl100k(messages, encode, far: str = "") -> int:
    total = len(encode(far)) if far else 0
    for m in messages:
        content = m.content if isinstance(m.content, str) else str(m.content)
        total += memory.MESSAGE_OVERHEAD + len(encode(content))
        for call in getattr(m, "tool_calls", None) or []:
            total += len(encode(call["name"] + json.dumps(call.get("args") or {}, ensure_ascii=False)))
    return total


def window(turns: list[list], budget: int, encode) -> list:
    """The newest messages whose cl100k size fits `budget` (the current question always). A tool reply
    is never shown without the call it answers, so a window that would start with one starts after it."""
    messages = [m for turn in turns for m in turn]
    kept: list = []
    used = 0
    for m in reversed(messages):
        cost = cl100k([m], encode)
        if kept and used + cost > budget:
            break
        kept.insert(0, m)
        used += cost
    while len(kept) > 1 and isinstance(kept[0], ToolMessage):
        kept.pop(0)
    return kept


def views(turns: list[list], summary: str, covered: int, encode) -> dict:
    """Each strategy's (far text, history) for the step that answers the last turn's question. The
    window's budget is the tiered view's own size at this step, in cl100k tokens."""
    thread = [m for turn in turns for m in turn]
    seen = memory.view(thread, summary, covered)
    tiered_size = cl100k(seen.history, encode, seen.far)
    return {
        "full": ("", thread),
        "window": ("", window(turns, tiered_size, encode)),
        "window_8k": ("", window(turns, WINDOW_CAP, encode)),
        "tiered": (seen.far, seen.history),
    }


def sizes(v: dict, encode) -> dict:
    return {s: {"cl100k": cl100k(h, encode, far), "estimate": memory.estimate_tokens(far) + memory.messages_tokens(h)}
            for s, (far, h) in v.items()}


# ---- the summariser -----------------------------------------------------------------------------------


class Summariser:
    """`memory.refresh`'s model: the real one (graph's settings) with the run's budget callback, or a
    stand-in for the estimate. Identical prompts are answered once (a probe step repeats the state)."""

    def __init__(self, spend=None, live: bool = True) -> None:
        self.spend, self.live = spend, live
        self.cache: dict[str, str] = {}
        self.calls: list[dict] = []

    def __call__(self):
        return self

    def with_config(self, **kwargs):
        return self

    async def ainvoke(self, prompt: str) -> AIMessage:
        if prompt in self.cache:
            return AIMessage(content=self.cache[prompt])
        if self.live:
            from app.agent.graph import _summary_model

            reply = await _summary_model().ainvoke(prompt, config={"callbacks": [self.spend]})
            text = reply.content if isinstance(reply.content, str) else str(reply.content)
            usage = reply.usage_metadata or {}
        else:
            # At the prompt's 400-character cap, as `memory_tiers.AtTheCap`: the largest far tier.
            text = prompt.split("新的对话：", 1)[1].replace("\n", " ")[:400]
            usage = {}
        self.cache[prompt] = text
        self.calls.append({"prompt_chars": len(prompt), "summary": text, "usage": usage})
        return AIMessage(content=text)


async def replay_memory(turns: list[list], summariser: Summariser, encode) -> tuple[dict, list[dict]]:
    """Walk the 40 turns as production does: at each turn's start `memory.refresh` may extend the
    summary. Returns the state after the last turn and each turn's first-step sizes."""
    state = {"summary": "", "covered": 0, "failed_at": 0}
    steps = []
    for k in range(1, len(turns) + 1):
        current = turns[: k - 1] + [turns[k - 1][:1]]
        await refresh(current, state, summariser)
        steps.append({"turn": k, "sizes": sizes(views(current, state["summary"], state["covered"], encode), encode)})
    return state, steps


async def refresh(current: list[list], state: dict, summariser: Summariser) -> str:
    thread = [m for turn in current for m in turn]
    done = await memory.refresh(thread, state["summary"], state["covered"], summariser, failed_at=state["failed_at"])
    if done.update:
        state["summary"] = done.update.get("memory_summary", state["summary"])
        state["covered"] = done.update.get("memory_turns", state["covered"])
        state["failed_at"] = done.update.get("memory_failed_at", state["failed_at"])
    return done.outcome


# ---- answering -----------------------------------------------------------------------------------------


def answer_model():
    from app.agent.llm import get_chat_model
    from app.agent.tools import TOOLS

    return get_chat_model().bind_tools(TOOLS, tool_choice="none")


async def answer(model, far: str, history: list, spend) -> dict:
    from app.agent.graph import SYSTEM_PROMPT, with_unanswered_calls_closed

    messages = [SystemMessage(content=SYSTEM_PROMPT + far), *with_unanswered_calls_closed(history)]
    reply = await model.ainvoke(messages, config={"callbacks": [spend]})
    text = reply.content if isinstance(reply.content, str) else str(reply.content)
    return {"reply": text, "tool_calls": [c["name"] for c in reply.tool_calls], "usage": reply.usage_metadata or {}}


# ---- metrics ----------------------------------------------------------------------------------------------


def metrics(doc: dict, items: list[dict], steps: dict) -> dict:
    probes = {p["id"]: p for p in doc["probes"]}
    out = {}
    for s in STRATEGIES:
        mine = [i for i in items if i["strategy"] == s]
        ok = [verdict(probes[i["probe"]], i) for i in mine]
        by_patterns = [grade(probes[i["probe"]], i["reply"]) for i in mine]

        def share(pool):
            return {"ok": sum(pool), "of": len(pool), "rate": round(sum(pool) / len(pool), 4) if pool else None}

        by = {}
        for key in ("type", "depth", "thread"):
            groups = {}
            for i, good in zip(mine, ok):
                groups.setdefault(probes[i["probe"]][key], []).append(good)
            by[key] = {k: share(v) for k, v in sorted(groups.items())}
        every = [st["sizes"][s]["cl100k"] for t in steps.values() for st in t] + [i["sizes"]["cl100k"] for i in mine]
        at_probe = [i["sizes"]["cl100k"] for i in mine]
        out[s] = {
            "retention": share(ok), **{f"by_{k}": v for k, v in by.items()},
            "retention_patterns_only": share(by_patterns),
            "reviewed": sum(1 for i in mine if "review" in i),
            "changed_by_review": sum(1 for i, a, b in zip(mine, ok, by_patterns) if a != b),
            "tokens_per_step_cl100k": {"mean": round(sum(every) / len(every), 1), "max": max(every)},
            "tokens_at_probe_cl100k": {"mean": round(sum(at_probe) / len(at_probe), 1), "max": max(at_probe)},
            "answer_calls": len(mine), "replies_with_tool_calls": sum(1 for i in mine if i["tool_calls"]),
        }
    return out


# ---- runs --------------------------------------------------------------------------------------------------


async def run(doc: dict, live: bool, budget: float | None, repeats: int, progress=sys.stderr) -> dict:
    from evals.run_tools import BudgetReached, Spend

    encode = _encoder()
    spend = Spend(budget if budget is not None else float("inf"))
    summariser = Summariser(spend, live=live)
    model = answer_model() if live else None
    started = time.monotonic()
    items, steps, states, stopped = [], {}, {}, None
    try:
        for name, raw in doc["threads"].items():
            turns = thread_messages(raw)
            state, steps[name] = await replay_memory(turns, summariser, encode)
            states[name] = state
            jobs = []
            for probe in (p for p in doc["probes"] if p["thread"] == name):
                current = turns + [[HumanMessage(content=probe["question"] + PROBE_SUFFIX)]]
                probe_state = dict(state)
                outcome = await refresh(current, probe_state, summariser)
                v = views(current, probe_state["summary"], probe_state["covered"], encode)
                size = sizes(v, encode)
                for s in STRATEGIES:
                    for r in range(repeats):
                        jobs.append((probe, s, r, v[s], size[s], outcome))
            if not live:
                items += [{"probe": p["id"], "strategy": s, "repeat": r, "sizes": size, "reply": "", "tool_calls": [],
                           "usage": {}, "far_chars": len(far)} for p, s, r, (far, _), size, _ in jobs]
                continue
            gate = asyncio.Semaphore(4)

            async def one(job):
                probe, s, r, (far, history), size, outcome = job
                async with gate:
                    got = await answer(model, far, history, spend)
                return {"probe": probe["id"], "strategy": s, "repeat": r, "sizes": size, "far_chars": len(far),
                        "summary_outcome_at_probe": outcome, **got}

            for done in await asyncio.gather(*(one(j) for j in jobs)):
                items.append(done)
            print(json.dumps({"thread": name, "answers": len(jobs), "cost_so_far": round(spend.cost, 4)}), file=progress)
    except BudgetReached as reached:
        stopped = str(reached)
    from app.config import settings

    result = {
        "date": date.today().isoformat(), "set": SET_FILE.name, "live": live, "repeats": repeats,
        "chat_model_setting": settings.chat_model, "base_url": settings.chat_base_url,
        "budget_cny": budget, "stopped": stopped, "seconds": round(time.monotonic() - started, 1),
        "model_calls": spend.calls, "calls_without_usage": spend.unreported, "tokens": spend.usage,
        "cost_cny_upper_bound": round(spend.cost, 4),
        "summary_calls": [{k: v for k, v in c.items()} for c in summariser.calls],
        "final_memory": states, "steps": steps, "items": items,
    }
    return result


def estimate(doc: dict) -> dict:
    from app.config import settings

    result = asyncio.run(run(doc, live=False, budget=None, repeats=1))
    per = {s: sum(i["sizes"]["cl100k"] for i in result["items"] if i["strategy"] == s) for s in STRATEGIES}
    fixed = 1_000 + 2_600  # system prompt and tool schemas, cl100k, rounded up (PR #106 estimate: 942, 2,508)
    answers = len(result["items"])
    answer_in = sum(per.values()) + answers * fixed
    summary_in = sum(c["prompt_chars"] for c in result["summary_calls"]) * 2  # two tokens per character: an upper bound
    calls = answers + len(result["summary_calls"])
    out_tokens = answers * ASSUMED_ANSWER_TOKENS + len(result["summary_calls"]) * memory.SUMMARY_MAX_TOKENS
    miss, out = settings.collect_price_cache_miss, settings.collect_price_output
    cost = (answer_in + summary_in) * miss / 1e6 + out_tokens * out / 1e6
    return {
        "answer_calls_per_repeat": answers, "summary_calls_stand_in": len(result["summary_calls"]),
        "answer_input_cl100k_by_strategy": per, "fixed_prompt_per_call": fixed,
        "summary_input_upper_bound": summary_in, "assumed_output_tokens": out_tokens,
        "cost_cny_one_repeat_no_cache": round(cost, 4),
        "arithmetic": f"(({answer_in} + {summary_in}) x {miss} + {out_tokens} x {out}) / 1e6",
        "tokens_per_step": {s: {"max": max([st["sizes"][s]["cl100k"] for t in result["steps"].values() for st in t]),
                                "probe_max": max(i["sizes"]["cl100k"] for i in result["items"] if i["strategy"] == s)}
                            for s in STRATEGIES},
    }


def adjudicate(path: Path, reviews_path: Path) -> dict:
    """Store the reviewer's verdicts (`{"strategy/probe/repeat": {"pass": bool, "why": str}}`) in the items
    that need one, then the metrics."""
    recorded = json.loads(path.read_text(encoding="utf-8"))
    reviews = json.loads(reviews_path.read_text(encoding="utf-8"))
    probes = {p["id"]: p for p in load_set()["probes"]}
    used = set()
    for item in recorded["items"]:
        key = f"{item['strategy']}/{item['probe']}/{item['repeat']}"
        if needs_review(probes[item["probe"]], item["reply"]):
            if key not in reviews:
                raise SystemExit(f"no review for {key}")
            item["review"] = {**reviews[key], "rubric": RUBRIC}
            used.add(key)
    if set(reviews) - used:
        raise SystemExit(f"reviews for items that do not need one: {sorted(set(reviews) - used)}")
    recorded["metrics"] = metrics(load_set(), recorded["items"], recorded["steps"])
    path.write_text(json.dumps(recorded, ensure_ascii=False, indent=1, default=str) + "\n", encoding="utf-8")
    return recorded["metrics"]


def to_review(path: Path) -> list[dict]:
    recorded = json.loads(path.read_text(encoding="utf-8"))
    probes = {p["id"]: p for p in load_set()["probes"]}
    return [{"key": f"{i['strategy']}/{i['probe']}/{i['repeat']}", "patterns": grade(probes[i["probe"]], i["reply"]),
             "reply": i["reply"]} for i in recorded["items"] if needs_review(probes[i["probe"]], i["reply"])]


def replay(path: Path) -> tuple[dict, bool]:
    recorded = json.loads(path.read_text(encoding="utf-8"))
    again = metrics(load_set(), recorded["items"], recorded["steps"])
    return again, again == recorded.get("metrics")


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--estimate", action="store_true")
    mode.add_argument("--live", action="store_true")
    mode.add_argument("--replay", type=Path)
    mode.add_argument("--to-review", type=Path, help="list the replies of a run that need a reviewer's verdict")
    mode.add_argument("--adjudicate", nargs=2, type=Path, metavar=("RUN", "REVIEWS"))
    parser.add_argument("--budget-cny", type=float)
    parser.add_argument("--repeats", type=int, default=1)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args(argv)
    if args.to_review:
        print(json.dumps(to_review(args.to_review), ensure_ascii=False, indent=1))
        return 0
    if args.adjudicate:
        m = adjudicate(*args.adjudicate)
        print(json.dumps({s: m[s]["retention"] for s in STRATEGIES}, ensure_ascii=False))
        return 0
    if args.replay:
        again, same = replay(args.replay)
        print(json.dumps({s: again[s]["retention"] for s in STRATEGIES} | {"matches_recorded": same}, ensure_ascii=False))
        return 0 if same else 1
    doc = load_set()
    if args.estimate:
        print(json.dumps(estimate(doc), ensure_ascii=False, indent=1))
        return 0
    from app.agent.llm import model_configured

    if not model_configured():
        raise SystemExit("CHAT_API_KEY is not set")
    if not args.budget_cny or args.budget_cny <= 0:
        parser.error("--live needs --budget-cny")
    result = asyncio.run(run(doc, live=True, budget=args.budget_cny, repeats=args.repeats))
    out = args.out or HERE / "results" / f"memory-retention-{result['date']}.json"
    out.write_text(json.dumps(result, ensure_ascii=False, indent=1, default=str) + "\n", encoding="utf-8")
    print(json.dumps({"stopped": result["stopped"], "cost": result["cost_cny_upper_bound"], "calls": result["model_calls"],
                      "to_review": len(to_review(out)), "out": str(out)}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
