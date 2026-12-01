"""Tests for deploy/cd/leapashore-cd.sh, the server half of continuous deployment.

The script runs with fakes for docker and curl (tests/fakes/) and a temporary deploy directory, so
every test sees exactly which docker commands a deploy would issue on the server and what state it
leaves behind. Nothing here touches a real Docker daemon or the network.
"""
import gzip
import hashlib
import os
import subprocess
from pathlib import Path

import pytest

HERE = Path(__file__).resolve().parent
SCRIPT = HERE.parent / "leapashore-cd.sh"
FAKES = HERE / "fakes"
SHA = "0123456789abcdef0123456789abcdef01234567"
OLD = "fedcba9876543210fedcba9876543210fedcba98"
TOKEN = "ghs_not_a_real_token"


@pytest.fixture
def server(tmp_path):
    deploy = tmp_path / "deploy"
    deploy.mkdir()
    (deploy / "compose.prod.yaml").write_text("services: {}\n")
    (deploy / "Caddyfile").write_text("example.org {}\n")
    (deploy / ".cd-deployed").write_text(OLD + "\n")
    backups = tmp_path / "home"
    backups.mkdir()
    fake = tmp_path / "fake"
    (fake / "tags").mkdir(parents=True)
    for container in ("api", "worker", "beat", "web"):
        (fake / "tags" / f"deploy-{container}@latest").write_text(f"old-{container}")

    def run(command, stdin=TOKEN + "\n", **env):
        environment = {
            "PATH": f"{FAKES}:{os.environ['PATH']}",
            "HOME": str(tmp_path),
            "FAKE_DIR": str(fake),
            "SSH_ORIGINAL_COMMAND": command,
            "LEAPASHORE_DEPLOY_DIR": str(deploy),
            "LEAPASHORE_BACKUP_DIR": str(backups),
            "LEAPASHORE_DOCKER": "docker",
            "LEAPASHORE_HEALTH_WAIT": "2",
            "LEAPASHORE_HEALTH_SETTLE": "0",
            "LEAPASHORE_QUIET_WAIT": "0",
            "LEAPASHORE_POLL": "0",
            "LEAPASHORE_FOLLOW_POLL": "0.1",
        }
        environment.update(env)
        return subprocess.run(
            ["bash", str(SCRIPT)], input=stdin, capture_output=True, text=True, env=environment, timeout=60
        )

    class Server:
        pass

    s = Server()
    def start(command, stdin=TOKEN + "\n", **env):
        """Like run, but returns the running process so a test can cut the connection."""
        environment = dict(os.environ)
        environment.update({
            "PATH": f"{FAKES}:{os.environ['PATH']}", "HOME": str(tmp_path), "FAKE_DIR": str(fake),
            "SSH_ORIGINAL_COMMAND": command, "LEAPASHORE_DEPLOY_DIR": str(deploy),
            "LEAPASHORE_BACKUP_DIR": str(backups), "LEAPASHORE_DOCKER": "docker",
            "LEAPASHORE_HEALTH_WAIT": "2", "LEAPASHORE_HEALTH_SETTLE": "0", "LEAPASHORE_QUIET_WAIT": "0",
            "LEAPASHORE_POLL": "0", "LEAPASHORE_FOLLOW_POLL": "0.1",
        })
        environment.update(env)
        process = subprocess.Popen(["bash", str(SCRIPT)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                   stderr=subprocess.PIPE, text=True, env=environment, start_new_session=True)
        process.stdin.write(stdin)
        process.stdin.close()
        return process

    s.run, s.start, s.deploy, s.backups, s.fake = run, start, deploy, backups, fake
    s.calls = lambda: (fake / "calls.log").read_text().splitlines() if (fake / "calls.log").exists() else []
    s.tag = lambda ref: (fake / "tags" / ref.replace("/", "_").replace(":", "@", 1)).read_text()
    s.has_tag = lambda ref: (fake / "tags" / ref.replace("/", "_").replace(":", "@", 1)).exists()
    s.deployed = lambda: (deploy / ".cd-deployed").read_text().strip()
    return s


def test_status_reports_deployed_commit_and_config_digests(server):
    result = server.run("status", stdin="")
    assert result.returncode == 0, result.stderr
    lines = dict(line.split("=", 1) for line in result.stdout.split())
    assert lines["deployed"] == OLD
    assert lines["compose"] == hashlib.sha256(b"services: {}\n").hexdigest()
    assert lines["caddyfile"] == hashlib.sha256(b"example.org {}\n").hexdigest()


def test_status_without_a_recorded_deploy_says_unknown(server):
    (server.deploy / ".cd-deployed").unlink()
    result = server.run("status", stdin="")
    assert "deployed=unknown" in result.stdout.split()


@pytest.mark.parametrize(
    "command",
    [
        "deploy",
        f"deploy {SHA}",
        "deploy abc123 web",
        f"deploy {SHA.upper()} web",
        f"deploy {SHA} db",
        f"deploy {SHA} web;rm",
        f"deploy {SHA} web extra",
        "shell",
        "",
    ],
)
def test_anything_but_the_two_commands_is_refused_before_docker_runs(server, command):
    result = server.run(command)
    assert result.returncode != 0
    assert server.calls() == []
    assert server.deployed() == OLD


def test_a_deploy_without_a_registry_token_does_nothing(server):
    result = server.run(f"deploy {SHA} web", stdin="")
    assert result.returncode != 0
    assert server.calls() == []


def test_web_only_deploy_pulls_switches_and_records(server):
    result = server.run(f"deploy {SHA} web")
    assert result.returncode == 0, result.stdout + result.stderr
    calls = server.calls()
    assert f"pull ghcr.io/mortyyjt/leapashore-web:{SHA}" in calls
    assert not any("leapashore-api" in call for call in calls)
    assert not any("pg_dump" in call for call in calls), "a web-only deploy writes no database, so no backup"
    up = [call for call in calls if " up " in f" {call} "]
    assert len(up) == 1 and up[0].endswith("up -d --no-deps --no-build web")
    assert server.tag("deploy-web:latest") == "new-web"
    assert server.tag(f"deploy-web:pre-cd-{SHA[:7]}") == "old-web"
    assert server.tag("deploy-api:latest") == "old-api"
    assert server.deployed() == SHA
    # The registry token travels on stdin, never in a command line, and the login is undone.
    assert (server.fake / "stdin.log").read_text().strip() == TOKEN
    assert not any(TOKEN in call for call in calls)
    assert any(call.startswith("logout") for call in calls)


def test_api_deploy_backs_up_then_switches_api_worker_and_beat(server):
    result = server.run(f"deploy {SHA} api")
    assert result.returncode == 0, result.stdout + result.stderr
    backups = list(server.backups.glob(f"db-backup-*-pre-cd-{SHA[:7]}.sql.gz"))
    assert len(backups) == 1
    assert b"dump complete" in gzip.decompress(backups[0].read_bytes())
    calls = server.calls()
    dump_at = next(i for i, call in enumerate(calls) if "pg_dump" in call)
    up_at = next(i for i, call in enumerate(calls) if " up " in f" {call} ")
    assert dump_at < up_at
    assert calls[up_at].endswith("up -d --no-deps --no-build api worker beat")
    for container in ("api", "worker", "beat"):
        assert server.tag(f"deploy-{container}:latest") == "new-api"
        assert server.tag(f"deploy-{container}:pre-cd-{SHA[:7]}") == f"old-{container}"
    assert server.tag("deploy-web:latest") == "old-web"


def test_an_incomplete_backup_stops_the_deploy_before_anything_changes(server):
    (server.fake / "dump.sql").write_text("-- data cut short\n")
    result = server.run(f"deploy {SHA} api,web")
    assert result.returncode != 0
    assert not any(" up " in f" {call} " for call in server.calls())
    assert server.tag("deploy-api:latest") == "old-api"
    assert server.tag("deploy-web:latest") == "old-web"
    assert list(server.backups.glob("db-backup-*.sql.gz")) == []
    assert server.deployed() == OLD


def test_a_failed_health_check_rolls_back_to_the_previous_images(server):
    (server.fake / "bad_images").write_text("web")
    result = server.run(f"deploy {SHA} api,web")
    assert result.returncode == 1, result.stdout + result.stderr
    for container in ("api", "worker", "beat", "web"):
        assert server.tag(f"deploy-{container}:latest") == f"old-{container}"
    ups = [call for call in server.calls() if " up " in f" {call} "]
    assert len(ups) == 2, "one switch to the new images, one back"
    assert ups[1].endswith("up -d --no-deps --no-build api worker beat web")
    assert server.deployed() == OLD
    assert "rolled back" in result.stdout + result.stderr


def test_a_second_deploy_while_one_runs_is_refused(server):
    (server.deploy / ".cd-lock").mkdir()
    result = server.run(f"deploy {SHA} web")
    assert result.returncode == 75
    assert server.calls() == []


def test_the_lock_is_released_after_a_deploy(server):
    assert server.run(f"deploy {SHA} web").returncode == 0
    assert not (server.deploy / ".cd-lock").exists()
    assert server.run(f"deploy {OLD} web").returncode == 0


def test_old_rollback_tags_and_cd_backups_are_pruned_but_manual_backups_stay(server):
    manual = server.backups / "db-backup-20261124-pre-memory-tiers.sql.gz"
    manual.write_bytes(b"manual")
    shas = [f"{i:07x}" + SHA[7:] for i in range(1, 8)]
    for sha in shas:
        assert server.run(f"deploy {sha} api", LEAPASHORE_KEEP="3").returncode == 0
    pre = [p for p in (server.fake / "tags").iterdir() if p.name.startswith("deploy-api@pre-cd-")]
    assert len(pre) == 3
    assert server.has_tag(f"deploy-api:pre-cd-{shas[-1][:7]}")
    assert not server.has_tag(f"deploy-api:pre-cd-{shas[0][:7]}")
    cd_backups = list(server.backups.glob("db-backup-*-pre-cd-*.sql.gz"))
    assert len(cd_backups) == 3
    assert manual.exists()
    # The registry name is dropped once the image carries its deploy tags.
    assert not server.has_tag(f"ghcr.io/mortyyjt/leapashore-api:{shas[-1]}")


def test_an_api_deploy_waits_for_a_quiet_advisor_then_goes_ahead(server):
    (server.fake / "advisor_log").write_text('INFO: 172.18.0.9:0 - "POST /api/advisor/chat HTTP/1.1" 200\n')
    result = server.run(f"deploy {SHA} api", LEAPASHORE_QUIET_WAIT="1")
    assert result.returncode == 0, result.stdout + result.stderr
    assert "advisor busy" in result.stdout
    assert server.tag("deploy-api:latest") == "new-api"


def test_result_repeats_the_outcome_of_a_finished_deploy(server):
    first = server.run(f"deploy {SHA} web")
    assert first.returncode == 0
    again = server.run(f"result {SHA}", stdin="")
    assert again.returncode == 0
    assert f"deployed {SHA}" in again.stdout
    (server.fake / "bad_images").write_text("web")
    failed = server.run(f"deploy {OLD} web")
    assert failed.returncode == 1
    assert server.run(f"result {OLD}", stdin="").returncode == 1


def test_result_of_a_deploy_that_never_ran_says_so(server):
    result = server.run(f"result {SHA}", stdin="")
    assert result.returncode == 4


def test_a_dropped_connection_does_not_stop_the_deploy(server):
    import signal
    import time

    (server.fake / "slow_pull").write_text("1.5")
    process = server.start(f"deploy {SHA} web")
    time.sleep(0.7)
    os.killpg(process.pid, signal.SIGHUP)  # what sshd sends the session when the client goes away
    process.wait(timeout=10)
    result = server.run(f"result {SHA}", stdin="", LEAPASHORE_RESULT_WAIT="20")
    assert result.returncode == 0, result.stdout + result.stderr
    assert server.tag("deploy-web:latest") == "new-web"
    assert server.deployed() == SHA
    assert not (server.deploy / ".cd-lock").exists()
