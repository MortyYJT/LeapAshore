"""Disposable dependencies for pytest, the browser walkthrough and the desktop checks."""

import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
import time
from contextlib import ExitStack, contextmanager
from pathlib import Path

API = Path(__file__).resolve().parents[1]


def base_env():
    return {k: os.environ[k] for k in ("PATH", "HOME", "LANG", "TMPDIR") if k in os.environ}


def _docker_env():
    # Resolve a local context without inheriting the caller's endpoint. Keep it pinned through rm.
    base = base_env()
    host = subprocess.check_output(
        ["docker", "context", "inspect", "--format", "{{.Endpoints.docker.Host}}"], env=base, text=True,
    ).strip()
    if not host.startswith(("unix://", "npipe://")):
        raise RuntimeError("The test services need a local Docker socket")
    return {**base, "DOCKER_HOST": host}


def _services(run, docker):
    # Never trust a caller's DATABASE_URL, including one with a test-looking database name.
    output = subprocess.check_output([
        "docker", "inspect", "--type", "container", "--format",
        '{{index .Config.Labels "leapashore.test"}} {{json .NetworkSettings.Ports}}',
        f"leap-{run}-postgres", f"leap-{run}-redis",
    ], env=docker, text=True)

    def port(line, internal):
        label, mapping = line.split(" ", 1)
        [binding] = json.loads(mapping)[f"{internal}/tcp"]
        if label != run or binding["HostIp"] != "127.0.0.1":
            raise RuntimeError("Expected a private test container on loopback")
        return int(binding["HostPort"])

    db, redis = output.splitlines()
    broker = f"redis://:{run}@127.0.0.1:{port(redis, 6379)}"
    return {
        "DATABASE_URL": f"postgresql+psycopg://postgres:{run}@127.0.0.1:{port(db, 5432)}/leap_test",
        "REDIS_URL": broker + "/0",
        "CELERY_BROKER_URL": broker + "/1",
    }


def verify_environment(env):
    """Fail before importing app or running a CLI against anything except the active sandbox."""
    run = env.get("LEAP_TEST_SANDBOX", "")
    root = Path(env.get("DOCUMENT_STORAGE_ROOT", ""))
    # Pydantic treats environment variable names as case-insensitive.
    if any(k != k.upper() and k.upper() in env for k in env):
        raise RuntimeError("Conflicting environment variables in test process")
    if not (re.fullmatch("[0-9a-f]{32}", run) and root.is_absolute() and root.is_dir()
            and root.name.startswith(f"leap-{run}-") and env.get("MAIL_LOG_PATH") == str(root / "mail.log")
            and env.get("LEAPASHORE_SNAPSHOT_ROOT") == str(root / "snapshots")
            and env.get("MAIL_BACKEND") == "log" and env.get("APP_ENV") == "test"):
        raise RuntimeError("A fresh LeapAshore test sandbox is required")
    if any(env.get(key) != value for key, value in _services(run, _docker_env()).items()):
        raise RuntimeError("Test service addresses do not match the private containers")


def _wait_for_services(env):
    import psycopg
    import redis

    url = env["DATABASE_URL"].replace("postgresql+psycopg:", "postgresql:")
    deadline = time.monotonic() + 60
    with redis.Redis.from_url(env["REDIS_URL"], socket_connect_timeout=2, socket_timeout=2) as client:
        while True:
            try:
                client.ping()
                with psycopg.connect(url, connect_timeout=2):
                    return
            except (psycopg.OperationalError, redis.ConnectionError, redis.TimeoutError):
                if time.monotonic() >= deadline:
                    raise RuntimeError("Test PostgreSQL or Redis did not start") from None
                time.sleep(0.15)


def _owner():
    # This process has its own session. Even SIGKILL of the caller closes our pipe,
    # so the same teardown runs on success, startup failure and interruption.
    docker = _docker_env()
    run = secrets.token_hex(16)
    with ExitStack() as stack:
        root = stack.enter_context(tempfile.TemporaryDirectory(prefix=f"leap-{run}-"))

        def start(name, port, *args):
            container = subprocess.check_output([
                "docker", "run", "--rm", "-d", "--name", f"leap-{run}-{name}",
                "--label", f"leapashore.test={run}", "-p", f"127.0.0.1::{port}", *args,
            ], env={**docker, "POSTGRES_PASSWORD": run}, text=True).strip()
            stack.callback(subprocess.run, ["docker", "rm", "-f", container],
                           env=docker, check=True, stdout=subprocess.DEVNULL)

        start("postgres", 5432, "--tmpfs", "/var/lib/postgresql/data:rw,size=512m",
              "-e", "POSTGRES_DB=leap_test", "-e", "POSTGRES_PASSWORD",
              "-e", "POSTGRES_INITDB_ARGS=--encoding=UTF8 --lc-collate=C --lc-ctype=en_US.utf8",
              "pgvector/pgvector:pg16")
        start("redis", 6379, "redis:7-alpine", "redis-server", "--save", "", "--databases", "2",
              "--requirepass", run)
        env = dict(os.environ, **_services(run, docker), LEAP_TEST_SANDBOX=run, APP_ENV="test",
                   LEAPASHORE_SNAPSHOT_ROOT=str(Path(root) / "snapshots"),
                   DOCUMENT_STORAGE_ROOT=root, MAIL_LOG_PATH=str(Path(root) / "mail.log"),
                   MAIL_BACKEND="log", AUTH_ENABLED="false", CHAT_BASE_URL="http://127.0.0.1:1",
                   EMBED_BASE_URL="http://127.0.0.1:1")
        _wait_for_services(env)
        migration = subprocess.run([sys.executable, "-m", "alembic", "upgrade", "head"],
                                   env=env, cwd=API, capture_output=True, text=True)
        if migration.returncode:
            raise RuntimeError(migration.stdout + migration.stderr)
        print(json.dumps(env), flush=True)
        sys.stdin.read()


@contextmanager
def sandbox():
    """Yield an environment ready for subprocess.run(..., env=env). Never reuse a caller's services."""
    if not shutil.which("docker"):
        raise RuntimeError("Docker is required for isolated tests")
    with subprocess.Popen([sys.executable, "-IB", __file__, "--owner"], env=base_env(), text=True,
                          start_new_session=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as owner:
        line = owner.stdout.readline()
        if not line:
            raise RuntimeError("Cannot start isolated tests. Check Docker, PostgreSQL and Redis above.")
        env = json.loads(line)
        verify_environment(env)
        yield env
    if owner.returncode:
        raise RuntimeError("Test container cleanup failed")


if __name__ == "__main__" and sys.argv[1:] == ["--owner"]:
    _owner()
