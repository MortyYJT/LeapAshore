"""Retrieval by scenario (`evals/slices.py`, 2026-12-05): its complex question set and its report.

No database and no embedding call: the slice report is recomputed from the committed `--details`
result files, and those files are tied to the question files they were scored on. What the numbers
show and do not show is in `docs/measurements.md` ("Retrieval by scenario").
"""

import hashlib
import json
import math

import pytest

from evals import run_advisor as ra
from evals import slices

COMPLEX_FILE = ra.HERE / "advisor_questions_complex.json"
COMPLEX = json.loads(COMPLEX_FILE.read_text(encoding="utf-8"))["questions"]
MAIN = json.loads(ra.QUESTIONS_FILE.read_text(encoding="utf-8"))["questions"]
REPORT = slices.RESULTS / "slices-report-2026-12-05.json"


def _load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def test_the_complex_set_is_well_labelled_and_held_out():
    assert len(COMPLEX) >= 25
    assert all(ra.label_problems(q) == [] for q in COMPLEX)
    assert all(q["split"] == "heldout" and q["slice"] == "complex" and q["answerable"] for q in COMPLEX)
    assert all(q["intent"] == ra.REQUIREMENT_INTENT and q["schools"] for q in COMPLEX)
    ids = [q["id"] for q in COMPLEX]
    assert len(set(ids)) == len(ids)
    # A new file beside the main set: no id or question shared, and the main set is not touched.
    assert not set(ids) & {q["id"] for q in MAIN}
    assert not {q["question"] for q in COMPLEX} & {q["question"] for q in MAIN}


def test_each_result_file_was_scored_on_the_question_file_as_committed():
    sha = {"main": hashlib.sha256(ra.QUESTIONS_FILE.read_bytes()).hexdigest(),
           "complex": hashlib.sha256(COMPLEX_FILE.read_bytes()).hexdigest()}
    for name, files in slices.FILES.items():
        for ranking, path in files.items():
            run = _load(path)
            assert run["labels_sha256"] == sha[name], path.name
            assert run["split"] == "heldout"
            assert run["retrieval"]["summary"]["ranking"] == ranking
    complex_ids = [q["id"] for q in COMPLEX]
    for path in slices.FILES["complex"].values():
        assert [p["id"] for p in _load(path)["retrieval"]["questions"]] == complex_ids


def test_the_main_set_rerun_reproduces_the_committed_v2_runs():
    """The reruns of 2026-12-05 are the ones the slices use; full text is identical question by question
    to PR #84's run, and the vector rankings reproduce PR #85's summaries to four decimals."""
    for ranking in ("fts", "vector", "hybrid"):
        now = _load(slices.FILES["main"][ranking])["retrieval"]
        then = _load(slices.RESULTS / f"v2-heldout-{ranking}.json")["retrieval"]
        for key in ("ndcg_at_k", "mrr", "recall_at_k", "false_blocks", "false_passes"):
            assert now["summary"][key] == pytest.approx(then["summary"][key], abs=1e-4), (ranking, key)
    fts_now = {p["id"]: p["returned"] for p in _load(slices.FILES["main"]["fts"])["retrieval"]["questions"]}
    fts_then = {p["id"]: p["returned"] for p in _load(slices.RESULTS / "v2-heldout-fts.json")["retrieval"]["questions"]}
    assert fts_now == fts_then


def test_the_committed_slice_report_is_the_report_of_the_committed_runs():
    assert _load(REPORT) == slices.report()


def test_a_slice_row_is_the_runner_s_summary_over_the_same_questions():
    """The whole main set through the slice code gives the runner's own summary of that run."""
    report = _load(REPORT)
    overall = report["overall"]["all_main_heldout"]
    for ranking in ("fts", "vector", "hybrid"):
        summary = _load(slices.FILES["main"][ranking])["retrieval"]["summary"]
        mine = overall["rankings"][ranking]
        assert (mine["ndcg_at_k"], mine["mrr"], mine["recall_at_k"]) == (summary["ndcg_at_k"], summary["mrr"], summary["recall_at_k"])
    # The complex slice is its whole file, so it equals the runner's summary of that file.
    for ranking in ("fts", "vector", "hybrid"):
        summary = _load(slices.FILES["complex"][ranking])["retrieval"]["summary"]
        assert report["slices"]["complex"]["rankings"][ranking]["ndcg_at_k"] == summary["ndcg_at_k"]


def test_the_headline_counts_quoted_in_the_docs():
    s = _load(REPORT)["slices"]
    hybrid = {name: s[name]["against_fts"]["hybrid"] for name in s}
    assert {name: (h["ndcg_wins"], h["ndcg_losses"], h["ndcg_ties"]) for name, h in hybrid.items()} == {
        "cross_language": (26, 2, 22), "colloquial_vague": (55, 3, 29), "complex": (26, 2, 12), "exact_name": (3, 1, 39)}
    assert {name: s[name]["answerable"] for name in s} == {
        "cross_language": 50, "colloquial_vague": 87, "complex": 40, "exact_name": 43}
    # No embedding fell back to full text in any slice.
    assert all(s[name]["rankings"][r]["fallbacks"] == 0 for name in s for r in ("vector", "hybrid"))


def test_the_sign_test_and_the_relative_change():
    assert slices.sign_test(0, 0) is None
    assert slices.sign_test(5, 0) == pytest.approx(2 / 32)
    assert slices.sign_test(3, 3) == 1.0
    assert slices._pct(0.75, 0.5) == 50.0 and slices._pct(0.5, 0) is None
    assert math.isclose(slices.sign_test(1, 9), 2 * 11 / 1024)
