"""Run Web or Mac against a throwaway API. The browser has no configurable remote destination."""
import logging
import os
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
from contextlib import contextmanager, suppress
from pathlib import Path

API = Path(__file__).resolve().parents[1]
ROOT = API.parent
sys.path.insert(0, str(API))
from tests.sandbox import base_env, sandbox, verify_environment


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


def seed_review_fixture(db, mac):
    """A disposable reviewer, one synthetic cited page and a report for UI contract tests."""
    from datetime import datetime, timezone
    from uuid import uuid4
    from sqlalchemy import select
    from app.models.account import Account
    from app.models.client import Client, Profile
    from app.models.program import Program, ProgramMaterial, University
    from app.models.snapshot import SnapshotPage, SnapshotChunk
    from app.models.source import Source, SourceVersion
    from app.services import knowledge_gaps

    assert db.get_bind().url.database == "leap_test"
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
    db.add(Profile(client_id=client_id))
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
    for record in db.scalars(select(Program) if mac else select(Program).where(Program.id == course)):
        record.materials_snapshot_sha256="a"*64
        db.add(ProgramMaterial(id=uid(), program_id=record.id, key="cv", type="cv",
                               count=1, quote="Please attach a CV.", source_url=address, sort_order=0))
    knowledge_gaps.record(db, route="requirements", reason="no_citable_source", schools=[university],
                          question="示例大学需要什么申请材料？", subject=None)


def seed(mac):
    from app.db import SessionLocal
    from app.seed import seed_programs
    from app.seed_roadmap import seed_roadmap
    from app.seed_review_criteria import seed_review_criteria

    with SessionLocal() as db:
        seed_programs(db)
        seed_roadmap(db)
        seed_review_criteria(db)
        if not mac:
            from app.seed_catalog import seed_catalog
            from app.collect.importer import import_school, load_schools, requirement_files
            import json

            seed_catalog(db)
            db.commit()
            schools = load_schools()
            for path in requirement_files():
                import_school(db, json.loads(path.read_bytes()), schools)
        seed_review_fixture(db, mac)
        db.commit()


@contextmanager
def serve(mac, *, replay=True):
    # Import the application only after installing and validating the temporary environment.
    verify_environment(os.environ)
    from app.config import settings
    if settings.is_production or not settings.auth_enabled or settings.mail_backend != "log" or (
        settings.chat_api_key or settings.embed_api_key or settings.database_url != os.environ["DATABASE_URL"]
    ):
        raise RuntimeError("Invalid test API configuration")
    import uvicorn
    from app.main import app

    logging.getLogger("app.services.mail").setLevel(logging.ERROR)
    seed(mac)
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        target = replay_advisor_on_test_server(app) if mac and replay else app
        failures = set()

        async def checked(scope, receive, send):
            async def response(message):
                if message["type"] == "http.response.start" and message["status"] >= 500:
                    failures.add((scope["method"], scope["path"], message["status"]))
                await send(message)

            try:
                await target(scope, receive, response)
            except Exception:
                failures.add((scope["type"], scope.get("path", ""), "unhandled exception"))
                raise

        server = uvicorn.Server(uvicorn.Config(checked, log_level="error", access_log=False))
        thread = threading.Thread(target=server.run, kwargs={"sockets": [listener]}, daemon=True)
        thread.start()
        try:
            for _ in range(300):
                if server.started:
                    yield str(listener.getsockname()[1])
                    break
                if not thread.is_alive():
                    raise RuntimeError("Test API failed to launch")
                time.sleep(0.1)
            else:
                raise RuntimeError("Test API startup timed out")
        finally:
            server.should_exit = True
            thread.join(8)
        if thread.is_alive() or failures:
            raise RuntimeError(f"Test API did not shut down cleanly or returned errors: {failures}")


def run_client(command, *, cwd, env, timeout):
    # npm and swift both spawn subprocesses. Stop the whole test group on timeout or interruption.
    with subprocess.Popen(command, cwd=cwd, env=env, start_new_session=True) as client:
        try:
            result = client.wait(timeout)
        finally:
            if client.poll() is None:
                with suppress(ProcessLookupError):
                    os.killpg(client.pid, signal.SIGKILL)
        if result:
            raise subprocess.CalledProcessError(result, command)


def browser(mode, port):
    # Next rewrites are baked in at build time. Keep .env files and the active dev build out.
    web = Path(os.environ["DOCUMENT_STORAGE_ROOT"]) / "web"
    shutil.copytree(ROOT / "web", web, symlinks=True, ignore=shutil.ignore_patterns(
        ".next*", ".env*", "*.tsbuildinfo", "next-env.d.ts", "out"))
    public = base_env()
    public.update(API_ORIGIN=f"http://127.0.0.1:{port}", NEXT_TELEMETRY_DISABLED="1")
    run_client(["npm", "run", "build"], cwd=web, env=public, timeout=600)
    run_client(["node", ROOT / "scripts/walkthrough.cjs", mode], cwd=web,
               env={**os.environ, **public, "LEAP_PYTHON": sys.executable}, timeout=1100)


def run(mode):
    live = mode == "live-mac"
    mac = mode == "mac" or live
    form = os.environ.get("LEAP_LIVE_FORM", "")
    save_draft = live and os.environ.get("LEAP_LIVE_SAVE") == "1"
    if live and (os.environ.get("LEAP_LIVE_CODEX") != "1" or not form.isdecimal()):
        raise SystemExit("Live acceptance requires permission to use Codex and a synthetic form window ID")
    assets = os.environ.get("LEAP_TEST_BUNDLE")
    if mac and not (assets and (Path(assets) / "Rules.js").is_file()):
        raise SystemExit("Use make mac-test to build the native assets")
    with sandbox() as env:
        env.update(AUTH_ENABLED="true", AUTH_CODE_RESEND_SECONDS="0")
        os.environ.clear()
        os.environ.update(env)
        with serve(mac, replay=not live) as port:
            if mac:
                env.update(LEAP_TEST_PORT=port, LEAP_TEST_MAIL=env["MAIL_LOG_PATH"], LEAP_TEST_ASSETS=assets)
                if live:
                    env.update(LEAP_LIVE_CODEX="1", LEAP_LIVE_FORM=form,
                               LEAP_LIVE_SAVE="1" if save_draft else "0")
                run_client(["swift", "test", "--package-path", ROOT / "macos/LeapAshore",
                            "--scratch-path", ROOT / ".build/mac/build", "-j", "6"] +
                           (["-Xswiftc", "-DLEAP_LIVE_CHECKS", "--filter", "LiveDelegationTests"] if live else []),
                           cwd=ROOT, env=env, timeout=600 if live else 480)
            else:
                browser(mode, port)


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in ("mac", "live-mac", "smoke", "full", "screenshots"):
        raise SystemExit("Choose mac, live-mac, smoke, full or screenshots")

    def stop(*_):
        raise SystemExit(143)

    signal.signal(signal.SIGTERM, stop)
    run(sys.argv[1])
