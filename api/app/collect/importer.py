"""Import the checked requirement files into the catalogue.

    python -m app.collect.importer [--prune] [api/data/requirements/<school>.json ...]
    python -m app.collect.importer --materials-only [api/data/requirements/<school>.json ...]

--prune also removes the programs an earlier import wrote that a file no longer lists (CRICOS rows
and rows a portfolio names are kept).

--materials-only writes nothing but the application materials (`app.collect.materials`) of programs
the catalogue already holds: no program, source, version, requirement value or deadline is touched,
so it can follow a material extraction without re-importing a school.

Only fields whose quote passed `verify` (`check == "ok"`) and whose summary the faithfulness check did
not find unfaithful (`verify.usable`) are written. A program with no verified quote at all is skipped, so an empty collection never blanks a row another source describes. When a program has
verified values, its requirement columns (English, marks, prerequisites) are replaced as one set, so
every value on the row comes from the same collection; the academic summary and the deadlines are part
of that set. Deadlines are compared with what is stored and rewritten only when they differ, so a rerun
over the same files writes nothing. A program is `机器核对` when every field it
reports is usable, otherwise `待核验`. A program whose quotes passed but whose summaries were all
downgraded is still written: its values become unknown, so a summary found unfaithful after an earlier
import leaves the catalogue. Nothing here sets `verified_at`: the page source stays `待核验` until
a person confirms it (openspec source-verification), and its snapshot version stays `pending_review`.
A confirmation is withdrawn (the date cleared) when what the page serves changes: a different snapshot,
or a different value read from the same one.

A program's `materials` block is written the same way: the entries whose quote passed, compared
with what is stored and rewritten only when they differ. A program without a block, or whose block
holds only refusals, has `materials_snapshot_sha256` NULL: not extracted, which is not "asks for
nothing". A block that is withdrawn or holds only refusals also removes what an earlier import wrote. Materials are machine-checked quotes like everything else here; writing them neither sets
nor clears a page's `verified_at`, which is about the values a person reviewed.

Australian programs land on their CRICOS row (`cricos-<code>`); everything else gets
`<school_key>-<program slug>`, under a university row named from `_schools.json`. Each program page
becomes one `Source`, and each distinct snapshot of it one `SourceVersion` whose `body_text` holds the
verified quotes (the full page stays in the local snapshot store, which is not published).
"""

import json
import re
import sys
import unicodedata
import uuid
from datetime import date, datetime
from decimal import Decimal
from pathlib import Path
from urllib.parse import urlsplit

from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from app.collect import materials
from app.collect.fields import study_area_from_name
from app.collect.snapshot import SNAPSHOT_ROOT
from app.collect.verify import LIST_FIELDS, MACHINE_CHECKED, program_status, usable
from app.models.program import Program, ProgramDeadline, ProgramMaterial, ProgramPrerequisite, University
from app.models.source import Source, SourceStatus, SourceVersion

DATA_DIR = Path(__file__).resolve().parents[2] / "data" / "requirements"
SCHOOLS_FILE = DATA_DIR / "_schools.json"
SOURCE_NAMESPACE = uuid.UUID("6f2b7a1e-0c55-4c1f-9d7a-2e3b0f6c8a41")

COUNTRY_ZH = {
    "Australia": "澳大利亚", "Hong Kong SAR": "中国香港", "Singapore": "新加坡", "United Kingdom": "英国",
    "United States": "美国", "Canada": "加拿大", "New Zealand": "新西兰", "Japan": "日本",
    "South Korea": "韩国", "Malaysia": "马来西亚", "Macau SAR": "中国澳门",
    "Germany": "德国", "Netherlands": "荷兰", "Switzerland": "瑞士", "France": "法国", "Belgium": "比利时",
    "Sweden": "瑞典", "Italy": "意大利", "Spain": "西班牙", "Ireland": "爱尔兰", "Denmark": "丹麦",
    "Norway": "挪威", "Austria": "奥地利", "Finland": "芬兰", "Portugal": "葡萄牙", "Czechia": "捷克",
    "Poland": "波兰", "United Arab Emirates": "阿联酋", "Saudi Arabia": "沙特阿拉伯", "Qatar": "卡塔尔",
}


def slugify(text: str, limit: int) -> str:
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")[:limit].strip("-")


def program_id_for(school_key: str, program: dict) -> str:
    if program.get("cricos_code"):
        return f"cricos-{program['cricos_code']}"
    # 64 characters at most, and stable for one program: the slug of its name, then a short hash of
    # its url and full name, so two programs with one name (a part-time variant) and two variants on
    # one page whose names differ past the slug's length (45 vs 65 credits) all stay apart.
    digest = uuid.uuid5(SOURCE_NAMESPACE, f"{program['url']}\n{program['name']}").hex[:6]
    return f"{slugify(school_key, 24)}-{slugify(program['name'], 32)}-{digest}"


def source_id_for(url: str) -> str:
    return str(uuid.uuid5(SOURCE_NAMESPACE, url))


def passed(item: dict) -> bool:
    return item.get("check") == "ok"


def english_text(fields: dict) -> str | None:
    """IELTS and TOEFL minimums in one line the interface can parse (`IELTS 6.5…`).

    A TOEFL minimum on the 1-6 scale ETS introduced in January 2026 (`scale: "iBT 1-6"`) says so, or
    `TOEFL iBT 4.5` would read as a score out of 120.

    A score the page only recommends ("we recommend at least 7.5", "preferred") is not a minimum, and
    the interface compares any `IELTS <n>` it finds against the applicant's score. So a recommended
    score is written in words outside that form (`建议雅思 7.5（非最低要求）`): it is shown, never
    compared.
    """
    parts = []
    for test, label, word, form in (("ielts", "IELTS", "雅思", "{:.1f}"), ("toefl", "TOEFL iBT", "托福", "{:g}")):
        item = fields.get(test)
        if item and usable(item) and item.get("overall") is not None:
            if item.get("recommended"):
                text = f"建议{word} {form.format(item['overall'])}"
            else:
                text = f"{label} {form.format(item['overall'])}"
            if item.get("min_band") is not None:
                text += f"，单项不低于 {form.format(item['min_band'])}"
            if test == "toefl" and item.get("scale") == "iBT 1-6":
                text += "（新版 1–6 分制）"
            if item.get("recommended"):
                text += "（非最低要求）"
            parts.append(text)
    return "；".join(parts) or None


def quote_lines(fields: dict) -> list[str]:
    """The verified quotes, one entry each; a quote from a shared page names that page."""
    lines = []
    for name, field in fields.items():
        for item in field if name in LIST_FIELDS else [field]:
            if passed(item):
                line = f"[{name}] {item['quote']}"
                if item.get("source_sha256"):
                    line += f" (出处: {item.get('source_url') or 'sha256 ' + item['source_sha256']})"
                lines.append(line)
    return lines


def verified_quotes(fields: dict) -> str:
    """The verified quotes, one per line."""
    return "\n".join(quote_lines(fields))


def page_bodies(programs: list[dict]) -> dict[str, str | None]:
    """Each page's `body_text`: the verified quotes of every program the file lists on it, in file order.

    One page can carry several programs (62 urls, 2026-10-30) and one version stores one body, so it holds
    all of theirs; built from the whole file, a rerun writes the same text whatever the order.
    """
    merged: dict[str, list[str]] = {}
    for program in programs:
        lines = merged.setdefault(program["url"], [])
        for line in quote_lines(program.get("fields", {})):
            if line not in lines:
                lines.append(line)
    return {url: "\n".join(lines) or None for url, lines in merged.items()}


def academic_text(fields: dict) -> str | None:
    """The collector's summary of the academic requirement, when its quote passed; otherwise unknown."""
    item = fields.get("academic")
    if item and usable(item):
        return (item.get("text") or "").strip() or None
    return None


def academic_source(fields: dict, program_url: str) -> str | None:
    """The page the academic requirement's quote is on, when there is a requirement to cite."""
    if academic_text(fields) is None:
        return None
    return fields["academic"].get("source_url") or program_url


def deadline_rows(pid: str, program_url: str, fields: dict) -> list[dict]:
    """The verified deadlines, in the file's order, as `program_deadlines` rows.

    The id is the program and the position, like a prerequisite's: one page can list the same round
    and date twice, so the content alone does not name a row. `source_url` is the page the quote is on.
    """
    rows = []
    for item in fields.get("deadlines", []):
        if not usable(item):
            continue
        index = len(rows)
        rows.append({
            "id": str(uuid.uuid5(SOURCE_NAMESPACE, f"{pid}#deadline#{index}")),
            "program_id": pid,
            "label": (item.get("label") or "").strip() or None,
            "deadline": date.fromisoformat(item["date"]),
            "quote": item["quote"],
            "source_url": item.get("source_url") or program_url,
            "sort_order": index,
        })
    return rows


def _sync_deadlines(session: Session, pid: str, wanted: list[dict]) -> bool:
    """Make the program's deadlines `wanted`, writing only when they differ (openspec requirement-dates D5).

    True when it wrote."""
    columns = ("id", "label", "deadline", "quote", "source_url", "sort_order")
    stored = session.scalars(select(ProgramDeadline).where(ProgramDeadline.program_id == pid)
                             .order_by(ProgramDeadline.sort_order)).all()
    if [tuple(getattr(row, c) for c in columns) for row in stored] == [tuple(row[c] for c in columns) for row in wanted]:
        return False
    session.execute(delete(ProgramDeadline).where(ProgramDeadline.program_id == pid))
    session.flush()
    for row in wanted:
        session.add(ProgramDeadline(**row))
    return True


def material_rows(pid: str, program_url: str, program: dict) -> list[dict]:
    """The material entries that passed, in the file's order, as `program_materials` rows.

    The id is the program and the position, like a deadline's. `source_url` is the page the quote is on.
    """
    items = materials.accepted_items(program)
    return [{
        "id": str(uuid.uuid5(SOURCE_NAMESPACE, f"{pid}#material#{index}")),
        "program_id": pid,
        "key": key,
        "type": item["type"],
        "count": item.get("count"),
        "note": (item.get("note") or "").strip() or None,
        "quote": item["quote"],
        "source_url": item.get("source_url") or program_url,
        "sort_order": index,
    } for index, (item, key) in enumerate(zip(items, materials.keys_for(items)))]


def materials_snapshot(program: dict) -> str | None:
    """The snapshot the program's materials were read from; None when they are not extracted."""
    if not materials.extracted(program):
        return None
    return materials.block_of(program).get("snapshot_sha256") or program["snapshot_sha256"]


def _sync_materials(session: Session, row: Program, program: dict) -> bool:
    """Make the catalogue's materials for this program what the file says, writing only when they
    differ. True when it wrote.

    A file with no block says nothing about materials, and leaves what is stored alone: materials are
    extracted in their own pass, and a file from before that pass must not blank them. A file whose
    block is withdrawn, or holds refusals only, does say something: the program is not extracted. What
    an earlier import wrote for it is removed, so the catalogue never keeps a reading the file took back.
    """
    if materials.says_not_extracted(program):
        had_rows = session.scalar(select(func.count()).select_from(ProgramMaterial)
                                  .where(ProgramMaterial.program_id == row.id))
        if row.materials_snapshot_sha256 is None and not had_rows and row.materials_unread is None:
            return False
        if had_rows:
            session.execute(delete(ProgramMaterial).where(ProgramMaterial.program_id == row.id))
        row.materials_snapshot_sha256 = None
        row.materials_unread = None
        return True
    if not materials.extracted(program):
        return False
    wanted = material_rows(row.id, program["url"], program)
    columns = ("id", "key", "type", "count", "note", "quote", "source_url", "sort_order")
    stored = session.scalars(select(ProgramMaterial).where(ProgramMaterial.program_id == row.id)
                             .order_by(ProgramMaterial.sort_order)).all()
    sha = materials_snapshot(program)
    unread = materials.block_of(program).get("unread") or None
    same_rows = [tuple(getattr(r, c) for c in columns) for r in stored] == [tuple(r[c] for c in columns) for r in wanted]
    if same_rows and row.materials_snapshot_sha256 == sha and row.materials_unread == unread:
        return False
    if not same_rows:
        if stored:
            session.execute(delete(ProgramMaterial).where(ProgramMaterial.program_id == row.id))
            session.flush()
        for values in wanted:
            session.add(ProgramMaterial(**values))
    if row.materials_snapshot_sha256 != sha:
        row.materials_snapshot_sha256 = sha
    if row.materials_unread != unread:
        row.materials_unread = unread
    return True


def import_materials(session: Session, data: dict, schools: dict[str, dict]) -> dict:
    """Write only the materials of this file's programs, for the programs the catalogue already holds."""
    key = data["school_key"]
    programs, _skipped = _importable(data, schools.get(key))
    report = {"school": key, "materials_written": 0, "materials_unchanged": 0, "materials_withdrawn": 0,
              "not_extracted": 0, "not_in_catalogue": 0}
    for program in programs:
        if materials.block_of(program) is None:
            report["not_extracted"] += 1
            continue
        row = session.get(Program, program_id_for(key, program))
        if row is None:
            report["not_in_catalogue"] += 1
            continue
        wrote = _sync_materials(session, row, program)
        if not materials.extracted(program):
            # Withdrawn or refused whole: counted as withdrawn when the catalogue held something for it.
            report["materials_withdrawn" if wrote else "not_extracted"] += 1
        else:
            report["materials_written" if wrote else "materials_unchanged"] += 1
    session.commit()
    return report


def _same(stored, new) -> bool:
    """Whether a column already holds `new`. A mark read from JSON (80.3) is compared as the decimal the
    column stores (80.30), so an unchanged re-import does not count as a change."""
    if isinstance(stored, Decimal) and isinstance(new, (int, float)) and not isinstance(new, bool):
        return stored == Decimal(str(new))
    return stored == new


def has_verified_value(fields: dict) -> bool:
    """Whether any quote passed: the collection found something, even if no summary is usable."""
    return any(passed(item) for name, field in fields.items() for item in (field if name in LIST_FIELDS else [field]))


def _university(session: Session, data: dict, school: dict | None, program_ids: list[str]) -> str | None:
    """The university row for this school; Australian ones already exist from the CRICOS seed.

    None for an Australian school none of whose courses is in the catalogue: its row is the CRICOS one,
    found through a course, and making one from the file key would put the school in the library twice
    (eleven such empty rows in production, 2026-10-30).
    """
    existing = session.scalars(select(Program.university_id).where(Program.id.in_(program_ids))).first()
    if existing is None and (school or {}).get("cricos_institution"):
        return None
    key = existing or data["school_key"]
    row = session.get(University, key)
    if row is not None and row.country in COUNTRY_ZH:
        # Rows written before the European and Middle Eastern names were mapped carry the English name.
        row.country = COUNTRY_ZH[row.country]
    if existing:
        return existing
    if row is None:
        listing = (data.get("listing_urls") or [None])[0]
        session.add(University(
            id=key,
            name=(school or {}).get("name_zh") or data["school_name_en"],
            name_en=data["school_name_en"],
            country=COUNTRY_ZH.get(data.get("country") or "", (school or {}).get("country") or "未知")[:32],
            official_url=f"{urlsplit(listing).scheme}://{urlsplit(listing).netloc}/" if listing else None,
        ))
        session.flush()
    return key


def _snapshot_meta(school_key: str, sha: str, root: Path) -> dict:
    path = root / school_key / f"{sha}.json"
    return json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}


def _importable(data: dict, school: dict | None) -> tuple[list[dict], int]:
    """The file's programs the importer may write, and how many it leaves out.

    An Australian school's programs are its CRICOS catalogue rows: a course without its CRICOS code
    has no row to land on, and writing it anyway made a second row for the school (named from its
    school key) or a second row for a course the catalogue already lists (review of PR #51).
    """
    programs = data.get("programs", [])
    if not (school or {}).get("cricos_institution"):
        return programs, 0
    kept = [p for p in programs if p.get("cricos_code")]
    return kept, len(programs) - len(kept)


def import_school(session: Session, data: dict, schools: dict[str, dict], root: Path = SNAPSHOT_ROOT) -> dict:
    key = data["school_key"]
    programs, skipped = _importable(data, schools.get(key))
    report = {"school": key, "programs_added": 0, "programs_updated": 0}
    if skipped:
        report["skipped_without_cricos_code"] = skipped
        if not programs:
            return report  # every course lacks its code: no row to find the school by, none to make
    ids = [program_id_for(key, p) for p in programs]
    university_id = _university(session, data, schools.get(key), ids)
    if university_id is None:
        return {**report, "no_catalogue_row": len(programs)}
    added = updated = 0
    bodies = page_bodies(programs)
    for program, pid in zip(programs, ids):
        fields = program.get("fields", {})
        if not has_verified_value(fields):
            # Nothing usable was collected (a blocked site, an empty page): the row keeps whatever
            # another source says about it, rather than being blanked by an empty collection.
            existing = session.get(Program, pid)
            if existing is not None:
                _sync_materials(session, existing, program)  # materials are read in their own pass
            continue
        meta = _snapshot_meta(key, program["snapshot_sha256"], root)

        # Locked until this school's import commits, so an admin's confirmation (which locks the same
        # row, openspec source-verification) cannot land between the check below and the new version.
        locked = select(Source).with_for_update().execution_options(populate_existing=True)
        source = session.scalar(locked.where(Source.id == source_id_for(program["url"]))) or session.scalar(
            locked.where(Source.url == program["url"]))
        if source is None:
            source = Source(
                id=source_id_for(program["url"]), url=program["url"], title=program["name"],
                publisher=university_id, domain=urlsplit(program["url"]).netloc,
                status=SourceStatus.UNVERIFIED, verified_at=None,
            )
            session.add(source)
            session.flush()
        # The latest version is the snapshot the catalogue's values come from. A page that went back to an
        # older snapshot gets that snapshot as a new latest version, rather than keeping a newer one's quotes.
        latest = session.scalar(select(SourceVersion).where(SourceVersion.source_id == source.id)
                                .order_by(SourceVersion.version_no.desc()).limit(1))
        new_snapshot = latest is None or latest.content_sha256 != program["snapshot_sha256"]
        changed = new_snapshot
        if not new_snapshot and latest.body_text != bodies[program["url"]]:
            # The same snapshot read again (a better extraction): the quotes shown with the values follow.
            latest.body_text = bodies[program["url"]]
            changed = True
        if new_snapshot:
            if source.status != SourceStatus.UNVERIFIED or source.verified_at is not None:
                # A person verified an older version of this page; the new content is not covered by
                # that review, so the page goes back to unverified until someone looks again.
                source.status, source.verified_at = SourceStatus.UNVERIFIED, None
            number = (session.scalar(select(func.max(SourceVersion.version_no)).where(SourceVersion.source_id == source.id)) or 0) + 1
            fetched = meta.get("fetched_at") or program.get("fetched_at")
            session.add(SourceVersion(
                id=str(uuid.uuid4()), source_id=source.id, version_no=number,
                requested_url=meta.get("requested_url", program["url"]), final_url=meta.get("final_url"),
                fetched_at=datetime.fromisoformat(fetched) if fetched else None,
                content_type=meta.get("content_type"), content_sha256=program["snapshot_sha256"],
                body_text=bodies[program["url"]],
            ))

        china = fields.get("china_requirement") or {}
        china_ok = usable(china) if china else False
        values = {
            "english_requirement": english_text(fields),
            "minimum_mark": china.get("min_mark_211") if china_ok else None,
            "non_211_minimum_mark": china.get("min_mark_other") if china_ok else None,
            "academic_requirement": academic_text(fields),
            "academic_source_url": academic_source(fields, program["url"]),
            "source_id": source.id,
            "data_status": MACHINE_CHECKED if program_status(program) == MACHINE_CHECKED else "待核验",
        }
        row = session.get(Program, pid)
        if row is None:
            if program.get("cricos_code"):
                continue  # an Australian course the catalogue does not carry: nothing to attach it to
            row = Program(id=pid, university_id=university_id, name=program["name"], name_en=program["name"],
                          degree_level="授课型硕士", field=study_area_from_name(program["name"]), **values)
            session.add(row)
            added += 1
            changed = True
        else:
            for column, value in values.items():
                # Set only what differs: a float mark set onto its equal decimal would still be an UPDATE.
                if not _same(getattr(row, column), value):
                    changed = True
                    setattr(row, column, value)
            # A row that already has a study area keeps it: a CRICOS row's comes from the official field.
            if row.field is None:
                row.field = study_area_from_name(row.name_en or row.name)
            updated += 1
        session.flush()

        prerequisites = [item["text"] if item.get("text") else item["quote"]
                         for item in fields.get("prerequisites", []) if usable(item)]
        stored = session.execute(select(ProgramPrerequisite.id, ProgramPrerequisite.label)
                                 .where(ProgramPrerequisite.program_id == pid)
                                 .order_by(ProgramPrerequisite.sort_order)).all()
        # A program id can be 64 characters, so a suffixed id would be cut back onto its neighbour.
        wanted = [(str(uuid.uuid5(SOURCE_NAMESPACE, f"{pid}#prerequisite#{index}")), label)
                  for index, label in enumerate(prerequisites)]
        if [tuple(row) for row in stored] != wanted:
            changed = True
            session.execute(delete(ProgramPrerequisite).where(ProgramPrerequisite.program_id == pid))
            for index, (prerequisite_id, label) in enumerate(wanted):
                session.add(ProgramPrerequisite(id=prerequisite_id, program_id=pid, label=label,
                                                category="collected", sort_order=index))
        changed = _sync_deadlines(session, pid, deadline_rows(pid, program["url"], fields)) or changed
        # Not part of `changed`: a material is not among the values a person's confirmation covered.
        _sync_materials(session, row, program)
        if changed and source.verified_at is not None:
            # A person confirmed what this page served; a value read again from the same snapshot (a
            # better extraction) is not covered by that confirmation either.
            source.status, source.verified_at = SourceStatus.UNVERIFIED, None
    session.commit()
    return {**report, "programs_added": added, "programs_updated": updated}


def load_schools(path: Path = SCHOOLS_FILE) -> dict[str, dict]:
    return {row["school_key"]: row for row in json.loads(path.read_text(encoding="utf-8"))}


def requirement_files(directory: Path = DATA_DIR) -> list[Path]:
    return sorted(p for p in directory.glob("*.json") if not p.name.startswith("_"))


def prune_school(session: Session, data: dict, schools: dict[str, dict]) -> dict:
    """Remove the programs an earlier import wrote for this school that its file no longer lists.

    Only rows the importer owns are touched: a CRICOS catalogue row (`cricos-…`) stays, whatever
    the file says. A row someone's portfolio names stays too (`applications.program_id` is
    RESTRICT, and a portfolio should not lose a choice silently); it is reported instead.
    """
    from app.models.application import Application

    key = data["school_key"]
    programs, skipped = _importable(data, schools.get(key))
    ids = {program_id_for(key, p) for p in programs}
    if skipped and not ids:
        return {"school": key, "pruned": 0, "kept_in_portfolios": []}  # no CRICOS row to find the school by
    university_id = _university(session, data, schools.get(key), sorted(ids))
    if university_id is None:
        return {"school": key, "pruned": 0, "kept_in_portfolios": []}
    stale = [pid for pid in session.scalars(select(Program.id).where(Program.university_id == university_id))
             if not pid.startswith("cricos-") and pid not in ids]
    held = set(session.scalars(select(Application.program_id).where(Application.program_id.in_(stale)))) if stale else set()
    removable = [pid for pid in stale if pid not in held]
    if removable:
        session.execute(delete(ProgramPrerequisite).where(ProgramPrerequisite.program_id.in_(removable)))
        session.execute(delete(ProgramDeadline).where(ProgramDeadline.program_id.in_(removable)))
        session.execute(delete(ProgramMaterial).where(ProgramMaterial.program_id.in_(removable)))
        session.execute(delete(Program).where(Program.id.in_(removable)))
    session.commit()
    return {"school": key, "pruned": len(removable), "kept_in_portfolios": sorted(held)}


def main(argv: list[str]) -> int:
    from app.db import SessionLocal

    prune = "--prune" in argv
    materials_only = "--materials-only" in argv
    if prune and materials_only:
        print(json.dumps({"error": "--prune and --materials-only do not go together"}))
        return 2
    paths = [Path(a) for a in argv if a not in ("--prune", "--materials-only")] or requirement_files()
    schools = load_schools()
    failed = 0
    with SessionLocal() as session:
        for path in paths:
            try:
                data = json.loads(path.read_text(encoding="utf-8"))
                if materials_only:
                    result = import_materials(session, data, schools)
                else:
                    result = import_school(session, data, schools)
                if prune:
                    result.update(prune_school(session, data, schools))
            except Exception as error:  # noqa: BLE001 - one bad file must not stop the others
                session.rollback()
                failed += 1
                result = {"school": path.stem, "error": str(error).splitlines()[0][:300]}
            print(json.dumps(result, ensure_ascii=False))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
