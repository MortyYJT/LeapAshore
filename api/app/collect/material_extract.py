"""The command line of a material extraction (`docs/product/PRD-multi-device.md`, 3.7).

    python -m app.collect.material_extract targets --school <school_key>... [--pending]
    python -m app.collect.material_extract targets --program <program_id>...
    python -m app.collect.material_extract text <program_id> [--school <school_key>] [--full | --lines A:B]
    python -m app.collect.material_extract accept <program_id> --json <file|-> [--school <school_key>]
                                                  [--extractor NAME] [--dry-run]
    python -m app.collect.material_extract withdraw <program_id> --reason "…" [--school <school_key>]
    python -m app.collect.material_extract status [--school <school_key>...]

No model is called here and no site is fetched. Whoever reads the page (an agent, a person) uses
`targets` to see which programs to read and the snapshot each was checked against, `text` to read one
program's stored page, and `accept` to hand in what the page asks for. `accept` checks every entry
(`app.collect.materials`: the fixed type list, the quote verbatim in the snapshot, a stated count
inside the quote), writes the entries that pass into the school's requirement file and reports the
others with the reason. It never edits a value: an entry is kept as given or refused whole.

Programs are named by their catalogue id (`app.collect.importer.program_id_for`). Snapshot texts are
read from `api/var/snapshots/<school_key>/<sha256>.txt`, or from the store `LEAPASHORE_SNAPSHOT_ROOT`
names.

`accept` takes a JSON object:

    {"snapshot_sha256": "<the sha256 `targets` printed for the program>",
     "materials": [{"type": "recommendation", "count": 2, "note": "…", "quote": "…"}]}

`materials: []` says the page was read and lists no material. Handing a program in again replaces
what was written for it. `withdraw` takes a reading back (a page that turned out to be a cookie wall,
a wrong `[]`): the program is not extracted again, and the next import removes it from the catalogue.

Writers of one requirement file take turns on a lock kept outside the data directory, and the file is
replaced in one step, so a reader never sees half a file and two extractors working on one school do
not overwrite each other.
"""

import argparse
import fcntl
import hashlib
import json
import os
import re
import sys
import tempfile
from contextlib import contextmanager
from datetime import date
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urldefrag, urljoin, urlsplit

from app.collect import materials
from app.collect.fields import study_area_from_name
from app.collect.importer import program_id_for
from app.collect.snapshot import SNAPSHOT_ROOT
from app.collect.text import normalize
from app.collect.verify import SHA

DATA_DIR = Path(__file__).resolve().parents[2] / "data" / "requirements"
DEFAULT_EXTRACTOR = "agent"
# A page longer than this is printed as the lines around material words unless `--full` is given.
EXCERPT_OVER = 60_000
CONTEXT_LINES = 4
KEYWORDS = (
    "document", "material", "transcript", "reference", "referee", "recommend", "letter", "statement",
    "essay", "cv", "curriculum vitae", "resume", "résumé", "portfolio", "writing sample", "gre", "gmat",
    "ielts", "toefl", "certificate", "upload", "submit", "supporting", "how to apply", "checklist",
    "proof of", "passport", "application form", "research proposal", "interview",
)


class Refused(Exception):
    """A request this tool cannot carry out, with the reason."""


def requirement_files(data_dir: Path, schools: list[str] | None = None) -> list[Path]:
    if schools:
        missing = [key for key in schools if not (data_dir / f"{key}.json").exists()]
        if missing:
            raise Refused(f"no requirement file for {', '.join(missing)}")
        return [data_dir / f"{key}.json" for key in schools]
    return sorted(path for path in data_dir.glob("*.json") if not path.name.startswith("_"))


def _text_path(root: Path, school_key: str, sha: str) -> Path:
    return root / school_key / f"{sha}.txt"


def target_of(school_key: str, program: dict, root: Path) -> dict:
    """One program as `targets` lists it: its id, its page, the snapshot to read, and what is on file."""
    path = _text_path(root, school_key, program["snapshot_sha256"])
    block = materials.block_of(program)
    return {
        "program_id": program_id_for(school_key, program),
        "school_key": school_key,
        "name": program["name"],
        "url": program["url"],
        "snapshot_sha256": program["snapshot_sha256"],
        "snapshot": "ok" if path.exists() else "missing",
        "chars": path.stat().st_size if path.exists() else None,
        "extracted": materials.extracted(program),
        "entries": len(materials.accepted_items(program)) if block else None,
    }


def targets(data_dir: Path, root: Path, schools: list[str] | None = None, program_ids: list[str] | None = None,
            pending: bool = False) -> list[dict]:
    """The programs to read. With ids, those programs in the order given; otherwise every program of
    the schools named. `pending` leaves out the ones already extracted."""
    wanted = list(dict.fromkeys(program_ids or []))
    found: dict[str, dict] = {}
    rows: list[dict] = []
    for path in requirement_files(data_dir, schools if not wanted or schools else None):
        data = json.loads(path.read_text(encoding="utf-8"))
        for program in data.get("programs", []):
            row = target_of(data["school_key"], program, root)
            if wanted:
                if row["program_id"] in wanted:
                    found.setdefault(row["program_id"], row)
            else:
                rows.append(row)
    if wanted:
        rows = [found.get(pid) or {"program_id": pid, "error": "not in any requirement file"} for pid in wanted]
    if pending:
        rows = [row for row in rows if not row.get("extracted")]
    return rows


# ---- #111: the popular majors of top schools, and the pages a program page points to ---------------------

# Popular with Chinese applicants (MortyYJT, 2026-12-02): computing and data, business and finance, and
# electrical / electronic engineering, by the study-area rules the catalogue already files programs with.
HOT_AREAS = ("计算机与数据", "商科与金融")
HOT_NAME = re.compile(r"electric|electronic", re.IGNORECASE)


def _qs(value) -> int | None:
    found = re.match(r"=?(\d+)$", str(value or "").strip())
    return int(found.group(1)) if found else None


def hot(program_name: str) -> bool:
    return study_area_from_name(program_name) in HOT_AREAS or bool(HOT_NAME.search(program_name or ""))


def hot_targets(data_dir: Path, root: Path, qs_max: int = 200, pending: bool = False) -> list[dict]:
    """Programs in a popular major at a school ranked `qs_max` or better in QS (a band such as 201-250
    or no rank is left out). The schools in `_schools.json` order, programs in file order."""
    schools = json.loads((data_dir / "_schools.json").read_text(encoding="utf-8"))
    keys = [school["school_key"] for school in schools
            if (rank := _qs(school.get("qs_rank"))) is not None and rank <= qs_max
            and (data_dir / f"{school['school_key']}.json").exists()]
    rows = [row for row in targets(data_dir, root, keys) if hot(row["name"])] if keys else []
    return [row for row in rows if not row.get("extracted")] if pending else rows


# Words in a link that point at a program's documents: its text or its address.
DOCUMENT_LINK = re.compile(
    r"document|supporting (?:doc|material|info)|how to apply|how-to-apply|apply now|application (?:requirement|checklist|material|guide)"
    r"|checklist|required material|what you need|\.pdf\b", re.IGNORECASE)


class _Anchors(HTMLParser):
    def __init__(self) -> None:
        super().__init__()
        self.found: list[tuple[str, str]] = []
        self._href: str | None = None
        self._text: list[str] = []

    base: str | None = None

    def handle_starttag(self, tag, attrs):
        if tag == "base" and self.base is None and dict(attrs).get("href"):
            self.base = dict(attrs)["href"]
        if tag == "a":
            self._href, self._text = dict(attrs).get("href"), []

    def handle_data(self, data):
        if self._href is not None:
            self._text.append(data)

    def handle_endtag(self, tag):
        if tag == "a" and self._href is not None:
            self.found.append((self._href, " ".join("".join(self._text).split())))
            self._href = None


def links(data_dir: Path, root: Path, program_id: str, school: str | None = None) -> list[dict]:
    """The links on a program's stored page that look like they lead to its documents (rule 6 of the
    brief): each once, resolved against the page's address. To be fetched with `app.collect.snapshot`."""
    _path, data, index = locate(data_dir, program_id, school)
    program = data["programs"][index]
    page = root / data["school_key"] / f"{program['snapshot_sha256']}.html"
    if not page.exists():
        raise Refused(f"no stored HTML for {program_id}: its snapshot holds text only")
    parser = _Anchors()
    parser.feed(page.read_text(encoding="utf-8", errors="replace"))
    # Links resolve against where the page ended up (a redirect may add a trailing slash), and its <base>.
    meta = root / data["school_key"] / f"{program['snapshot_sha256']}.json"
    landed = (json.loads(meta.read_text(encoding="utf-8")).get("final_url") if meta.exists() else None) or program["url"]
    base = urljoin(landed, parser.base) if parser.base else landed
    rows, seen = [], set()
    for href, text in parser.found:
        # A fragment is a place on the same page: one address per page.
        url = urldefrag(urljoin(base, href.strip())).url
        if urlsplit(url).scheme not in ("http", "https") or url in seen or url == urldefrag(landed).url:
            continue
        if not (DOCUMENT_LINK.search(text) or DOCUMENT_LINK.search(href)):
            continue
        seen.add(url)
        rows.append({"url": url, "text": text, "pdf": urlsplit(url).path.lower().endswith(".pdf")})
    return rows


def locate(data_dir: Path, program_id: str, school: str | None = None) -> tuple[Path, dict, int]:
    """The requirement file, its data and the index of the program with this catalogue id."""
    for path in requirement_files(data_dir, [school] if school else None):
        data = json.loads(path.read_text(encoding="utf-8"))
        for index, program in enumerate(data.get("programs", [])):
            if program_id_for(data["school_key"], program) == program_id:
                return path, data, index
    raise Refused(f"no program {program_id!r} in " + (f"{school}.json" if school else "any requirement file"))


def excerpt(text: str) -> str:
    """The lines around the words a page uses when it lists what to send, with `[...]` between runs."""
    lines = text.split("\n")
    keep = sorted({j for i, line in enumerate(lines) if any(word in line.lower() for word in KEYWORDS)
                   for j in range(max(0, i - CONTEXT_LINES), min(len(lines), i + CONTEXT_LINES + 1))})
    parts, last = [], None
    for i in keep:
        if last is not None and i != last + 1:
            parts.append("[...]")
        parts.append(lines[i])
        last = i
    return "\n".join(parts)


def page_text(data_dir: Path, root: Path, program_id: str, school: str | None = None, *, full: bool = False,
              lines: tuple[int, int] | None = None) -> tuple[dict, str]:
    """One program's header and the text of its snapshot, as stored: a quote is copied from this."""
    _path, data, index = locate(data_dir, program_id, school)
    program = data["programs"][index]
    row = target_of(data["school_key"], program, root)
    path = _text_path(root, data["school_key"], program["snapshot_sha256"])
    if not path.exists():
        raise Refused(f"snapshot text missing: {data['school_key']}/{program['snapshot_sha256']}.txt is not in the snapshot store")
    text = path.read_text(encoding="utf-8")
    # Without `extracted` and `entries`: a labeller reads the page with this command, and must not
    # learn from it what an extractor found.
    header = {**{key: value for key, value in row.items() if key not in ("extracted", "entries")},
              "school": data.get("school_name_en"), "country": data.get("country"), "view": "full"}
    if lines:
        text = "\n".join(text.split("\n")[lines[0] - 1:lines[1]])
        header["view"] = f"lines {lines[0]}:{lines[1]}"
    elif not full and len(text) > EXCERPT_OVER:
        text = excerpt(text)
        header["view"] = (f"excerpt: the page is {row['chars']} characters, so only the lines around material words "
                          "are shown, with [...] between runs; --full or --lines A:B prints the rest")
    return header, text


LOCK_DIR = Path(tempfile.gettempdir()) / "leapashore-material-locks"


@contextmanager
def _locked(path: Path):
    """One writer at a time per requirement file: several extractors may work on one school.

    The lock file is named after the requirement file's path and is never removed. Removing it on
    release would let one waiter lock the removed file while another locks a new one of the same name.
    """
    LOCK_DIR.mkdir(parents=True, exist_ok=True)
    lock = LOCK_DIR / (hashlib.sha256(str(path.resolve()).encode()).hexdigest()[:32] + ".lock")
    with lock.open("a") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(handle, fcntl.LOCK_UN)


def _write(path: Path, data: dict) -> None:
    """Replace the requirement file in one step, in the files' own format, so nobody reads half of it."""
    temporary = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    temporary.write_text(json.dumps(data, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    os.replace(temporary, path)


def judge(submission, program: dict, school_key: str, root: Path) -> tuple[list[dict], list[dict]]:
    """Split a submission's entries into the ones to keep (with `check: ok`) and the refusals.

    Refuses the whole submission when it is not about the snapshot the file cites for the program: the
    reader then read another version of the page, and its quotes would be checked against the wrong text.
    """
    if not isinstance(submission, dict) or not isinstance(submission.get("materials"), list):
        raise Refused('the submission must be an object with a "materials" list')
    sha = submission.get("snapshot_sha256")
    if sha != program["snapshot_sha256"]:
        raise Refused(f"snapshot_sha256 must be {program['snapshot_sha256']} (the snapshot `targets` lists for this "
                      f"program); got {sha!r}")
    cache: dict[str, str | None] = {}

    def text_of(snapshot: str) -> str | None:
        if snapshot not in cache:
            path = _text_path(root, school_key, snapshot)
            cache[snapshot] = normalize(path.read_text(encoding="utf-8")) if path.exists() else None
        return cache[snapshot]

    kept, refused, seen = [], [], {}
    for index, raw in enumerate(submission["materials"]):
        problem = materials.shape_problem(raw)
        item = materials.clean(raw) if isinstance(raw, dict) else raw
        if problem is None:
            source = item.get("source_sha256") or sha
            reasons = materials.check_material(item, text_of(source) if SHA.match(source) else None)
            mark = (item["type"], normalize(item["quote"]))
            if not reasons and mark in seen:
                reasons = [f"same type and quote as entry {seen[mark]}"]
            problem = "; ".join(reasons) or None
        if problem:
            refused.append({"entry": index, "type": raw.get("type") if isinstance(raw, dict) else None, "reason": problem})
            continue
        seen[(item["type"], normalize(item["quote"]))] = index
        if item.get("source_sha256"):
            meta = root / school_key / f"{item['source_sha256']}.json"
            if meta.exists():
                url = json.loads(meta.read_text(encoding="utf-8")).get("final_url")
                if url:
                    item["source_url"] = url
        kept.append({**item, "check": "ok"})
    return kept, refused


UNREAD_MAX = 200


def accept(data_dir: Path, root: Path, program_id: str, submission, *, school: str | None = None,
           extractor: str = DEFAULT_EXTRACTOR, today: date | None = None, dry_run: bool = False,
           unread: str | None = None) -> dict:
    """Check a submission and write what passed into the requirement file. Returns the report.

    `unread`: what of this program's materials could not be read (a linked documents page that refused
    the request, a PDF with no text), in English, one sentence; the catalogue then says the list may be
    incomplete (#111)."""
    if unread is not None and not (0 < len(unread.strip()) <= UNREAD_MAX):
        raise Refused(f"--unread needs a sentence of 1 to {UNREAD_MAX} characters")
    path, _data, _index = locate(data_dir, program_id, school)
    with _locked(path):
        # Read again under the lock: another extractor may have written this file since `locate`.
        data = json.loads(path.read_text(encoding="utf-8"))
        index = next((i for i, p in enumerate(data.get("programs", []))
                      if program_id_for(data["school_key"], p) == program_id), None)
        if index is None:
            raise Refused(f"program {program_id!r} is no longer in {path.name}")
        program = data["programs"][index]
        kept, refused = judge(submission, program, data["school_key"], root)
        block = {
            "snapshot_sha256": program["snapshot_sha256"],
            "extractor": extractor,
            "extracted_at": (today or date.today()).isoformat(),
            "rejected": len(refused),
            "items": kept,
        }
        if unread is not None:
            block["unread"] = " ".join(unread.split())
        previous = materials.block_of(program)
        same = previous is not None and {k: v for k, v in previous.items() if k != "extracted_at"} == {
            k: v for k, v in block.items() if k != "extracted_at"}
        report = {
            "program_id": program_id, "school_key": data["school_key"], "name": program["name"],
            "accepted": len(kept), "rejected": refused,
            "extracted": materials.extracted({"materials": block}),
            "written": False,
        }
        if not report["extracted"]:
            report["note"] = "every entry was refused: the program stays not extracted until an entry passes"
        if same:
            report["note"] = "the file already holds exactly this"
        elif not dry_run:
            program["materials"] = block
            _write(path, data)
            report["written"] = True
        return report


def withdraw(data_dir: Path, program_id: str, reason: str, *, school: str | None = None, today: date | None = None) -> dict:
    """Take a program's reading back: its block says why, lists nothing, and no longer counts as an
    extraction. The next import removes the program's materials from the catalogue."""
    if not reason.strip():
        raise Refused("a withdrawal needs a reason")
    path, _data, _index = locate(data_dir, program_id, school)
    with _locked(path):
        data = json.loads(path.read_text(encoding="utf-8"))
        program = next((p for p in data.get("programs", []) if program_id_for(data["school_key"], p) == program_id), None)
        if program is None:
            raise Refused(f"program {program_id!r} is no longer in {path.name}")
        previous = materials.block_of(program)
        if previous is None:
            raise Refused(f"program {program_id!r} has nothing to withdraw")
        program["materials"] = {
            "snapshot_sha256": previous.get("snapshot_sha256") or program["snapshot_sha256"],
            "withdrawn": reason.strip(), "withdrawn_at": (today or date.today()).isoformat(),
            "rejected": 0, "items": [],
        }
        _write(path, data)
    return {"program_id": program_id, "school_key": data["school_key"], "withdrawn": reason.strip(), "extracted": False}


def status(data_dir: Path, schools: list[str] | None = None) -> dict:
    """How far the extraction has got, counted from the files."""
    programs = extracted = with_entries = entries = refused_only = withdrawn = 0
    by_type: dict[str, int] = {}
    for path in requirement_files(data_dir, schools):
        for program in json.loads(path.read_text(encoding="utf-8")).get("programs", []):
            programs += 1
            block = materials.block_of(program)
            if block is None:
                continue
            if block.get("withdrawn"):
                withdrawn += 1
                continue
            if not materials.extracted(program):
                refused_only += 1
                continue
            extracted += 1
            items = materials.accepted_items(program)
            with_entries += bool(items)
            entries += len(items)
            for item in items:
                by_type[item["type"]] = by_type.get(item["type"], 0) + 1
    return {"programs": programs, "extracted": extracted, "with_entries": with_entries,
            "page_lists_none": extracted - with_entries, "refused_only": refused_only, "withdrawn": withdrawn,
            "entries": entries, "by_type": dict(sorted(by_type.items()))}


def _lines(value: str) -> tuple[int, int]:
    try:
        first, last = (int(part) for part in value.split(":"))
    except ValueError as error:
        raise argparse.ArgumentTypeError("write --lines as A:B, for example 120:180") from error
    if first < 1 or last < first:
        raise argparse.ArgumentTypeError("--lines A:B needs 1 <= A <= B")
    return first, last


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--data-dir", type=Path, default=DATA_DIR, help=argparse.SUPPRESS)
    parser.add_argument("--root", type=Path, default=SNAPSHOT_ROOT, help="the snapshot store (default: LEAPASHORE_SNAPSHOT_ROOT or api/var/snapshots)")
    commands = parser.add_subparsers(dest="command", required=True)

    listing = commands.add_parser("targets", help="list programs to read, one JSON object per line")
    listing.add_argument("--school", action="append", default=[])
    listing.add_argument("--program", action="append", default=[])
    listing.add_argument("--pending", action="store_true", help="only programs not extracted yet")
    listing.add_argument("--hot", action="store_true",
                         help="popular majors (computing, data, business, electrical) of schools ranked --qs-max or better")
    listing.add_argument("--qs-max", type=int, default=200)

    linking = commands.add_parser("links", help="the links on a program's page that look like its documents")
    linking.add_argument("program_id")
    linking.add_argument("--school")

    reading = commands.add_parser("text", help="print one program's stored page text")
    reading.add_argument("program_id")
    reading.add_argument("--school")
    view = reading.add_mutually_exclusive_group()
    view.add_argument("--full", action="store_true", help="the whole text, however long")
    view.add_argument("--lines", type=_lines, metavar="A:B")

    handing = commands.add_parser("accept", help="check a submission and write what passes")
    handing.add_argument("program_id")
    handing.add_argument("--json", required=True, dest="source", help="a file, or - for standard input")
    handing.add_argument("--school")
    handing.add_argument("--extractor", default=DEFAULT_EXTRACTOR)
    handing.add_argument("--dry-run", action="store_true", help="check and report, write nothing")
    handing.add_argument("--unread", help="what of this program's materials could not be read (one sentence)")

    taking_back = commands.add_parser("withdraw", help="take a program's reading back")
    taking_back.add_argument("program_id")
    taking_back.add_argument("--reason", required=True)
    taking_back.add_argument("--school")

    counting = commands.add_parser("status", help="count what the files hold")
    counting.add_argument("--school", action="append", default=[])

    args = parser.parse_args(argv)
    try:
        if args.command == "targets":
            if args.hot:
                rows = hot_targets(args.data_dir, args.root, args.qs_max, args.pending)
            elif not args.school and not args.program:
                parser.error("targets needs --school, --program or --hot")
            else:
                rows = targets(args.data_dir, args.root, args.school or None, args.program or None, args.pending)
            for row in rows:
                print(json.dumps(row, ensure_ascii=False))
        elif args.command == "links":
            for row in links(args.data_dir, args.root, args.program_id, args.school):
                print(json.dumps(row, ensure_ascii=False))
        elif args.command == "text":
            header, text = page_text(args.data_dir, args.root, args.program_id, args.school, full=args.full, lines=args.lines)
            print(json.dumps(header, ensure_ascii=False))
            print("-----")
            print(text)
        elif args.command == "accept":
            raw = sys.stdin.read() if args.source == "-" else Path(args.source).read_text(encoding="utf-8")
            try:
                submission = json.loads(raw)
            except json.JSONDecodeError as error:
                raise Refused(f"the submission is not JSON: {error}") from error
            report = accept(args.data_dir, args.root, args.program_id, submission, school=args.school,
                            extractor=args.extractor, dry_run=args.dry_run, unread=args.unread)
            print(json.dumps(report, ensure_ascii=False, indent=1))
        elif args.command == "withdraw":
            print(json.dumps(withdraw(args.data_dir, args.program_id, args.reason, school=args.school), ensure_ascii=False, indent=1))
        else:
            print(json.dumps(status(args.data_dir, args.school or None), ensure_ascii=False, indent=1))
    except Refused as error:
        print(json.dumps({"refused": str(error)}, ensure_ascii=False))
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main())
