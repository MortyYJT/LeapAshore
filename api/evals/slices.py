"""Retrieval by scenario: does hybrid ranking help more on hard query types? (2026-12-05)

    python -m evals.slices run --questions FILE --retrieval fts|vector|hybrid --out FILE
    python -m evals.slices report [--out FILE]
    python -m evals.slices --check-report FILE

``run`` scores another question file with ``evals.run_advisor`` unchanged: it only points the runner's
``QUESTIONS_FILE`` at ``--questions`` and calls its ``main`` with ``--split heldout --details``. The
report it writes is the runner's own (its ``labels_sha256`` is the hash of that file).

``report`` reads committed ``--details`` result files and summarises each slice per ranking, with
``fts`` as the baseline. Slices (held-out only; nothing here was used to tune anything):

- ``cross_language``: type ``zh_named`` of ``advisor_questions.json`` (a Chinese question naming one
  program whose title is English).
- ``colloquial_vague``: types ``vague`` and ``synonym`` (a kind of program described, or the program
  named with other words than its title, e.g. 「学 NLP 的」).
- ``complex``: every question of ``advisor_questions_complex.json`` (the program plus at least one more
  condition: background or scores, a second program or school, two attributes).
- ``exact_name`` (control): type ``exact_name`` (the question quotes the stored English title).

Each slice row is computed from the per-question rows exactly as the runner computes its summary:
means over the slice's answerable questions, a refused answerable question scoring 0. Wins, losses and
ties are on per-question nDCG@K (the runner's ``--compare`` rule, ``abs_tol=1e-9``); the sign test is
the exact two-sided binomial test over wins and losses; the interval is a percentile bootstrap of the
mean per-question nDCG difference (10,000 resamples, seed 20261205).
"""

import argparse
import json
import math
import random
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
RESULTS = HERE / "results"
RANKINGS = ("fts", "vector", "hybrid")
# Result files per question set and ranking, all run on 2026-12-05 on the same code and database. The
# main set's reruns reproduce the committed v2 held-out summaries (PR #84, PR #85) to four decimals.
FILES = {
    "main": {r: RESULTS / f"slices-main-{r}.json" for r in RANKINGS},
    "complex": {r: RESULTS / f"slices-complex-{r}.json" for r in RANKINGS},
}
SLICES = {
    "cross_language": ("main", ("zh_named",)),
    "colloquial_vague": ("main", ("vague", "synonym")),
    "complex": ("complex", None),
    "exact_name": ("main", ("exact_name",)),
}
# Rows printed under a slice: its parts, and the main set's own multi-school questions beside `complex`.
SUB_ROWS = {
    "colloquial_vague": {"vague": ("main", ("vague",)), "synonym": ("main", ("synonym",))},
    "complex": {"main_multi_school": ("main", ("multi_school",))},
}
OVERALL = {
    "all_main_heldout": ("main", None),
}
BOOTSTRAP_SEED = 20261205
BOOTSTRAP_RESAMPLES = 10_000


def run(questions: Path, retrieval: str, out: Path) -> int:
    from evals import run_advisor

    run_advisor.QUESTIONS_FILE = questions.resolve()
    return run_advisor.main(["--split", "heldout", "--retrieval", retrieval, "--details", "--out", str(out)])


def _rows(report: dict, types) -> list[dict]:
    return [p for p in report["retrieval"]["questions"]
            if p["answerable"] and (types is None or p["type"] in types)]


def _mean(values: list[float]) -> float | None:
    return round(sum(values) / len(values), 4) if values else None


def sign_test(wins: int, losses: int) -> float | None:
    """Exact two-sided binomial test of wins against losses, ties dropped."""
    n = wins + losses
    if n == 0:
        return None
    k = min(wins, losses)
    tail = sum(math.comb(n, i) for i in range(k + 1)) / 2 ** n
    return min(1.0, 2 * tail)


def bootstrap(diffs: list[float]) -> list[float] | None:
    if not diffs:
        return None
    rng = random.Random(BOOTSTRAP_SEED)
    means = sorted(sum(rng.choice(diffs) for _ in diffs) / len(diffs) for _ in range(BOOTSTRAP_RESAMPLES))
    return [round(means[int(0.025 * BOOTSTRAP_RESAMPLES)], 4), round(means[int(0.975 * BOOTSTRAP_RESAMPLES) - 1], 4)]


def _pct(new: float | None, base: float | None) -> float | None:
    if new is None or base is None or base == 0:
        return None
    return round((new - base) / base * 100, 1)


def summarise(reports: dict[str, dict], types) -> dict:
    """One slice: metrics per ranking, then each vector ranking against fts."""
    per = {r: {p["id"]: p for p in _rows(reports[r], types)} for r in RANKINGS}
    ids = list(per["fts"])
    if any(set(per[r]) != set(ids) for r in RANKINGS):
        raise SystemExit("the result files do not hold the same answerable questions")
    out = {"answerable": len(ids), "rankings": {}, "against_fts": {}}
    for r in RANKINGS:
        rows = [per[r][i] for i in ids]
        out["rankings"][r] = {
            "ndcg_at_k": _mean([p["ndcg"] for p in rows]),
            "mrr": _mean([p["rr"] for p in rows]),
            "recall_at_k": _mean([p["recall"] for p in rows]),
            "false_blocks": sum(not p["passed"] for p in rows),
            "fallbacks": sum(bool(p.get("fell_back")) for p in rows) if r != "fts" else None,
        }
    base = out["rankings"]["fts"]
    for r in ("vector", "hybrid"):
        diffs = [per[r][i]["ndcg"] - per["fts"][i]["ndcg"] for i in ids]
        wins = sum(d > 0 and not math.isclose(d, 0, abs_tol=1e-9) for d in diffs)
        losses = sum(d < 0 and not math.isclose(d, 0, abs_tol=1e-9) for d in diffs)
        mine = out["rankings"][r]
        out["against_fts"][r] = {
            **{f"{m}_change": None if mine[m] is None else round(mine[m] - base[m], 4)
               for m in ("ndcg_at_k", "mrr", "recall_at_k")},
            **{f"{m}_change_pct": _pct(mine[m], base[m]) for m in ("ndcg_at_k", "mrr", "recall_at_k")},
            "ndcg_wins": wins, "ndcg_losses": losses, "ndcg_ties": len(ids) - wins - losses,
            "sign_test_p": sign_test(wins, losses),
            "mean_ndcg_gain_bootstrap_95": bootstrap(diffs),
        }
    return out


def report() -> dict:
    reports = {name: {r: json.loads(path.read_text(encoding="utf-8")) for r, path in files.items()}
               for name, files in FILES.items()}
    for name, by_ranking in reports.items():
        if len({rep["labels_sha256"] for rep in by_ranking.values()}) != 1:
            raise SystemExit(f"{name}: the rankings were scored on different labels")
    result = {"files": {name: {r: str(p.relative_to(HERE.parent)) for r, p in files.items()}
                        for name, files in FILES.items()},
              "labels_sha256": {name: next(iter(by.values()))["labels_sha256"] for name, by in reports.items()},
              "slices": {}, "overall": {}}
    for name, (source, types) in SLICES.items():
        row = summarise(reports[source], types)
        row["parts"] = {sub: summarise(reports[s], t) for sub, (s, t) in SUB_ROWS.get(name, {}).items()}
        result["slices"][name] = row
    for name, (source, types) in OVERALL.items():
        result["overall"][name] = summarise(reports[source], types)
    return result


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("command", nargs="?", choices=("run", "report"))
    parser.add_argument("--questions", type=Path)
    parser.add_argument("--retrieval", choices=RANKINGS)
    parser.add_argument("--out", type=Path)
    parser.add_argument("--check-report", type=Path, help="exit 1 unless this file equals a fresh report")
    args = parser.parse_args(argv)
    if args.check_report:
        same = json.loads(args.check_report.read_text(encoding="utf-8")) == report()
        print(json.dumps({"matches_recorded": same}))
        return 0 if same else 1
    if args.command == "run":
        if not (args.questions and args.retrieval and args.out):
            parser.error("run needs --questions, --retrieval and --out")
        return run(args.questions, args.retrieval, args.out)
    if args.command == "report":
        result = report()
        text = json.dumps(result, ensure_ascii=False, indent=1) + "\n"
        print(text, end="")
        if args.out:
            args.out.write_text(text, encoding="utf-8")
        return 0
    parser.error("give run, report or --check-report")
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
