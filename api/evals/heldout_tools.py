"""Run `evals.run_tools` unchanged on another case file (the held-out set of 2026-12-05).

    python -m evals.heldout_tools [--cases FILE] --check|--estimate|--live ...|--replay FILE

Every flag after ``--cases`` is `run_tools`'s own. This module only points the runner at the other
file: ``CASES_FILE`` (which a live run records as ``set``) and the default of ``load_set``. Default
file: ``evals/tool_choice_cases_heldout.json``.
"""

import sys
from pathlib import Path

from evals import run_tools

HELDOUT = Path(__file__).resolve().parent / "tool_choice_cases_heldout.json"


def use(path: Path) -> None:
    path = path.resolve()
    run_tools.CASES_FILE = path
    run_tools.load_set.__defaults__ = (path,)


def main(argv: list[str]) -> int:
    path = HELDOUT
    if argv[:1] == ["--cases"]:
        path, argv = Path(argv[1]), argv[2:]
    use(path)
    return run_tools.main(argv)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
