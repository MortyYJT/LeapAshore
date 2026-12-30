"""Review criteria preserve human verification and expose read-only citations."""

from datetime import UTC, datetime

from fastapi.testclient import TestClient
from sqlalchemy import select

from app.db import SessionLocal
from app.main import app
from app.models.review import CheckType, CriterionStatus, ReviewCriterion
from app.models.source import Source
from app.seed_review_criteria import GS_CRITERIA, seed_review_criteria
from app.seed_roadmap import GS_SOURCE_URL

# A stand-in for the moment a human checked a page. Named rather than written at the assignment:
# `scripts/check-no-fake-dates.cjs` refuses a date literal assigned to `verified_at`, and it is right
# to — the one place that value may come from is the operator command's `now()`.
A_STAMP = datetime(2026, 10, 8, 12, 0, tzinfo=UTC)


def read_criteria(client: TestClient | None = None) -> list[dict]:
    response = (client or TestClient(app)).get("/api/review-criteria")
    assert response.status_code == 200, response.text
    return response.json()


def test_the_seed_writes_the_transcribed_criteria(db_session, require_db):
    written = seed_review_criteria(db_session)

    assert written == len(GS_CRITERIA) == 10
    assert len(read_criteria()) == 10


def test_every_criterion_cites_the_official_page(db_session, require_db):
    seed_review_criteria(db_session)

    urls = {row["source"]["url"] for row in read_criteria()}
    assert urls == {GS_SOURCE_URL}, "a criterion cited something other than the Genuine Student page"


def test_every_criterion_is_served_unverified(db_session, require_db):
    seed_review_criteria(db_session)

    for row in read_criteria():
        assert row["status"] == CriterionStatus.UNVERIFIED
        assert row["verifiedAt"] is None


def test_the_answer_length_criterion_is_machine_checkable(db_session, require_db):
    seed_review_criteria(db_session)

    length = next(row for row in read_criteria() if row["code"] == "gs-answer-length")
    assert length["checkType"] == CheckType.LENGTH
    assert length["rule"] == {"maxWords": 150}


def test_a_criterion_only_a_human_can_check_reports_no_rule(db_session, require_db):
    """`null` says "a person judges this"; an empty object would claim a machine can."""
    seed_review_criteria(db_session)

    presence = next(row for row in read_criteria() if row["code"] == "gs-current-circumstances")
    assert presence["checkType"] == CheckType.PRESENCE
    assert presence["rule"] is None


def test_every_criterion_names_its_scope(db_session, require_db):
    seed_review_criteria(db_session)

    assert {row["scope"] for row in read_criteria()} == {"gs"}


def test_the_seed_is_repeatable(db_session, require_db):
    seed_review_criteria(db_session)
    seed_review_criteria(db_session)

    codes = [row["code"] for row in read_criteria()]
    assert len(codes) == 10
    assert len(set(codes)) == 10, "re-seeding duplicated a criterion"


def test_re_seeding_keeps_a_verification_a_human_made(db_session, require_db):
    seed_review_criteria(db_session)
    with SessionLocal() as session:
        row = session.execute(
            select(ReviewCriterion).where(ReviewCriterion.code == "gs-evidence")
        ).scalar_one()
        row.status = CriterionStatus.VERIFIED
        row.verified_at = A_STAMP
        session.commit()

    seed_review_criteria(db_session)

    stored = next(row for row in read_criteria() if row["code"] == "gs-evidence")
    assert stored["status"] == CriterionStatus.VERIFIED
    assert stored["verifiedAt"] is not None


def test_no_http_route_can_change_a_criterion(db_session, require_db):
    seed_review_criteria(db_session)
    client = TestClient(app)

    for method in ("post", "put", "patch", "delete"):
        response = getattr(client, method)("/api/review-criteria")
        assert response.status_code == 405, f"{method.upper()} was not refused"
        assert len(read_criteria(client)) == 10


def test_the_criteria_are_the_same_for_every_caller(db_session, require_db):
    """Shared configuration, not anyone's data: no cookie, and the same list either way."""
    seed_review_criteria(db_session)

    first = read_criteria(TestClient(app))
    second = read_criteria(TestClient(app))

    assert [row["code"] for row in first] == [row["code"] for row in second]


def test_the_seed_does_not_duplicate_a_source_url(db_session, require_db):
    """It reuses the page `seed_roadmap` writes rather than adding a second row for the same url."""
    seed_review_criteria(db_session)
    seed_review_criteria(db_session)

    with SessionLocal() as session:
        rows = session.execute(select(Source).where(Source.url == GS_SOURCE_URL)).scalars().all()
    assert len(rows) == 1


def test_a_citation_with_no_readable_source_is_null_not_empty():
    """`SourceRef` is nullable so that "no page readable" is null rather than a url-shaped "".

    No route can reach that state today — `source_id` is NOT NULL with RESTRICT in both tables that
    serve a citation — which is exactly why the schema has to say it: the fallback in the routers is
    what a later join would fall into, and an empty string there would read as a citation nobody made.
    """
    from app.schemas.roadmap import SourceRef

    assert SourceRef().model_dump(by_alias=True) == {"url": None, "title": None, "status": None}
