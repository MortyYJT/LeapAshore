"""A1. Synthetic school requirement, transcript and two decisions. No provider calls."""
import json

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import delete

from app.agent.tools import get_my_applications
from app.db import SessionLocal
from app.deps import COOKIE_NAME
from app.main import app
from app.models.program import ProgramMaterial
from app.services import application_records as records
from tests.test_application_tools import catalogue, config_of, new_applicant, MATERIAL_SOURCE  # noqa: F401
from tests.test_advisor_application_tools import (
    AIMessage, Proposes, USAGE, ask, errors, events, graph_module, propose, said, service,
)
from tests.test_snapshot_pdf import tiny_pdf

pytestmark = pytest.mark.usefixtures("require_db")
QUESTION = "帮我看看这个项目还缺什么"
TRANSCRIPT = "Monash ENG1005: completed. MAST10007: planned."
GENERAL = "ENG1005: general elective credit only."
EXPLICIT = "Round 1: ENG1005 accepted for this program's mathematics prerequisite."
QUOTE = "FIXTURE Round 1: Provide a transcript and specific recognition of mathematics credit."


@pytest.fixture
def case(catalogue, tmp_path, monkeypatch):
    monkeypatch.setattr("app.config.settings.document_storage_root", tmp_path)
    pid = catalogue["first"]
    owner = new_applicant([pid])
    key = f"catalog:{pid}"
    with SessionLocal() as s:
        s.execute(delete(ProgramMaterial).where(ProgramMaterial.program_id == pid))
        s.add(ProgramMaterial(id=owner, program_id=pid, key="transcript", type="transcript",
                              quote=QUOTE, source_url=MATERIAL_SOURCE, sort_order=0))
        s.commit()
        row = records.read_record(s, owner, key)
        row = records.update_record(s, owner, key, records.RecordPatch(base_version=row["version"], round="Round 1"))
    client = TestClient(app)
    client.cookies.set(COOKIE_NAME, owner)
    return client, owner, row


def upload(client, line, doc=None):
    url = "/api/documents" + (f"/{doc}/versions" if doc else "")
    result = client.post(url, files={"file": ("test.pdf", tiny_pdf([line]), "application/pdf")})
    assert result.status_code == 201, result.text
    return result.json()


def selection(row, *docs):
    return {"applicationId": row["id"], "applicationVersion": row["version"],
            "versionIds": [d["currentVersion"]["id"] for d in docs]}


def read(owner, scope=None):
    config = config_of(owner)
    if scope:
        config["configurable"]["material_review"] = scope
    return json.loads(get_my_applications.invoke({}, config=config))


def test_evidence(case):
    client, owner, row = case
    transcript = upload(client, TRANSCRIPT)
    general = upload(client, GENERAL)
    assert TRANSCRIPT not in str(read(owner))
    seen = []
    for docs in ([transcript], [transcript, general], [transcript, upload(client, EXPLICIT)]):
        result, = read(owner, selection(row, *docs))
        assert result["materials"][0]["quote"] == QUOTE
        assert result["round"] == "Round 1"
        seen.append([e["text"] for e in result.get("reviewEvidence", [])])
    print(QUESTION, row["version"], seen)
    assert seen == [[TRANSCRIPT], [TRANSCRIPT, GENERAL], [TRANSCRIPT, EXPLICIT]]


def test_original_chat(case, propose):
    client, _, _ = case
    upload(client, TRANSCRIPT)
    propose("get_my_applications")
    events = ask(client, QUESTION)
    assert not errors(events)
    assert QUOTE in said(events) and TRANSCRIPT not in said(events)
    assert any(e.get("name") == "get_my_applications" for e in events)


def test_on_this_turn_only(case, monkeypatch, service):
    client, owner, row = case
    doc = upload(client, TRANSCRIPT)
    calls = []

    class Probe(Proposes):
        def _reply(self, messages):
            calls.append("\n".join(m.content for m in messages))
            return AIMessage(content="probe", usage_metadata=USAGE)

    monkeypatch.setattr(graph_module, "get_chat_model", lambda **kwargs: Probe())
    decision = upload(client, GENERAL)
    for stage in range(3):
        if stage == 2:
            decision = upload(client, EXPLICIT, decision["id"])
        docs = [doc, decision] if stage else [doc]
        response = client.post("/api/advisor/chat", json={
            "conversationId": "c1", "message": QUESTION, "materialReview": selection(row, *docs),
        })
        assert said(events(response)) == "probe"
        assert TRANSCRIPT in calls[-1] and QUOTE in calls[-1]
        assert (GENERAL in calls[-1]) == (stage == 1)
        assert (EXPLICIT in calls[-1]) == (stage == 2)
        assert TRANSCRIPT not in response.text
        assert any(e.get("name") == "get_my_applications" for e in events(response))
    assert not errors(ask(client, "继续"))
    assert TRANSCRIPT not in calls[-1]
    with SessionLocal() as s:
        assert records.read_record(s, owner, row["id"])["version"] == row["version"]


def test_scoped_selection(case, catalogue, service):
    from app.agent.material_review import SelectionUnavailable
    from app.models.document import Document

    client, owner, row = case
    doc = upload(client, GENERAL)
    stranger = new_applicant([catalogue["first"]])
    with pytest.raises(SelectionUnavailable):
        read(stranger, selection(row, doc))
    with pytest.raises(SelectionUnavailable):
        read(owner, dict(selection(row, doc), applicationId="catalog:" + catalogue["second"]))
    with pytest.raises(SelectionUnavailable):
        read(owner, dict(selection(row, doc), applicationVersion="stale"))
    current = upload(client, EXPLICIT, doc["id"])
    with pytest.raises(SelectionUnavailable):
        read(owner, selection(row, doc))
    response = client.post("/api/advisor/chat", json={
        "conversationId": "c1", "message": QUESTION, "materialReview": selection(row, doc),
    })
    assert "selection_unavailable" in response.text
    with SessionLocal() as s:
        record = s.get(Document, doc["id"])
        record.program_id = catalogue["second"]
        s.commit()
        with pytest.raises(SelectionUnavailable):
            read(owner, selection(row, current))
        record.program_id = None
        record.kind = "passport"
        s.commit()
        with pytest.raises(SelectionUnavailable):
            read(owner, selection(row, current))


def test_duplicate_and_unreadable(case):
    client, owner, row = case
    doc = upload(client, EXPLICIT)
    duplicate = upload(client, EXPLICIT)
    blank = upload(client, "")
    scope = selection(row, doc, duplicate, blank)
    result, = read(owner, scope)
    assert result["version"] == row["version"]
    assert [e["text"] for e in result["reviewEvidence"]] == [EXPLICIT, None]
    assert read(owner, scope) == [result]
    assert result["materialsDone"] == 0
