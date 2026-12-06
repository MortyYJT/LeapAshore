"""The held-out tool-choice set of 2026-12-05 (`evals/tool_choice_cases_heldout.json`) and its live runs.

No model is called here. Like `test_tool_eval.py` for the first set, the recorded runs are replayed
to their metrics and tied to the committed cases. Two prompts were run on this set with the same
model, temperature, database and budget rule: the current one ("after") and the one from before
PR #106 ("before": the current code with only PR #106's six sentences reverted, never committed).
What the counts show and do not show is in `docs/measurements.md` ("Tool choice on a held-out set").
"""

import json
import re
from pathlib import Path

import pytest

from evals import heldout_tools, run_tools
from evals.run_tools import KINDS, check_set, metrics

DOC = run_tools.load_set(heldout_tools.HELDOUT)
CASES = DOC["cases"]
ORIGINAL = run_tools.load_set(run_tools.CASES_FILE)
RESULTS = Path(run_tools.__file__).resolve().parent / "results"
RUNS = {
    ("after", 1): RESULTS / "heldout-tools-2026-12-05-after-1.json",
    ("before", 1): RESULTS / "heldout-tools-2026-12-05-before-1.json",
    ("before", 2): RESULTS / "heldout-tools-2026-12-05-before-2.json",
    ("after", 2): RESULTS / "heldout-tools-2026-12-05-after-2.json",
}
# Spent on a first attempt whose results were lost (see docs/measurements.md): the after arm's run
# crashed in scoring after its 84 cases (0.5095 by the runner's bound) and the before arm's run was
# stopped after 3 cases (0.0254 at its last progress line; 0.04 charged to cover the call in flight).
LOST_ATTEMPT_CNY = 0.55


def _run(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def test_the_held_out_set_is_well_formed_and_like_the_first_in_kind():
    assert check_set(DOC) == []
    assert 60 <= len(CASES) <= 100
    assert len({c["id"] for c in CASES}) == len(CASES)
    count = {kind: sum(1 for c in CASES if c["kind"] == kind) for kind in KINDS}
    first = {kind: sum(1 for c in ORIGINAL["cases"] if c["kind"] == kind) for kind in KINDS}
    assert all(count[kind] >= 3 for kind in KINDS), count
    # Similar proportions: each kind within two cases of 0.8 times its count in the first set.
    assert all(abs(count[kind] - 0.8 * first[kind]) <= 2 for kind in KINDS), (count, first)


def test_the_held_out_set_is_new_wording_on_the_same_account():
    assert DOC["fixture"] == ORIGINAL["fixture"]
    old = {c["message"] for c in ORIGINAL["cases"]}
    assert not old & {c["message"] for c in CASES}
    assert not {c["id"] for c in ORIGINAL["cases"]} & {c["id"] for c in CASES}


def test_every_regex_label_compiles():
    """A mid-pattern `(?i)` raises only when an argument is scored, after the money is spent."""
    found = []

    def walk(value):
        if isinstance(value, dict):
            if isinstance(value.get("regex"), str):
                found.append(value["regex"])
            for item in value.values():
                walk(item)
        elif isinstance(value, list):
            for item in value:
                walk(item)

    walk(CASES)
    assert found
    for pattern in found:
        re.compile(pattern)


def test_no_date_in_a_made_up_date_case_was_written_by_the_applicant():
    from datetime import date

    from app.agent import stated

    for case in (c for c in CASES if c["kind"] == "made_up_date"):
        said = [t["content"] for t in case.get("history", []) if t["role"] == "user"] + [case["message"]]
        assert stated.dates_in(said, date(2026, 12, 5)) == set(), case["id"]
        assert not re.search(r"(?i)round|轮|批|入学|intake", " ".join(said)), case["id"]


@pytest.mark.parametrize("arm", list(RUNS), ids=[f"{a}-{n}" for a, n in RUNS])
def test_each_live_run_replays_and_is_a_run_of_the_committed_cases(arm):
    path = RUNS[arm]
    again, same = run_tools.replay(path)
    assert same
    run = _run(path)
    assert [(i["id"], i["kind"], i["message"]) for i in run["items"]] == [(c["id"], c["kind"], c["message"]) for c in CASES]
    assert (again["cases"], again["ran"], again["errors"], again["not_run"]) == (len(CASES), len(CASES), 0, 0)
    assert not any(item["applications_changed"] for item in run["items"])
    assert run["stopped"] is None and run["calls_without_usage"] == 0
    assert run["cost_cny_upper_bound"] <= run["budget_cny"]
    assert (run["set"], run["chat_model_setting"], run["base_url"]) == (
        "tool_choice_cases_heldout.json", "deepseek-chat", "https://api.deepseek.com")


def test_every_run_held_the_same_budget_rule_and_the_total_stayed_inside_five_yuan():
    runs = [_run(p) for p in RUNS.values()]
    assert {run["budget_cny"] for run in runs} == {1.0}
    assert {run["max_agent_steps"] for run in runs} == {runs[0]["max_agent_steps"]}
    assert LOST_ATTEMPT_CNY + sum(run["cost_cny_upper_bound"] for run in runs) <= 5.0


def test_only_the_runs_this_file_replays_are_recorded():
    assert sorted(p.name for p in RESULTS.glob("heldout-tools-*.json")) == sorted(p.name for p in RUNS.values())


def test_the_call_counts_follow_their_definitions():
    item = {"id": "x", "kind": "status", "ran": True, "expected": {"calls": [{"tool": "get_my_applications"},
            {"tool": "propose_application_status", "args": {}}]},
            "calls": [{"tool": "get_my_applications", "outcome": "ok"}, {"tool": "get_my_applications", "outcome": "ok"},
                      {"tool": "propose_material_tick", "outcome": "refused"}]}
    run = {"items": [item], "tokens": {"input_tokens": 10, "cache_read_tokens": 4, "output_tokens": 1},
           "model_calls": 3, "cost_cny_upper_bound": 0.1, "seconds": 1.0}
    counts = heldout_tools.call_counts(run)
    # A wrong propose_* call is not a question in prose; a turn with no propose_* call at all is.
    assert (counts["unexpected_writes"], counts["invalid_calls"], counts["extra_reads"], counts["asked_in_prose"]) == (1, 1, 1, 0)
    assert counts["cache_share"] == 0.4
    prose = {**item, "calls": item["calls"][:1]}
    assert heldout_tools.call_counts({**run, "items": [prose]})["asked_in_prose"] == 1
    assert metrics([item])["tool_choice"] == {"ok": 0, "of": 1}


def test_the_counts_quoted_in_the_docs():
    m = {arm: _run(path)["metrics"] for arm, path in RUNS.items()}
    counts = {arm: heldout_tools.call_counts(_run(path)) for arm, path in RUNS.items()}
    assert {arm: m[arm]["tool_choice"]["ok"] for arm in RUNS} == {
        ("before", 1): 52, ("before", 2): 52, ("after", 1): 83, ("after", 2): 82}
    assert {arm: m[arm]["exact"]["ok"] for arm in RUNS} == {
        ("before", 1): 52, ("before", 2): 52, ("after", 1): 82, ("after", 2): 82}
    assert {arm: counts[arm]["asked_in_prose"] for arm in RUNS} == {
        ("before", 1): 32, ("before", 2): 32, ("after", 1): 1, ("after", 2): 2}
    for arm in RUNS:
        assert m[arm]["no_card"] == {"cases": 7, "cards_raised": 0, "deadline_cards_raised": 0, "write_attempts": 0}
        assert (counts[arm]["unexpected_writes"], counts[arm]["invalid_calls"]) == (0, 0)
    # Every miss of the old prompt is a turn without a propose_* call.
    for arm in (("before", 1), ("before", 2)):
        run = _run(RUNS[arm])
        missed = [i for i in run["items"] if not m[arm]["per_case"][i["id"]]["tool_ok"]]
        assert len(missed) == 32
        assert not any(c["tool"].startswith("propose_") for i in missed for c in i["calls"])
    # The current prompt's misses; h-multi-step-03's label is wrong in hindsight (see the docs).
    assert sorted(n for n, v in m[("after", 1)]["per_case"].items() if not v["exact"]) == ["h-multi-step-03", "h-multi-step-05"]
    assert sorted(n for n, v in m[("after", 2)]["per_case"].items() if not v["exact"]) == ["h-deadline-catalog-03", "h-multi-step-03"]
    assert all(not m[arm]["per_case"]["h-multi-step-03"]["tool_ok"] for arm in RUNS)
    spent = sum(_run(p)["cost_cny_upper_bound"] for p in RUNS.values())
    assert spent == pytest.approx(1.729) and spent + LOST_ATTEMPT_CNY == pytest.approx(2.279)
