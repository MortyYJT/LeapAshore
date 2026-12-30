"""The six transcribed phases mirror the web snapshot. The visa phase is API-only."""

import json
import subprocess
from pathlib import Path

from sqlalchemy import func, select

from app.models.roadmap import MaterialTemplate, RoadmapPhase
from app.seed_roadmap import MATERIALS, PHASES, VISA_MATERIALS, seed_roadmap

PHASE_KEYS = [
    "selection",
    "academic",
    "language",
    "specialized",
    "submission",
    "decision",
    "visa",
]

# tests/ -> api/ -> the repository root, where the guard and the frontend data live.
REPO_ROOT = Path(__file__).resolve().parents[2]
MIRROR_GUARD = REPO_ROOT / "scripts" / "verify-roadmap-mirror.cjs"
SNAPSHOT = REPO_ROOT / "scripts" / "roadmap-definition.snapshot.json"

# The fields scripts/verify-roadmap-mirror.cjs compares, spelled here the way the snapshot and the
# tables spell them. They are duplicated on purpose: a snapshot that renamed a field must fail as a
# changed value rather than as a missing one, and if this list and the guard's ever disagree the
# containerless test below stops finding the field and says so by name.
PHASE_FIELDS = ("key", "title", "subtitle", "offset_days", "sort_order")
MATERIAL_FIELDS = ("key", "phase", "title", "detail", "applies_to", "sort_order")


def test_seed_is_idempotent(db_session, require_db):
    first = seed_roadmap(db_session)
    second = seed_roadmap(db_session)
    assert first[0] == 7 and first[1] > 0
    assert second == (0, 0), "re-running the seed must not duplicate rows"


def test_every_phase_is_present(db_session, require_db):
    seed_roadmap(db_session)
    keys = set(db_session.execute(select(RoadmapPhase.key)).scalars())
    assert set(PHASE_KEYS) <= keys


def test_visa_phase_exists_with_materials(db_session, require_db):
    """The seventh phase is the one the Genuine Student work hangs off."""
    seed_roadmap(db_session)
    assert db_session.get(RoadmapPhase, "visa") is not None
    count = db_session.execute(
        select(func.count()).select_from(MaterialTemplate).where(MaterialTemplate.phase == "visa")
    ).scalar()
    assert count > 0


def test_every_material_points_at_a_real_phase(db_session, require_db):
    seed_roadmap(db_session)
    phase_keys = set(db_session.execute(select(RoadmapPhase.key)).scalars())
    orphans = [
        m.key
        for m in db_session.execute(select(MaterialTemplate)).scalars()
        if m.phase not in phase_keys
    ]
    assert orphans == [], f"materials with an unknown phase: {orphans}"


def test_offsets_are_positive_and_descending(db_session, require_db):
    """Later phases must suggest later dates; a sign error would silently invert the timeline."""
    seed_roadmap(db_session)
    offsets = [
        p.offset_days
        for p in db_session.execute(
            select(RoadmapPhase).order_by(RoadmapPhase.sort_order)
        ).scalars()
    ]
    assert all(o > 0 for o in offsets)
    assert offsets == sorted(offsets, reverse=True)


def test_the_seed_writes_exactly_the_definition_it_carries(db_session, require_db):
    """Every constant in the module reaches a row, and no row exists without one.

    This is what catches a transcription that quietly drops an entry: the frontend holds 31
    materials and the seed must carry all of them, not the 29 the plan's hand count recorded.
    """
    seed_roadmap(db_session)

    stored_phases = set(db_session.execute(select(RoadmapPhase.key)).scalars())
    assert stored_phases == {row["key"] for row in PHASES}

    stored_materials = set(db_session.execute(select(MaterialTemplate.key)).scalars())
    expected = {row["key"] for row in MATERIALS} | {row["key"] for row in VISA_MATERIALS}
    assert stored_materials == expected


def test_only_the_visa_materials_cite_a_source(db_session, require_db):
    """The six transcribed phases are placeholder data with no official page yet.

    Attaching a source to them would claim a citation nobody made.
    """
    seed_roadmap(db_session)
    sourced = {
        m.phase
        for m in db_session.execute(
            select(MaterialTemplate).where(MaterialTemplate.source_id.is_not(None))
        ).scalars()
    }
    assert sourced == {"visa"}


def test_the_constants_match_the_committed_snapshot():
    snapshot = json.loads(SNAPSHOT.read_text(encoding="utf-8"))
    recorded_phases = {row["key"]: row for row in snapshot["phases"]}
    recorded_materials = {row["key"]: row for row in snapshot["materials"]}
    # The visa phase is authored in the seed, so it is the one key the snapshot has never carried.
    carried_phases = {row["key"]: row for row in PHASES if row["key"] != "visa"}
    carried_materials = {row["key"]: row for row in MATERIALS}

    assert len(carried_phases) == len(recorded_phases) == 6
    assert len(carried_materials) == len(recorded_materials) == 31
    for carried, recorded, fields, kind in (
        (carried_phases, recorded_phases, PHASE_FIELDS, "phase"),
        (carried_materials, recorded_materials, MATERIAL_FIELDS, "material"),
    ):
        for key, row in carried.items():
            for field in fields:
                assert row[field] == recorded[key][field], (
                    f"{SNAPSHOT.name}: the {kind} {key}.{field} is {row[field]!r} in "
                    f"app/seed_roadmap.py and {recorded[key][field]!r} in the snapshot"
                )


def test_seeded_values_still_mirror_the_typescript_source(db_session, require_db, tmp_path):
    """Every seeded value must equal the value ``web/lib/roadmap.ts`` carries today.

    Nothing else in the suite ties a stored value to the file the seed was transcribed from, so a
    changed offset, a reworded title or a dropped material used to leave the build green. The
    comparison itself lives in ``scripts/verify-roadmap-mirror.cjs``: it imports the TypeScript
    through Node's own type stripping, so the expected values come from the source of truth rather
    than from a second hand-copied table, and it fails loudly when it finds nothing to compare.

    The dump carries every row the seed writes, including the visa phase and its materials. The
    guard skips those on purpose — they are authored in ``api/app/seed_roadmap.py`` and have no
    counterpart in the TypeScript — and the tests above cover them instead.
    """
    seed_roadmap(db_session)

    dump = {
        "phases": [
            {
                "key": phase.key,
                "title": phase.title,
                "subtitle": phase.subtitle,
                "offset_days": phase.offset_days,
                "sort_order": phase.sort_order,
            }
            for phase in db_session.execute(
                select(RoadmapPhase).order_by(RoadmapPhase.key)
            ).scalars()
        ],
        "materials": [
            {
                "key": material.key,
                "phase": material.phase,
                "title": material.title,
                "detail": material.detail,
                "applies_to": material.applies_to,
                "sort_order": material.sort_order,
            }
            for material in db_session.execute(
                select(MaterialTemplate).order_by(MaterialTemplate.key)
            ).scalars()
        ],
    }
    # Nothing here filters the rows: when the tables are empty the dump is empty and the guard
    # reports that as a failure, so a broken seed can never look like a clean comparison.
    dump_path = tmp_path / "roadmap-from-database.json"
    dump_path.write_text(json.dumps(dump, ensure_ascii=False), encoding="utf-8")

    result = subprocess.run(
        ["node", str(MIRROR_GUARD), str(dump_path)],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
    )
    assert result.returncode == 0, (
        f"{MIRROR_GUARD.name} rejected the seeded values\n"
        f"stdout:\n{result.stdout}\nstderr:\n{result.stderr}"
    )
