"""Allow lightweight CI only for a known, nonempty diff of plain Markdown files."""
import re
import subprocess
import sys

ROOT_DOCS = {b"AGENTS.md", b"CLAUDE.md", b"README.md", b"TASKS.md"}
DOC_DIRS = (b"docs/", b"note/", b"openspec/")


def docs_range(event, base, head):
    if event not in ("push", "pull_request") or not all(
        re.fullmatch("[0-9a-f]{40}", sha) and sha != "0" * 40 for sha in (base, head)
    ):
        return None

    # PRs compare from the fork point. A push must advance its exact previous tip.
    bases = subprocess.check_output(["git", "merge-base", "--all", base, head], text=True).splitlines()
    if len(bases) != 1 or (event == "push" and bases[0] != base):
        return None
    span = (bases[0], head)

    # A rename becomes a deletion and an addition. NUL delimiters keep arbitrary paths intact.
    raw = subprocess.check_output(["git", "diff", "--raw", "-z", "--no-renames", *span, "--"])
    fields = raw.split(b"\0")
    if not raw or fields.pop() or len(fields) % 2:
        return None
    for metadata, path in zip(fields[::2], fields[1::2]):
        old, new = metadata[1:].split()[:2]
        if not {old, new} <= {b"000000", b"100644"}:
            return None
        if path not in ROOT_DOCS and not (path.startswith(DOC_DIRS) and path.endswith(b".md")):
            return None
    return span


if __name__ == "__main__":
    try:
        span = docs_range(*sys.argv[1:])
    except subprocess.CalledProcessError:
        print("Cannot determine changes. Running full CI.", file=sys.stderr)
        span = None
    if span:
        # stdout feeds GITHUB_OUTPUT. Keep all diff diagnostics on stderr.
        check = subprocess.run(["git", "diff", "--check", *span, "--"], stdout=sys.stderr)
        if check.returncode:
            sys.exit(check.returncode)
    print("docs_only=true" if span else "docs_only=false")
