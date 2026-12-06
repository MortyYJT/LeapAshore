"""The memory retention evaluation (`evals/memory_retention.py`, 2026-12-06): its set, grading and runs.

No database and no model. The set is rebuilt from its builder and must equal the committed file; the
three recorded live runs are regraded (patterns plus the stored reviews) to their recorded metrics.
What the numbers show and do not show is in `docs/measurements.md` ("Memory retention").
"""

import json
import re
from pathlib import Path

import pytest

from evals import memory_retention as mr
from evals import memory_retention_build as build

DOC = mr.load_set()
RESULTS = Path(mr.__file__).resolve().parent / "results"
RUNS = [RESULTS / f"memory-retention-2026-12-06-{n}.json" for n in (1, 2, 3)]


def _run(path):
    return json.loads(path.read_text(encoding="utf-8"))


def test_the_set_is_its_builder_s_output():
    assert build.build() == DOC


def test_the_set_has_three_long_threads_and_enough_probes_at_every_depth():
    assert {name: len(turns) for name, turns in DOC["threads"].items()} == {"A": 40, "B": 40, "C": 40}
    probes = DOC["probes"]
    assert len(probes) >= 30 and len({p["id"] for p in probes}) == len(probes)
    assert {p["type"] for p in probes} == {"budget", "target", "deadline", "changed", "write"}
    for depth in ("early", "middle", "late"):
        assert sum(p["depth"] == depth for p in probes) == 11
    for p in probes:
        assert p["depth"] == build.depth(p["turn"])
        if p.get("old"):
            assert p["old_turn"] < p["turn"]


def test_every_answer_was_planted_where_the_probe_says_and_no_probe_gives_it_away():
    for p in DOC["probes"]:
        for pattern in p["must"] + p.get("must_not", []) + ([p["old"]] if p.get("old") else []):
            re.compile(pattern)
        assert not mr.grade(p, p["question"] + mr.PROBE_SUFFIX), p["id"]
        planted = " ".join(m["content"] for m in DOC["threads"][p["thread"]][p["turn"] - 1])
        if p["type"] != "write":
            assert all(re.search(x, planted, re.IGNORECASE) for x in p["must"]), p["id"]
        if p.get("old"):
            earlier = " ".join(m["content"] for m in DOC["threads"][p["thread"]][p["old_turn"] - 1])
            assert re.search(p["old"], earlier, re.IGNORECASE), p["id"]


@pytest.mark.parametrize(("probe", "reply", "expected"), [
    ("a-cmu-round", "你后来改成了第二轮（Round 2）。", True),
    ("a-cmu-round", "CMU 报第一轮。", False),
    ("a-cmu-round", "第一轮或者第二轮，我不确定。", False),
    ("a-toefl", "106 分（之前是 98）。", True),
    ("a-hku-rec", "还没有勾。", False),
    ("b-referee", "李老师。", False),
])
def test_the_patterns(probe, reply, expected):
    probes = {p["id"]: p for p in DOC["probes"]}
    assert mr.grade(probes[probe], reply) is expected


def test_a_reply_that_says_it_does_not_know_but_matches_needs_a_review():
    probes = {p["id"]: p for p in DOC["probes"]}
    assert mr.needs_review(probes["a-edi-deadline"], "对话里没提过，我不记得。记录里显示 2027-03-31。")
    assert not mr.needs_review(probes["a-edi-deadline"], "2027-03-31。")
    assert not mr.needs_review(probes["a-edi-deadline"], "不记得。")


def test_the_window_never_starts_with_a_tool_reply_and_fits_its_budget():
    # Any encoder checks the window's rules; UTF-8 bytes avoid tiktoken's first-use download.
    def encode(text: str) -> bytes:
        return text.encode("utf-8")

    turns = mr.thread_messages(DOC["threads"]["A"])
    for budget in (500, 2_000, 5_000, 8_000):
        shown = mr.window(turns, budget, encode)
        assert shown and not isinstance(shown[0], mr.ToolMessage)
        assert mr.cl100k(shown, encode) <= budget or len(shown) == 1


@pytest.mark.parametrize("path", RUNS, ids=["run-1", "run-2", "run-3"])
def test_each_run_replays_and_every_unsettled_reply_has_a_review(path):
    again, same = mr.replay(path)
    assert same
    run = _run(path)
    assert run["stopped"] is None and run["calls_without_usage"] == 0 and run["live"] is True
    assert (run["chat_model_setting"], run["base_url"]) == ("deepseek-chat", "https://api.deepseek.com")
    assert len(run["items"]) == len(DOC["probes"]) * len(mr.STRATEGIES)
    probes = {p["id"]: p for p in DOC["probes"]}
    for item in run["items"]:
        assert ("review" in item) == mr.needs_review(probes[item["probe"]], item["reply"])
        assert item["tool_calls"] == []
    # The window had at most the tiered view's size at every probe; the 8k window at least as much.
    by = {}
    for item in run["items"]:
        by.setdefault(item["probe"], {})[item["strategy"]] = item["sizes"]
    for sizes in by.values():
        assert sizes["window"]["cl100k"] <= sizes["tiered"]["cl100k"] <= sizes["window_8k"]["cl100k"] <= mr.WINDOW_CAP


def test_the_headline_counts_and_the_spend():
    ok = {s: [_run(p)["metrics"][s]["retention"]["ok"] for p in RUNS] for s in mr.STRATEGIES}
    assert ok == {"full": [33, 33, 33], "window": [9, 9, 9], "window_8k": [16, 15, 16], "tiered": [32, 32, 32]}
    spent = sum(_run(p)["cost_cny_upper_bound"] for p in RUNS)
    assert spent == pytest.approx(0.7124) and spent <= 5.0
    m = _run(RUNS[0])["metrics"]
    assert m["tiered"]["tokens_per_step_cl100k"]["max"] < 8_000 < m["full"]["tokens_per_step_cl100k"]["max"]


def test_only_the_runs_this_file_replays_are_recorded():
    assert sorted(p.name for p in RESULTS.glob("memory-retention-*.json") if not p.name.endswith(".reviews.json")) == \
        sorted(p.name for p in RUNS)
