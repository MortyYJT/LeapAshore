"""Run native tests against LeapAshore FastAPI on loopback and an empty, throwaway database."""
from pathlib import Path
import os
import secrets
import socket
import subprocess
import sys
import tempfile
import time
import threading

ROOT = Path(__file__).resolve().parents[3]
PACKAGE = ROOT / 'macos/LeapAshore'
BUILD = ROOT / '.build/mac'
API = ROOT / 'api'
DOCKER = ['docker', '--host', 'unix:///var/run/docker.sock']
IMAGE = 'pgvector/pgvector:pg16'


def replay_advisor_on_test_server(api):
    """Replay a deterministic SSE protocol on these three routes only. No AI provider calls."""
    import asyncio
    import json
    from starlette.applications import Starlette
    from starlette.responses import JSONResponse, StreamingResponse
    from starlette.routing import Mount, Route

    stopped = set()

    async def replay(request):
        value = await request.json()
        thread = value.get("conversationId")
        assert thread and "authorization" not in request.headers
        if request.url.path.endswith("/stop"):
            stopped.add(thread)
            return JSONResponse({"stopped": True})
        resume = request.url.path.endswith("/confirm")
        if resume:
            assert set(value) == {"conversationId", "interruptId", "approved"}
            assert value["interruptId"] == "pending-1"
            assert isinstance(value["approved"], bool)
        elif value["message"] == "limit":
            return JSONResponse({"detail": "本次限流"},status_code=429)

        def event(kind, **payload):
            packet = json.dumps(dict(type=kind,**payload), ensure_ascii=False)
            return f"data: {packet}\n\n".encode()

        async def stream():
            yield b": keepalive\n\n"
            if resume:
                yield event("step",id="proposal",status="done" if value["approved"] else "declined")
                yield event("token",text="确认" if value["approved"] else "不修改")
            else:
                msg = value["message"]
                if msg == "stop":
                    yield event("token",text="部分内容")
                    for _ in range(120):
                        if thread in stopped:
                            break
                        await asyncio.sleep(0.01)
                    yield event("token",text="迟到的内容")
                elif msg == "disconnect":
                    yield event("token",text="中途")
                    return
                elif msg == "propose":
                    yield event("step",id="proposal",status="waiting",name="propose_application_status")
                    yield event("confirm",id="pending-1",stepId="proposal",summary="更改状态")
                elif msg == "stopped?":
                    yield event("token",text="已停止" if thread in stopped else "未停止")
                else:
                    yield event("step",id="profile",name="get_my_profile",status="running")
                    yield event("step",id="profile",status="done",ms=130)
                    yield event("citations",gate="pass",citations=[{"n":1,"url":"https://example.org/"}])
                    # Fragment a Unicode token inside a scalar as can happen on TCP.
                    token = event("token",text="申请")
                    split = token.index("申".encode()) + 1
                    yield token[:split]
                    await asyncio.sleep(0.025)
                    yield token[split:]
                    yield event("token",text="进度 [1]")
            yield event("done")
        return StreamingResponse(stream(), media_type="text/event-stream")

    routes = [Route("/api/advisor/" + name, replay, methods=["POST"])
              for name in ("chat","stop","confirm")]
    return Starlette(routes=routes + [Mount("/", app=api)])


def seed_review_fixture(db):
    """A disposable reviewer, one synthetic cited page and a report for UI contract tests."""
    from datetime import datetime, timezone
    from uuid import uuid4
    from sqlalchemy import select
    from app.models.account import Account
    from app.models.client import Client
    from app.models.program import Program, ProgramMaterial, University
    from app.models.snapshot import SnapshotPage, SnapshotChunk
    from app.models.source import Source, SourceVersion
    from app.services import knowledge_gaps

    assert db.get_bind().url.database == "leap_desktop_qa"
    assert db.get_bind().url.host == "127.0.0.1"

    def uid():
        return str(uuid4())

    client_id, source, page = uid(), uid(), uid()
    university, course = "qa-uni", "qa-ms"
    address = "https://school.example.test/ms"
    now = datetime.now(timezone.utc)
    quote = "An honours degree in mathematics"
    db.add(Client(id=client_id))
    db.add(University(id=university, name="示例大学", name_en="Sample University", country="英国"))
    db.add(Source(id=source, url=address, title="QA mathematics", publisher=university,
                  domain="school.example.test"))
    db.flush()
    db.add(Account(id=uid(), client_id=client_id, email="reviewer@example.test", role="admin"))
    db.add(SourceVersion(id=uid(), source_id=source, version_no=1, content_sha256="a"*64,
                         fetched_at=now, body_text="[academic] " + quote))
    db.add(Program(id=course, university_id=university, name="数学", name_en="QA mathematics",
                   source_id=source, academic_requirement=quote, data_status="机器核对"))
    db.flush()
    db.add(SnapshotPage(id=page, url=address, school_key=university, university_id=university,
                        program_id=course, title="QA mathematics", snapshot_sha256="a"*64,
                        fetched_at=now, content_sha256="b"*64, chunker="test", chunk_count=1))
    db.flush()
    db.add(SnapshotChunk(id=uid(), page_id=page, ordinal=0, text=quote, content_sha256="c"*64))
    for record in db.scalars(select(Program)).all():
        record.materials_snapshot_sha256="a"*64
        db.add(ProgramMaterial(id=uid(), program_id=record.id, key="cv", type="cv",
                               count=1, quote="Please attach a CV.", source_url=address, sort_order=0))
    knowledge_gaps.record(db, route="requirements", reason="no_citable_source", schools=[university],
                          question="示例大学需要什么申请材料？", subject=None)


def serve():
    from sqlalchemy.engine import make_url
    address = make_url(os.environ['DATABASE_URL'])
    assert address.host == '127.0.0.1' and address.database == 'leap_desktop_qa'
    assert os.getcwd() == os.environ['DOCUMENT_STORAGE_ROOT']
    sys.path.insert(0, str(API))
    from alembic import command
    from alembic.config import Config
    from app.config import settings
    assert not settings.is_production and settings.auth_enabled and settings.mail_backend == 'log'
    assert not settings.chat_api_key and not settings.embed_api_key
    assert settings.database_url == os.environ['DATABASE_URL']
    cfg = Config()
    cfg.set_main_option('script_location', str(API / 'alembic'))
    command.upgrade(cfg, 'head')
    from app.db import SessionLocal
    from app.seed import seed_programs
    from app.seed_roadmap import seed_roadmap
    from app.seed_review_criteria import seed_review_criteria
    from app.main import app
    import uvicorn
    with SessionLocal() as db:
        seed_programs(db)
        seed_roadmap(db)
        seed_review_criteria(db)
        seed_review_fixture(db)
        db.commit()
    with socket.socket() as listener:
        listener.bind(('127.0.0.1', 0))
        server = uvicorn.Server(uvicorn.Config(replay_advisor_on_test_server(app), log_level='error', access_log=False, host='127.0.0.1'))
        thread = threading.Thread(target=server.run, kwargs={'sockets': [listener]}, daemon=True)
        thread.start()
        for _ in range(150):
            if server.started:
                break
            if not thread.is_alive():
                raise SystemExit('Test API failed to launch')
            time.sleep(0.1)
        assert server.started
        Path('port').write_text(str(listener.getsockname()[1]))
        thread.join()


def run():
    BUILD.mkdir(parents=True, exist_ok=True)
    resources = Path(os.environ['LEAP_TEST_BUNDLE'])
    assert (resources / 'Rules.js').exists(), 'Run make mac-test to build the test assets'
    python = API / '.venv/bin/python'
    assert python.is_file()
    password = secrets.token_hex(22)
    container = subprocess.check_output([
        *DOCKER,'run','--rm','-d','--pull=never','--label','leapashore.desktop.ephemeral=1',
        '--tmpfs','/var/lib/postgresql/data:rw,size=384m','-p','127.0.0.1::5432',
        '-e','POSTGRES_DB=leap_desktop_qa','-e','POSTGRES_PASSWORD',IMAGE,
    ],env={**os.environ,'POSTGRES_PASSWORD':password},text=True).strip()
    try:
        addr = subprocess.check_output([*DOCKER,'port',container,'5432/tcp'],text=True).strip()
        assert addr.startswith('127.0.0.1:') and addr.split(':')[-1].isdigit()
        for _ in range(120):
            if subprocess.run([*DOCKER,'exec',container,'pg_isready','-h','127.0.0.1',
                               '-d','leap_desktop_qa','-U','postgres'],capture_output=True).returncode == 0:
                break
            time.sleep(0.15)
        else:
            raise RuntimeError('Test database did not start')
        # The API process runs outside the app tree with no .env or external providers.
        with tempfile.TemporaryDirectory(dir=BUILD) as temp:
            directory = Path(temp)
            mail = directory / 'mock-mail.log'
            env = {k:os.environ[k] for k in ('PATH','HOME','LANG','TMPDIR') if k in os.environ}
            env.update(LEAPASHORE_API=str(API),AUTH_ENABLED='true',AUTH_CODE_RESEND_SECONDS='0',MAIL_BACKEND='log',
                       MAIL_LOG_PATH=str(mail),DOCUMENT_STORAGE_ROOT=temp,
                       DATABASE_URL=f'postgresql+psycopg://postgres:{password}@{addr}/leap_desktop_qa',
                       CHAT_BASE_URL='http://127.0.0.1:1',REDIS_URL='redis://127.0.0.1:1/0')
            with (directory/'server.log').open('w') as log:
                proc = subprocess.Popen([python,'-IB',Path(__file__).resolve(),'--fixture'],cwd=directory,
                                        env=env,stdout=log,stderr=subprocess.STDOUT)
                try:
                    for _ in range(450):
                        if (directory/'port').exists():
                            break
                        if proc.poll() is not None:
                            lines=(directory/'server.log').read_text().splitlines()
                            raise RuntimeError('Isolated API startup: ' + (lines[-1] if lines else 'failed').replace(password,'…'))
                        time.sleep(0.1)
                    port = (directory/'port').read_text()
                    test_env = {**os.environ,'LEAP_TEST_PORT':port,'LEAP_TEST_MAIL':str(mail),
                                'LEAP_TEST_ASSETS':str(resources)}
                    print('Running Swift against a temporary FastAPI and PostgreSQL, no real email or cloud model.',flush=True)
                    subprocess.run(['swift','test','--package-path',PACKAGE,'--scratch-path',BUILD/'build','-j','6'],
                                   cwd=ROOT,env=test_env,check=True,timeout=480)
                finally:
                    proc.terminate()
                    try:
                        proc.wait(8)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait()
    finally:
        subprocess.run([*DOCKER,'rm','-f',container],stdout=subprocess.DEVNULL,check=True)


if __name__=='__main__':
    serve() if sys.argv[1:]==['--fixture'] else run()
