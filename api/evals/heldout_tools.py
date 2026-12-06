"""Run `evals.run_tools` unchanged on another case file (the held-out set of 2026-12-05).

    python -m evals.heldout_tools [--cases FILE] --check|--estimate|--live ...|--replay FILE
    python -m evals.heldout_tools summarise RUN.json [RUN.json ...]

Every flag after ``--cases`` is `run_tools`'s own. This module only points the runner at the other
file: ``CASES_FILE`` (which a live run records as ``set``) and the default of ``load_set``. Default
file: ``evals/tool_choice_cases_heldout.json``.
"""

import json
import sys
from pathlib import Path

from evals import run_tools

HELDOUT = Path(__file__).resolve().parent / "tool_choice_cases_heldout.json"


def use(path: Path) -> None:
    path = path.resolve()
    run_tools.CASES_FILE = path
    run_tools.load_set.__defaults__ = (path,)


def call_counts(run: dict) -> dict:
    """Counts over a recorded live run beyond the runner's metrics. Definitions:

    - unexpected_writes: calls of a write tool (``WRITE_TOOLS``) that the case neither expects nor
      allows; each makes the case a tool-choice miss.
    - invalid_calls: calls the server answered with a refusal (``未执行：`` / ``未更新：``) or that
      raised an error: a wrong id, an argument the tool rejects, a date nobody stated.
    - extra_reads: read-tool calls beyond the case's expected calls (allowed by the scoring, so they
      cost tokens but not accuracy).
    - asked_in_prose: cases that expect a ``propose_*`` call and whose turn made none (the failure
      PR #106 changed the prompt for).
    - cache_share: input tokens read from the provider's cache / all input tokens.
    """
    unexpected = invalid = extra_reads = prose = 0
    for item in run["items"]:
        if not item.get("ran"):
            continue
        expect = item["expected"]
        wanted = run_tools._expected_tools(expect) | set(expect.get("allow", []))
        calls = item.get("calls") or []
        unexpected += sum(1 for c in calls if c["tool"] in run_tools.WRITE_TOOLS and c["tool"] not in wanted)
        invalid += sum(1 for c in calls if c["outcome"] in ("refused", "error"))
        expected_reads = [alt["tool"] for el in expect.get("calls", []) for alt in run_tools._alternatives(el)[:1]
                          if alt["tool"] in run_tools.READ_TOOLS]
        reads = [c["tool"] for c in calls if c["tool"] in run_tools.READ_TOOLS]
        extra_reads += max(0, len(reads) - len(expected_reads))
        proposes = {t for t in run_tools._expected_tools(expect) if t.startswith("propose_")}
        if proposes and not any(c["tool"].startswith("propose_") for c in calls):
            prose += 1
    tokens = run["tokens"]
    return {
        "unexpected_writes": unexpected, "invalid_calls": invalid, "extra_reads": extra_reads,
        "asked_in_prose": prose,
        "cache_share": round(tokens["cache_read_tokens"] / tokens["input_tokens"], 4) if tokens["input_tokens"] else None,
        "model_calls": run["model_calls"], "cost_cny_upper_bound": run["cost_cny_upper_bound"], "seconds": run["seconds"],
    }


def main(argv: list[str]) -> int:
    if argv[:1] == ["summarise"]:
        for name in argv[1:]:
            run = json.loads(Path(name).read_text(encoding="utf-8"))
            m = run["metrics"]
            print(json.dumps({"file": Path(name).name, "tool_choice": m["tool_choice"], "arguments": m["arguments"],
                              "exact": m["exact"], "no_card": m["no_card"], **call_counts(run)}, ensure_ascii=False))
        return 0
    path = HELDOUT
    if argv[:1] == ["--cases"]:
        path, argv = Path(argv[1]), argv[2:]
    use(path)
    return run_tools.main(argv)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
