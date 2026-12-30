import uuid

import pytest
from sqlalchemy.exc import IntegrityError

from app.models.client import Client
from app.models.roadmap import MaterialTemplate, RoadmapPhase
from app.models.task import RoadmapTask, TaskEvent, TaskOrigin


@pytest.fixture
def task(db_session):
    client_id, task_id = str(uuid.uuid4()), str(uuid.uuid4())
    db_session.add(Client(id=client_id))
    db_session.add(RoadmapPhase(key="probe", title="探测", offset_days=10, sort_order=99))
    db_session.flush()
    db_session.add(MaterialTemplate(key="material", phase="probe", title="测试材料", applies_to="all"))
    db_session.flush()
    db_session.add(RoadmapTask(id=task_id, client_id=client_id, material_key="material", program_id="", phase="probe"))
    db_session.commit()
    return db_session.get(RoadmapTask, task_id)


def test_task_defaults_to_a_system_row(task):
    assert task.origin == TaskOrigin.SYSTEM
    assert task.status == "pending"
    assert task.due_at is None


def test_one_row_per_subject_material_and_program(db_session, task):
    db_session.add(RoadmapTask(id=str(uuid.uuid4()), client_id=task.client_id,
                               material_key=task.material_key, program_id=task.program_id, phase=task.phase))
    with pytest.raises(IntegrityError, match="duplicate key"):
        db_session.commit()


@pytest.mark.parametrize("target", ["client", "task"])
def test_task_history_belongs_to_the_client(db_session, task, target):
    """Deleting a task preserves its audit trail. Deleting the owner removes both."""
    event_id, task_id = str(uuid.uuid4()), task.id
    db_session.add(TaskEvent(id=event_id, client_id=task.client_id, task_id=task_id,
                             actor="user", event="created"))
    db_session.commit()
    db_session.delete(task if target == "task" else db_session.get(Client, task.client_id))
    db_session.commit()
    db_session.expunge_all()  # Read the database effects of the owning row's cascade.
    assert db_session.get(RoadmapTask, task_id) is None
    event = db_session.get(TaskEvent, event_id)
    if target == "task":
        assert event is not None and event.task_id == task_id
    else:
        assert event is None
